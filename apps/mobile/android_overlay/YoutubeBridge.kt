package com.vroq.vroq_mobile

import android.Manifest
import android.app.Activity
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaMuxer
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.StatFs
import android.os.SystemClock
import android.provider.MediaStore
import android.view.WindowManager
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.schabi.newpipe.extractor.MediaFormat
import org.schabi.newpipe.extractor.NewPipe
import org.schabi.newpipe.extractor.ServiceList
import org.schabi.newpipe.extractor.downloader.Downloader
import org.schabi.newpipe.extractor.downloader.Request
import org.schabi.newpipe.extractor.downloader.Response
import org.schabi.newpipe.extractor.exceptions.AgeRestrictedContentException
import org.schabi.newpipe.extractor.exceptions.ContentNotAvailableException
import org.schabi.newpipe.extractor.exceptions.ExtractionException
import org.schabi.newpipe.extractor.exceptions.GeographicRestrictionException
import org.schabi.newpipe.extractor.exceptions.PaidContentException
import org.schabi.newpipe.extractor.exceptions.PrivateContentException
import org.schabi.newpipe.extractor.exceptions.ReCaptchaException
import org.schabi.newpipe.extractor.exceptions.SignInConfirmNotBotException
import org.schabi.newpipe.extractor.localization.Localization
import org.schabi.newpipe.extractor.stream.AudioStream
import org.schabi.newpipe.extractor.stream.AudioTrackType
import org.schabi.newpipe.extractor.stream.DeliveryMethod
import org.schabi.newpipe.extractor.stream.StreamInfo
import org.schabi.newpipe.extractor.stream.StreamType
import org.schabi.newpipe.extractor.stream.VideoStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.IOException
import java.io.InterruptedIOException
import java.net.HttpURLConnection
import java.net.URL
import java.nio.ByteBuffer
import java.util.Locale
import java.util.concurrent.Executors
import kotlin.math.roundToInt

/**
 * Channel "vroq/youtube": download a YouTube video as MP4 or its sound as
 * M4A and put it in the phone's gallery / music library.
 *
 * - resolve(url): NewPipeExtractor (GPL-3.0) reads the page; the answer is
 *   the title, uploader, length, thumbnail and the formats we can write
 *   without re-encoding: progressive MP4, H.264 video-only + AAC (muxed
 *   here), and AAC audio. WebM/VP9/AV1/Opus are left out on purpose so no
 *   decoder or encoder is needed.
 * - readInstagramPage(url): opens a public Instagram page off screen
 *   (InstagramPageReader); Dart finds the video's address in it.
 * - download(formatId, url?): with a url, that finished MP4 from Instagram's
 *   media servers is fetched (kind "audio" keeps only its AAC track).
 *   One job at a time (shared with export/tools through
 *   ExportService.active). Streams are fetched in ranged chunks (YouTube
 *   throttles long single requests), then remuxed with MediaMuxer into a
 *   plain MP4 / M4A in cache/tools/. "progress" calls go to Dart.
 * - saveToGallery(path): MediaStore (Movies/VROQ or Music/VROQ), no
 *   permission on Android 10+; Android 9 and older ask for storage once.
 * - share / open: share sheet, or the gallery item in a player app.
 */
class YoutubeBridge(
    private val activity: Activity,
    private val channel: MethodChannel,
) {
    companion object {
        const val STORAGE_REQUEST = 0x7628
        private const val CHUNK = 8L * 1024 * 1024
        private const val BUFFER = 256 * 1024
        private const val RETRIES = 3
        private const val SPACE_MARGIN = 100L * 1024 * 1024
        private const val MAX_FILE_NAME = 80
        private const val CONNECT_TIMEOUT_MS = 30_000
        private const val READ_TIMEOUT_MS = 30_000

        /** Same desktop browser identity NewPipe uses for its downloads. */
        const val USER_AGENT =
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:153.0) Gecko/20100101 Firefox/153.0"

        @Volatile
        private var initialised = false

        fun ensureNewPipe() {
            if (initialised) return
            synchronized(this) {
                if (initialised) return
                NewPipe.init(HttpDownloader, Localization.fromLocale(Locale.getDefault()))
                initialised = true
            }
        }
    }

    private class BridgeError(val code: String, message: String) : Exception(message)

    /** One writable choice shown to the user. */
    private class Format(
        val id: String,
        val kind: String, // "video" or "audio"
        val video: VideoStream?,
        val audio: AudioStream?,
        val height: Int,
        val fps: Int,
        val bitrate: Int,
        val sizeBytes: Long,
        val direct: String? = null, // finished MP4 at this address
    )

    private class Resolved(val url: String, val title: String, val formats: List<Format>)

    private val main = Handler(Looper.getMainLooper())
    private val io = Executors.newSingleThreadExecutor()
    private val worker = Executors.newSingleThreadExecutor()
    @Volatile private var resolved: Resolved? = null
    private var job: Job? = null
    private val instagram = InstagramPageReader(activity)
    private var pendingGallery: Pair<File, MethodChannel.Result>? = null

    private val toolsDir: File get() = File(activity.cacheDir, "tools")

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "resolve" -> {
                    val url = call.argument<String>("url") ?: throw IllegalArgumentException("url")
                    async(result) { resolve(url) }
                }
                "readInstagramPage" -> instagram.read(
                    call.argument<String>("url") ?: throw IllegalArgumentException("url"),
                    onPage = { result.success(it) },
                    onError = { code, message -> result.error(code, message, null) },
                )
                "download" -> download(call, result)
                "cancel" -> {
                    cancel()
                    result.success(null)
                }
                "saveToGallery" -> saveToGallery(produced(call.argument<String>("path")), result)
                "share" -> {
                    share(produced(call.argument<String>("path")))
                    result.success(null)
                }
                "open" -> {
                    open(Uri.parse(call.argument<String>("uri") ?: throw IllegalArgumentException("uri")),
                        call.argument<String>("mime") ?: "video/mp4")
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (e: BridgeError) {
            result.error(e.code, e.message, null)
        } catch (e: IllegalArgumentException) {
            result.error("ARG", e.message, null)
        } catch (e: Exception) {
            result.error("io", e.message ?: e.toString(), null)
        }
    }

    fun dispose() {
        cancel()
        instagram.cancel()
        io.shutdown()
        worker.shutdownNow()
    }

    // ------------------------------------------------------------ resolve

    private fun resolve(url: String): Map<String, Any?> {
        ensureNewPipe()
        val info = try {
            StreamInfo.getInfo(ServiceList.YouTube, url)
        } catch (e: Exception) {
            throw translate(e)
        }
        if (info.streamType == StreamType.LIVE_STREAM || info.streamType == StreamType.AUDIO_LIVE_STREAM) {
            throw BridgeError("live", "Live streams cannot be downloaded")
        }
        val durationS = info.duration.coerceAtLeast(0)
        val formats = buildFormats(info, durationS)
        if (formats.isEmpty()) throw BridgeError("no_stream", "No MP4 or M4A stream offered")
        val title = info.name?.takeIf { it.isNotBlank() } ?: "YouTube"
        resolved = Resolved(url, title, formats)
        val thumb = info.thumbnails.maxByOrNull { it.width.toLong() * it.height }?.url
        return mapOf(
            "title" to title,
            "uploader" to info.uploaderName,
            "durationS" to durationS,
            "thumbnail" to thumb,
            "formats" to formats.map {
                mapOf(
                    "id" to it.id,
                    "kind" to it.kind,
                    "height" to it.height,
                    "fps" to it.fps,
                    "bitrate" to it.bitrate,
                    "sizeBytes" to it.sizeBytes,
                )
            },
        )
    }

    private fun direct(s: org.schabi.newpipe.extractor.stream.Stream): Boolean =
        s.isUrl && s.deliveryMethod == DeliveryMethod.PROGRESSIVE_HTTP && s.content.startsWith("http")

    private fun length(s: org.schabi.newpipe.extractor.stream.Stream, bitrate: Int, durationS: Long): Long {
        val known = try { s.itagItem?.contentLength ?: -1L } catch (ignored: Exception) { -1L }
        if (known > 0) return known
        return if (bitrate > 0 && durationS > 0) bitrate.toLong() * durationS / 8 else -1L
    }

    private fun buildFormats(info: StreamInfo, durationS: Long): List<Format> {
        // Best AAC track; the original language first when there are dubs.
        val audio = info.audioStreams
            .filter { direct(it) && it.format == MediaFormat.M4A }
            .sortedWith(
                compareByDescending<AudioStream> {
                    it.audioTrackType == null || it.audioTrackType == AudioTrackType.ORIGINAL
                }.thenByDescending { it.averageBitrate },
            )
            .firstOrNull()

        val out = ArrayList<Format>()
        val audioSize = audio?.let { length(it, it.averageBitrate * 1000, durationS) } ?: -1L

        // H.264 video-only streams, best per height, muxed with the audio.
        if (audio != null) {
            info.videoOnlyStreams
                .filter {
                    direct(it) && it.format == MediaFormat.MPEG_4 &&
                        (it.codec ?: "").lowercase().startsWith("avc") && it.height > 0
                }
                .groupBy { it.height }
                .values
                .map { group -> group.maxWith(compareBy<VideoStream>({ it.fps }, { it.bitrate })) }
                .forEach { v ->
                    val vSize = length(v, v.bitrate, durationS)
                    out.add(
                        Format(
                            id = "v${v.height}-${v.itag}",
                            kind = "video",
                            video = v,
                            audio = audio,
                            height = v.height,
                            fps = v.fps,
                            bitrate = v.bitrate,
                            sizeBytes = if (vSize > 0 && audioSize > 0) vSize + audioSize else -1L,
                        ),
                    )
                }
        }
        // Progressive MP4 (video + sound in one file, usually 360p).
        info.videoStreams
            .filter { direct(it) && it.format == MediaFormat.MPEG_4 && !it.isVideoOnly }
            .forEach { v ->
                val h = if (v.height > 0) v.height else v.resolution.filter { it.isDigit() }.take(4).toIntOrNull() ?: 0
                if (out.none { it.kind == "video" && it.height == h }) {
                    out.add(
                        Format(
                            id = "p$h-${v.itag}",
                            kind = "video",
                            video = v,
                            audio = null,
                            height = h,
                            fps = v.fps,
                            bitrate = v.bitrate,
                            sizeBytes = length(v, v.bitrate, durationS),
                        ),
                    )
                }
            }
        out.sortByDescending { it.height }
        if (audio != null) {
            out.add(
                Format(
                    id = "a-${audio.itag}",
                    kind = "audio",
                    video = null,
                    audio = audio,
                    height = 0,
                    fps = 0,
                    bitrate = audio.averageBitrate * 1000,
                    sizeBytes = audioSize,
                ),
            )
        }
        return out
    }

    private fun translate(e: Exception): Exception = when (e) {
        is BridgeError -> e
        is AgeRestrictedContentException -> BridgeError("age", e.message ?: "Age restricted")
        is PrivateContentException -> BridgeError("private", e.message ?: "Private video")
        is GeographicRestrictionException -> BridgeError("region", e.message ?: "Not available here")
        is PaidContentException -> BridgeError("paid", e.message ?: "Paid content")
        is ContentNotAvailableException -> BridgeError("unavailable", e.message ?: "Not available")
        is ReCaptchaException, is SignInConfirmNotBotException ->
            BridgeError("blocked", "YouTube asked to confirm this is not a bot")
        is ExtractionException -> BridgeError("extract", e.message ?: e.toString())
        is IOException -> BridgeError("network", e.message ?: e.toString())
        else -> e
    }

    // ------------------------------------------------------------ download job

    private inner class Job(val result: MethodChannel.Result, val work: File, val title: String) {
        @Volatile var cancelled = false
        var finished = false
        val startedAt = SystemClock.elapsedRealtime()
        @Volatile var connection: HttpURLConnection? = null

        @Volatile private var lastSent = -1.0

        fun progress(p: Double) {
            if (p < 1.0 && p - lastSent < 0.005) return // ~200 updates per job at most
            lastSent = p
            main.post {
                if (finished) return@post
                channel.invokeMethod("progress", mapOf("progress" to p.coerceIn(0.0, 1.0)))
                ExportService.update(activity, title, (p * 100).roundToInt().coerceIn(0, 100))
            }
        }

        fun complete(output: File, kind: String) = finish {
            result.success(
                mapOf(
                    "path" to output.path,
                    "kind" to kind,
                    "sizeBytes" to output.length(),
                    "elapsedMs" to (SystemClock.elapsedRealtime() - startedAt),
                ),
            )
        }

        fun fail(e: Exception) = finish { report(result, e) }

        /** Runs on the main thread; ends the job once. */
        private fun finish(body: () -> Unit) {
            if (finished) return
            finished = true
            if (job === this) job = null
            activity.window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            ExportService.stop(activity)
            try {
                body()
            } finally {
                io.execute { work.deleteRecursively() }
            }
        }
    }

    private fun download(call: MethodCall, result: MethodChannel.Result) {
        if (job != null || ExportService.active) throw BridgeError("busy", "Another job is running")
        val id = call.argument<String>("formatId") ?: throw IllegalArgumentException("formatId")
        val url = call.argument<String>("url")
        val format = if (url != null) {
            directFormat(id, url, call)
        } else {
            val r = resolved ?: throw BridgeError("ARG", "Nothing resolved")
            r.formats.firstOrNull { it.id == id } ?: throw IllegalArgumentException("Unknown format $id")
        }
        val baseName = safeBase(call.argument<String>("baseName") ?: resolved?.title ?: "")

        toolsDir.mkdirs()
        val need = if (format.sizeBytes > 0) format.sizeBytes * 2 + SPACE_MARGIN else SPACE_MARGIN
        if (StatFs(toolsDir.path).availableBytes < need) throw BridgeError("no_space", "Not enough free space")
        val work = File(toolsDir, "yt-${System.currentTimeMillis()}").apply { mkdirs() }
        val j = Job(result, work, baseName)
        job = j
        activity.window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        ExportService.label = if (Locale.getDefault().language == "tr") "İndiriliyor" else "Downloading"
        ExportService.onCancel = { if (job === j) cancel() }
        ExportService.start(activity, baseName)

        worker.execute {
            try {
                val out = runDownload(j, format, baseName)
                main.post { if (j.cancelled) j.fail(BridgeError("cancelled", "Cancelled")) else j.complete(out, format.kind) }
            } catch (e: Exception) {
                val err = if (j.cancelled) BridgeError("cancelled", "Cancelled") else translate(e)
                main.post { j.fail(err) }
            }
        }
    }

    private fun directFormat(id: String, url: String, call: MethodCall): Format {
        require(InstagramPageReader.isInstagramMedia(Uri.parse(url))) { "Not an Instagram media address" }
        return Format(
            id = id,
            kind = if (call.argument<String>("kind") == "audio") "audio" else "video",
            video = null,
            audio = null,
            height = call.argument<Int>("height") ?: 0,
            fps = 0,
            bitrate = 0,
            sizeBytes = -1L,
            direct = url,
        )
    }

    private fun cancel() {
        val j = job ?: return
        j.cancelled = true
        try { j.connection?.disconnect() } catch (ignored: Exception) {}
        j.fail(BridgeError("cancelled", "Cancelled"))
    }

    /** Worker thread. Returns the finished file in cache/tools/. */
    private fun runDownload(j: Job, f: Format, baseName: String): File {
        val ext = if (f.kind == "audio") "m4a" else "mp4"
        val temp = File(j.work, "out.$ext")
        if (f.direct != null) {
            val source = File(j.work, "part0")
            fetch(j, f.direct, source) { got, len ->
                if (len > 0) j.progress(got.toDouble() / len * 0.95)
            }
            if (j.cancelled) throw InterruptedIOException("cancelled")
            if (f.kind == "audio") {
                mux(listOf(source), temp, "audio/")
            } else if (!source.renameTo(temp)) {
                source.copyTo(temp, overwrite = true)
            }
            return publish(j, temp, "$baseName.$ext")
        }
        val parts = listOfNotNull(f.video, f.audio)
        val sizes = parts.map { length(it, if (it is VideoStream) it.bitrate else f.bitrate, 0) }
        val total = if (sizes.all { it > 0 }) sizes.sum() else -1L
        var doneBefore = 0L
        val files = ArrayList<File>()
        parts.forEachIndexed { i, s ->
            val target = File(j.work, "part$i")
            val partShare = if (total > 0) sizes[i].toDouble() / total else 1.0 / parts.size
            val base = if (total > 0) doneBefore.toDouble() / total else i.toDouble() / parts.size
            fetch(j, s.content, target) { got, len ->
                val inPart = if (len > 0) got.toDouble() / len else 0.0
                j.progress((base + inPart * partShare) * 0.95)
            }
            doneBefore += target.length()
            files.add(target)
        }
        if (j.cancelled) throw InterruptedIOException("cancelled")

        when {
            f.video != null && f.audio != null -> mux(listOf(files[0], files[1]), temp)
            f.kind == "audio" -> mux(listOf(files[0]), temp) // DASH m4a → plain m4a
            else -> files[0].copyTo(temp, overwrite = true) // progressive MP4 is ready
        }
        return publish(j, temp, "$baseName.$ext")
    }

    /** Moves the finished [temp] file to cache/tools/ under a free name. */
    private fun publish(j: Job, temp: File, name: String): File {
        if (!temp.isFile || temp.length() == 0L) throw BridgeError("export", "Empty output")
        j.progress(1.0)
        val output = uniqueOutput(name)
        if (!temp.renameTo(output)) temp.copyTo(output, overwrite = true)
        return output
    }

    /**
     * Downloads [url] to [target] in [CHUNK]-sized ranges, retrying each
     * range a few times. A server that ignores ranges is read in one go.
     */
    private fun fetch(j: Job, url: String, target: File, onProgress: (Long, Long) -> Unit) {
        var total = -1L
        var pos = 0L
        FileOutputStream(target).use { out ->
            val buf = ByteArray(BUFFER)
            while (total < 0 || pos < total) {
                if (j.cancelled) throw InterruptedIOException("cancelled")
                var attempt = 0
                var shortRead = false
                while (true) {
                    val start = pos
                    try {
                        val end = if (total > 0) minOf(pos + CHUNK, total) - 1 else pos + CHUNK - 1
                        val requested = end - pos + 1
                        val c = (URL(url).openConnection() as HttpURLConnection).apply {
                            instanceFollowRedirects = true
                            connectTimeout = CONNECT_TIMEOUT_MS
                            readTimeout = READ_TIMEOUT_MS
                            setRequestProperty("User-Agent", USER_AGENT)
                            setRequestProperty("Accept", "*/*")
                            setRequestProperty("Accept-Encoding", "identity")
                            setRequestProperty("Range", "bytes=$pos-$end")
                        }
                        j.connection = c
                        try {
                            val code = c.responseCode
                            when (code) {
                                206 -> {
                                    val cr = c.getHeaderField("Content-Range") ?: ""
                                    val whole = cr.substringAfterLast('/', "").trim().toLongOrNull()
                                    if (whole != null && whole > 0) total = whole
                                }
                                200 -> {
                                    // No range support: the body is the whole file.
                                    if (pos != 0L) throw IOException("Server ignored the range")
                                    total = c.getHeaderField("Content-Length")?.toLongOrNull()?.takeIf { it > 0 } ?: Long.MAX_VALUE
                                }
                                416 -> if (total < 0 && pos > 0) { total = pos } else throw IOException("HTTP 416")
                                403, 410 -> throw BridgeError("expired", "HTTP $code: the link expired")
                                429 -> throw BridgeError("blocked", "HTTP 429")
                                else -> throw IOException("HTTP $code")
                            }
                            if (code == 206 || code == 200) {
                                c.inputStream.use { ins ->
                                    while (true) {
                                        if (j.cancelled) throw InterruptedIOException("cancelled")
                                        val n = ins.read(buf)
                                        if (n < 0) break
                                        out.write(buf, 0, n)
                                        pos += n
                                        onProgress(pos, if (total == Long.MAX_VALUE) -1L else total)
                                    }
                                }
                                if (code == 200) total = pos
                                shortRead = pos - start < requested
                            }
                        } finally {
                            j.connection = null
                            c.disconnect()
                        }
                        break
                    } catch (e: BridgeError) {
                        throw e
                    } catch (e: IOException) {
                        if (j.cancelled) throw InterruptedIOException("cancelled")
                        attempt++
                        if (attempt >= RETRIES) throw e
                        // Restart this range from where it began.
                        out.channel.truncate(start)
                        out.channel.position(start)
                        pos = start
                        Thread.sleep(1000L * attempt)
                    }
                }
                // No total in Content-Range: a short range means the end.
                if (total < 0 && shortRead) total = pos
            }
            out.fd.sync()
        }
        if (target.length() == 0L) throw IOException("Empty download")
    }

    /**
     * Copies every track of [inputs] into one MP4/M4A without re-encoding,
     * interleaving samples by time. [only] limits it to one kind of track,
     * e.g. "audio/".
     */
    private fun mux(inputs: List<File>, output: File, only: String = "") {
        val extractors = ArrayList<MediaExtractor>()
        var muxer: MediaMuxer? = null
        try {
            val m = MediaMuxer(output.path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            muxer = m
            val tracks = ArrayList<Pair<MediaExtractor, Int>>()
            var maxSize = 4 shl 20
            for (file in inputs) {
                val ex = MediaExtractor()
                extractors.add(ex)
                ex.setDataSource(file.path)
                var picked = false
                for (i in 0 until ex.trackCount) {
                    val fmt = ex.getTrackFormat(i)
                    val mime = fmt.getString(android.media.MediaFormat.KEY_MIME) ?: continue
                    if (!mime.startsWith("video/") && !mime.startsWith("audio/")) continue
                    if (!mime.startsWith(only)) continue
                    if (picked) continue // one track per file
                    ex.selectTrack(i)
                    if (fmt.containsKey(android.media.MediaFormat.KEY_MAX_INPUT_SIZE)) {
                        maxSize = maxOf(maxSize, fmt.getInteger(android.media.MediaFormat.KEY_MAX_INPUT_SIZE))
                    }
                    tracks.add(ex to m.addTrack(fmt))
                    picked = true
                }
                if (!picked) throw BridgeError("unsupported", "No usable track in the download")
            }
            m.start()
            val buffer = ByteBuffer.allocateDirect(maxSize)
            val info = MediaCodec.BufferInfo()
            val active = tracks.toMutableList()
            while (active.isNotEmpty()) {
                // Next sample: the track that is furthest behind.
                val next = active.minByOrNull { it.first.sampleTime.let { t -> if (t < 0) Long.MAX_VALUE else t } }!!
                val ex = next.first
                buffer.clear()
                val size = ex.readSampleData(buffer, 0)
                if (size < 0) {
                    active.remove(next)
                    continue
                }
                info.offset = 0
                info.size = size
                info.presentationTimeUs = ex.sampleTime
                info.flags = if (ex.sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC != 0) {
                    MediaCodec.BUFFER_FLAG_KEY_FRAME
                } else {
                    0
                }
                m.writeSampleData(next.second, buffer, info)
                ex.advance()
            }
            m.stop()
        } catch (e: BridgeError) {
            throw e
        } catch (e: Exception) {
            throw BridgeError("export", "Mux failed: ${e.message ?: e}")
        } finally {
            extractors.forEach { try { it.release() } catch (ignored: Exception) {} }
            try { muxer?.release() } catch (ignored: Exception) {}
        }
    }

    // ------------------------------------------------------------ gallery

    private fun isAudio(f: File) = f.extension.lowercase() == "m4a"
    private fun mimeFor(f: File) = if (isAudio(f)) "audio/mp4" else "video/mp4"

    private fun saveToGallery(file: File, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < 29 &&
            ContextCompat.checkSelfPermission(activity, Manifest.permission.WRITE_EXTERNAL_STORAGE) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            if (pendingGallery != null) throw BridgeError("busy", "Already asking for permission")
            pendingGallery = file to result
            ActivityCompat.requestPermissions(
                activity, arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE), STORAGE_REQUEST,
            )
            return
        }
        io.execute {
            try {
                val saved = writeToGallery(file)
                main.post { result.success(saved) }
            } catch (e: Exception) {
                main.post { report(result, if (e is BridgeError) e else BridgeError("gallery", e.message ?: e.toString())) }
            }
        }
    }

    /** Returns true when the result belonged to this bridge. */
    fun onRequestPermissionsResult(requestCode: Int, grantResults: IntArray): Boolean {
        if (requestCode != STORAGE_REQUEST) return false
        val (file, result) = pendingGallery ?: return true
        pendingGallery = null
        if (grantResults.firstOrNull() != PackageManager.PERMISSION_GRANTED) {
            result.error("permission", "Storage permission denied", null)
        } else {
            saveToGallery(file, result)
        }
        return true
    }

    private fun writeToGallery(file: File): Map<String, Any?> {
        val audio = isAudio(file)
        val folder = (if (audio) Environment.DIRECTORY_MUSIC else Environment.DIRECTORY_MOVIES) + "/VROQ"
        if (Build.VERSION.SDK_INT >= 29) {
            val collection = if (audio) {
                MediaStore.Audio.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
            } else {
                MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
            }
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, file.name)
                put(MediaStore.MediaColumns.MIME_TYPE, mimeFor(file))
                put(MediaStore.MediaColumns.RELATIVE_PATH, folder)
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
            val resolver = activity.contentResolver
            val uri = resolver.insert(collection, values) ?: throw BridgeError("gallery", "MediaStore refused the file")
            try {
                val out = resolver.openOutputStream(uri, "w") ?: throw BridgeError("gallery", "Cannot write")
                out.use { o -> FileInputStream(file).use { it.copyTo(o, 1 shl 20) } }
                resolver.update(uri, ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }, null, null)
            } catch (e: Exception) {
                try { resolver.delete(uri, null, null) } catch (ignored: Exception) {}
                throw e
            }
            return mapOf("uri" to uri.toString(), "folder" to folder, "mime" to mimeFor(file))
        }
        @Suppress("DEPRECATION")
        val dir = File(
            Environment.getExternalStoragePublicDirectory(
                if (audio) Environment.DIRECTORY_MUSIC else Environment.DIRECTORY_MOVIES,
            ),
            "VROQ",
        )
        if (!dir.isDirectory && !dir.mkdirs()) throw BridgeError("gallery", "Cannot create $dir")
        var dest = File(dir, file.name)
        var n = 2
        while (dest.exists()) dest = File(dir, "${file.nameWithoutExtension} ($n).${file.extension}").also { n++ }
        file.copyTo(dest)
        MediaScannerConnection.scanFile(activity, arrayOf(dest.path), arrayOf(mimeFor(file)), null)
        val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.updates", file)
        return mapOf("uri" to uri.toString(), "folder" to folder, "mime" to mimeFor(file))
    }

    private fun share(file: File) {
        val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.updates", file)
        val send = Intent(Intent.ACTION_SEND).apply {
            type = mimeFor(file)
            putExtra(Intent.EXTRA_STREAM, uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        activity.startActivity(Intent.createChooser(send, null))
    }

    private fun open(uri: Uri, mime: String) {
        val view = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, mime)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        try {
            activity.startActivity(view)
        } catch (e: Exception) {
            throw BridgeError("no_app", "No app can open this file")
        }
    }

    // ------------------------------------------------------------ helpers

    private fun safeBase(raw: String): String {
        var n = raw.replace(Regex("[\\\\/:*?\"<>|\\x00-\\x1f]"), "_").trim().trimStart('.')
        if (n.length > MAX_FILE_NAME - 20) n = n.substring(0, MAX_FILE_NAME - 20).trim()
        return n.ifBlank { "Video" }
    }

    private fun uniqueOutput(name: String): File {
        val ext = name.substringAfterLast('.', "")
        val base = if (ext.isEmpty()) name else name.removeSuffix(".$ext")
        var f = File(toolsDir, name)
        var n = 2
        while (f.exists()) f = File(toolsDir, "$base ($n).$ext").also { n++ }
        return f
    }

    /** A finished result: must be a file directly inside cache/tools. */
    private fun produced(path: String?): File {
        require(path != null) { "path is required" }
        val dir = toolsDir.canonicalFile
        val f = File(path).canonicalFile
        require(f.parentFile == dir && f.isFile) { "Not a download result" }
        return f
    }

    private fun report(result: MethodChannel.Result, e: Exception) {
        when (e) {
            is BridgeError -> result.error(e.code, e.message, null)
            is IllegalArgumentException -> result.error("ARG", e.message, null)
            else -> result.error("io", e.message ?: e.toString(), null)
        }
    }

    private fun async(result: MethodChannel.Result, body: () -> Map<String, Any?>) {
        io.execute {
            try {
                val v = body()
                main.post { result.success(v) }
            } catch (e: Exception) {
                val err = translate(e)
                main.post { report(result, err) }
            }
        }
    }
}

/** NewPipeExtractor's HTTP client: plain HttpURLConnection, no OkHttp. */
object HttpDownloader : Downloader() {
    override fun execute(request: Request): Response {
        val c = (URL(request.url()).openConnection() as HttpURLConnection).apply {
            requestMethod = request.httpMethod()
            instanceFollowRedirects = true
            connectTimeout = 30_000
            readTimeout = 30_000
            setRequestProperty("User-Agent", YoutubeBridge.USER_AGENT)
        }
        try {
            for ((name, values) in request.headers()) {
                // Android's HttpURLConnection unzips only when it set gzip itself.
                if (name.equals("Accept-Encoding", ignoreCase = true)) continue
                values.forEachIndexed { i, v ->
                    if (i == 0) c.setRequestProperty(name, v) else c.addRequestProperty(name, v)
                }
            }
            val body = request.dataToSend()
            if (body != null) {
                c.doOutput = true
                c.setFixedLengthStreamingMode(body.size)
                c.outputStream.use { it.write(body) }
            }
            val code = c.responseCode
            if (code == 429) throw ReCaptchaException("reCaptcha Challenge requested", request.url())
            val stream = try { c.inputStream } catch (e: IOException) { c.errorStream }
            val text = stream?.use { it.readBytes().toString(Charsets.UTF_8) } ?: ""
            val headers = HashMap<String, List<String>>()
            for ((k, v) in c.headerFields) if (k != null) headers[k] = v
            return Response(code, c.responseMessage ?: "", headers, text, c.url.toString())
        } finally {
            c.disconnect()
        }
    }
}
