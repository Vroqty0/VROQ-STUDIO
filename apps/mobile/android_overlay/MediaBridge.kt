package com.vroq.vroq_mobile

import android.app.Activity
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.AudioFormat
import android.media.ExifInterface
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.StatFs
import android.provider.OpenableColumns
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.nio.ByteOrder
import java.util.concurrent.Executors

/**
 * Channel "vroq/media": picks media with the system document picker (no
 * storage permission needed), copies it into the project folder with
 * progress, reads technical metadata and writes a small JPEG thumbnail.
 * "waveform" decodes an asset's sound once and stores its peaks (one byte
 * per 1/[PEAKS_PER_SECOND] s) for the timeline.
 *
 * Everything heavy runs on one background thread; results are posted back
 * on the main thread. Destination paths must be inside the app's private
 * data folder, so a bad path from Dart can never write elsewhere.
 */
class MediaBridge(
    private val activity: Activity,
    private val channel: MethodChannel,
) {
    companion object {
        const val PICK_REQUEST = 0x7621
        private const val THUMB_MAX = 320
        private const val SPACE_MARGIN = 64L * 1024 * 1024
        private const val PART = ".part"
        const val PEAKS_PER_SECOND = 50
        private const val MAX_PEAKS = PEAKS_PER_SECOND * 60 * 60 * 4 // 4 hours
    }

    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var pendingPick: MethodChannel.Result? = null

    private class BridgeError(val code: String, message: String) : Exception(message)

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "pick" -> pick(result)
            "import" -> {
                val uri = call.argument<String>("uri")
                val dest = call.argument<String>("dest")
                val thumb = call.argument<String>("thumb")
                val token = call.argument<String>("token") ?: ""
                if (uri == null || dest == null || thumb == null) {
                    result.error("ARG", "uri, dest and thumb are required", null)
                } else {
                    runAsync(result) { importUri(Uri.parse(uri), dest, thumb, token) }
                }
            }
            "probe" -> {
                val path = call.argument<String>("path")
                val thumb = call.argument<String>("thumb")
                if (path == null) {
                    result.error("ARG", "path is required", null)
                } else {
                    runAsync(result) {
                        val file = insideAppData(path)
                        probe(file, null, thumb?.let { insideAppData(it) })
                    }
                }
            }
            "waveform" -> {
                val path = call.argument<String>("path")
                val dest = call.argument<String>("dest")
                if (path == null || dest == null) {
                    result.error("ARG", "path and dest are required", null)
                } else {
                    runAsync(result) { waveform(insideAppData(path), insideAppData(dest)) }
                }
            }
            else -> result.notImplemented()
        }
    }

    // ---------------------------------------------------------------- waveform

    /**
     * Decodes the first audio track to PCM and writes, for every
     * 1/PEAKS_PER_SECOND s, the loudest sample of any channel scaled to
     * 0..255. Returns {count, perSecond}; count 0 means no audio track.
     */
    private fun waveform(src: File, dest: File): Map<String, Any?> {
        if (!src.isFile) throw BridgeError("missing", "Media file is missing")
        val ex = MediaExtractor()
        var codec: MediaCodec? = null
        try {
            ex.setDataSource(src.path)
            var track = -1
            for (i in 0 until ex.trackCount) {
                if (ex.getTrackFormat(i).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true) {
                    track = i
                    break
                }
            }
            if (track < 0) return mapOf("count" to 0, "perSecond" to PEAKS_PER_SECOND)
            val format = ex.getTrackFormat(track)
            ex.selectTrack(track)
            var sampleRate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            var channels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT).coerceAtLeast(1)
            var float = false
            val dec = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME)!!)
            codec = dec
            dec.configure(format, null, null, 0)
            dec.start()

            val peaks = java.io.ByteArrayOutputStream(1 shl 16)
            var perBucket = maxOf(1, sampleRate / PEAKS_PER_SECOND)
            var inBucket = 0
            var bucketMax = 0f
            val info = MediaCodec.BufferInfo()
            var inputDone = false
            var outputDone = false
            while (!outputDone && peaks.size() < MAX_PEAKS) {
                if (!inputDone) {
                    val ii = dec.dequeueInputBuffer(10_000)
                    if (ii >= 0) {
                        val buf = dec.getInputBuffer(ii)!!
                        val n = ex.readSampleData(buf, 0)
                        if (n < 0) {
                            dec.queueInputBuffer(ii, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inputDone = true
                        } else {
                            dec.queueInputBuffer(ii, 0, n, ex.sampleTime, 0)
                            ex.advance()
                        }
                    }
                }
                val oi = dec.dequeueOutputBuffer(info, 10_000)
                if (oi == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    val f = dec.outputFormat
                    if (f.containsKey(MediaFormat.KEY_SAMPLE_RATE)) sampleRate = f.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                    if (f.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
                        channels = f.getInteger(MediaFormat.KEY_CHANNEL_COUNT).coerceAtLeast(1)
                    }
                    float = Build.VERSION.SDK_INT >= 24 && f.containsKey(MediaFormat.KEY_PCM_ENCODING) &&
                        f.getInteger(MediaFormat.KEY_PCM_ENCODING) == AudioFormat.ENCODING_PCM_FLOAT
                    perBucket = maxOf(1, sampleRate / PEAKS_PER_SECOND)
                } else if (oi >= 0) {
                    val out = dec.getOutputBuffer(oi)
                    if (out != null && info.size > 0) {
                        out.position(info.offset)
                        out.limit(info.offset + info.size)
                        val bytesPerSample = if (float) 4 else 2
                        val frames = info.size / (bytesPerSample * channels)
                        val order = out.order(ByteOrder.nativeOrder())
                        val shorts = if (float) null else order.asShortBuffer()
                        val floats = if (float) order.asFloatBuffer() else null
                        var k = 0
                        for (fi in 0 until frames) {
                            var m = 0f
                            for (c in 0 until channels) {
                                val v = if (floats != null) {
                                    kotlin.math.abs(floats.get(k))
                                } else {
                                    kotlin.math.abs(shorts!!.get(k).toInt()) / 32768f
                                }
                                if (v > m) m = v
                                k++
                            }
                            if (m > bucketMax) bucketMax = m
                            if (++inBucket >= perBucket) {
                                peaks.write((bucketMax.coerceIn(0f, 1f) * 255f).toInt())
                                inBucket = 0
                                bucketMax = 0f
                            }
                        }
                    }
                    dec.releaseOutputBuffer(oi, false)
                    if ((info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) outputDone = true
                }
            }
            if (inBucket > 0) peaks.write((bucketMax.coerceIn(0f, 1f) * 255f).toInt())

            dest.parentFile?.mkdirs()
            val tmp = File(dest.path + PART)
            FileOutputStream(tmp).use { peaks.writeTo(it) }
            if (!tmp.renameTo(dest)) throw BridgeError("io", "Could not save the waveform")
            return mapOf("count" to peaks.size(), "perSecond" to PEAKS_PER_SECOND)
        } catch (e: BridgeError) {
            throw e
        } catch (e: Exception) {
            throw BridgeError("unsupported", e.message ?: "Audio could not be decoded")
        } finally {
            try { codec?.stop() } catch (ignored: Exception) {}
            try { codec?.release() } catch (ignored: Exception) {}
            ex.release()
        }
    }

    // ---------------------------------------------------------------- picker

    private fun pick(result: MethodChannel.Result) {
        if (pendingPick != null) {
            result.error("BUSY", "A picker is already open", null)
            return
        }
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
            putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("video/*", "audio/*", "image/*"))
            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
        }
        pendingPick = result
        try {
            activity.startActivityForResult(intent, PICK_REQUEST)
        } catch (e: Exception) {
            pendingPick = null
            result.error("NO_PICKER", e.message, null)
        }
    }

    /** Returns true when the result belonged to the picker. */
    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != PICK_REQUEST) return false
        val result = pendingPick ?: return true
        pendingPick = null
        if (resultCode != Activity.RESULT_OK || data == null) {
            result.success(emptyList<Map<String, Any?>>())
            return true
        }
        val uris = mutableListOf<Uri>()
        val clip = data.clipData
        if (clip != null) {
            for (i in 0 until clip.itemCount) uris.add(clip.getItemAt(i).uri)
        } else {
            data.data?.let { uris.add(it) }
        }
        result.success(uris.map { describe(it) })
        return true
    }

    private fun describe(uri: Uri): Map<String, Any?> {
        var name: String? = null
        var size: Long = -1
        try {
            activity.contentResolver.query(
                uri,
                arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE),
                null, null, null,
            )?.use { c ->
                if (c.moveToFirst()) {
                    val ni = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    val si = c.getColumnIndex(OpenableColumns.SIZE)
                    if (ni >= 0 && !c.isNull(ni)) name = c.getString(ni)
                    if (si >= 0 && !c.isNull(si)) size = c.getLong(si)
                }
            }
        } catch (ignored: Exception) {
            // Name and size are optional; the copy itself reports failures.
        }
        return mapOf(
            "uri" to uri.toString(),
            "name" to (name ?: uri.lastPathSegment ?: "media"),
            "size" to size,
            "mime" to activity.contentResolver.getType(uri),
        )
    }

    // ---------------------------------------------------------------- import

    private fun importUri(uri: Uri, destPath: String, thumbPath: String, token: String): Map<String, Any?> {
        val dest = insideAppData(destPath)
        val thumb = insideAppData(thumbPath)
        val info = describe(uri)
        val total = (info["size"] as Long?) ?: -1L
        val mime = info["mime"] as String?

        dest.parentFile?.mkdirs()
        val free = StatFs(dest.parentFile!!.path).availableBytes
        if (total > 0 && total + SPACE_MARGIN > free) {
            throw BridgeError("no_space", "Not enough free space")
        }

        val part = File(dest.path + PART)
        try {
            val input = activity.contentResolver.openInputStream(uri)
                ?: throw BridgeError("unreadable", "Cannot open the selected file")
            input.use { ins ->
                FileOutputStream(part).use { out ->
                    val buf = ByteArray(1 shl 20)
                    var copied = 0L
                    var lastReport = 0L
                    while (true) {
                        val n = ins.read(buf)
                        if (n < 0) break
                        out.write(buf, 0, n)
                        copied += n
                        val now = System.currentTimeMillis()
                        if (now - lastReport > 200) {
                            lastReport = now
                            reportProgress(token, copied, total)
                        }
                    }
                    out.flush()
                    out.fd.sync()
                    reportProgress(token, copied, total)
                }
            }
            if (!part.renameTo(dest)) throw BridgeError("io", "Could not finalise the copy")
        } catch (e: Exception) {
            part.delete()
            if (e is BridgeError) throw e
            throw BridgeError("io", e.message ?: "Copy failed")
        }

        return try {
            probe(dest, mime, thumb)
        } catch (e: Exception) {
            dest.delete()
            thumb.delete()
            throw e
        }
    }

    private fun reportProgress(token: String, bytes: Long, total: Long) {
        main.post {
            channel.invokeMethod(
                "progress",
                mapOf("token" to token, "bytes" to bytes, "total" to total),
            )
        }
    }

    // ---------------------------------------------------------------- probe

    private fun probe(file: File, mimeHint: String?, thumb: File?): Map<String, Any?> {
        val guess = mimeHint ?: guessMime(file)
        val out = if (guess != null && guess.startsWith("image/")) {
            probeImage(file, guess, thumb)
        } else {
            probeAv(file, guess, thumb)
        }
        return out + mapOf("sizeBytes" to file.length())
    }

    private fun guessMime(file: File): String? =
        android.webkit.MimeTypeMap.getSingleton()
            .getMimeTypeFromExtension(file.extension.lowercase())

    private fun probeImage(file: File, mime: String, thumb: File?): Map<String, Any?> {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(file.path, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) {
            throw BridgeError("unsupported", "Image could not be decoded")
        }
        val rotation = try {
            when (ExifInterface(file.path).getAttributeInt(
                ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL,
            )) {
                ExifInterface.ORIENTATION_ROTATE_90 -> 90
                ExifInterface.ORIENTATION_ROTATE_180 -> 180
                ExifInterface.ORIENTATION_ROTATE_270 -> 270
                else -> 0
            }
        } catch (ignored: Exception) {
            0
        }
        var wroteThumb = false
        if (thumb != null) {
            var sample = 1
            while (bounds.outWidth / (sample * 2) >= THUMB_MAX &&
                bounds.outHeight / (sample * 2) >= THUMB_MAX
            ) {
                sample *= 2
            }
            val opts = BitmapFactory.Options().apply { inSampleSize = sample }
            BitmapFactory.decodeFile(file.path, opts)?.let { bmp ->
                wroteThumb = writeThumb(rotate(bmp, rotation), thumb)
            }
        }
        return mapOf(
            "kind" to "image",
            "mime" to (bounds.outMimeType ?: mime),
            "width" to bounds.outWidth,
            "height" to bounds.outHeight,
            "rotation" to rotation,
            "thumb" to wroteThumb,
        )
    }

    private fun probeAv(file: File, mime: String?, thumb: File?): Map<String, Any?> {
        val r = MediaMetadataRetriever()
        try {
            try {
                r.setDataSource(file.path)
            } catch (e: Exception) {
                throw BridgeError("unsupported", "Unsupported or damaged media")
            }
            fun key(k: Int): String? = try { r.extractMetadata(k) } catch (ignored: Exception) { null }

            val hasVideo = key(MediaMetadataRetriever.METADATA_KEY_HAS_VIDEO) == "yes"
            val hasAudio = key(MediaMetadataRetriever.METADATA_KEY_HAS_AUDIO) == "yes"
            if (!hasVideo && !hasAudio) {
                throw BridgeError("unsupported", "No audio or video stream found")
            }
            var durationUs = key(MediaMetadataRetriever.METADATA_KEY_DURATION)
                ?.toLongOrNull()?.times(1000)

            val out = mutableMapOf<String, Any?>(
                "kind" to if (hasVideo) "video" else "audio",
                "mime" to (key(MediaMetadataRetriever.METADATA_KEY_MIMETYPE) ?: mime),
                "bitrate" to key(MediaMetadataRetriever.METADATA_KEY_BITRATE)?.toLongOrNull(),
            )
            if (hasVideo) {
                out["width"] = key(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull()
                out["height"] = key(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull()
                out["rotation"] = key(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)
                    ?.toIntOrNull()?.let { ((it % 360) + 360) % 360 } ?: 0
            }

            // Per-stream details (codec, frame rate, sample rate) and a
            // microsecond-precise duration come from the extractor.
            val ex = MediaExtractor()
            try {
                ex.setDataSource(file.path)
                for (i in 0 until ex.trackCount) {
                    val f = ex.getTrackFormat(i)
                    val m = f.getString(MediaFormat.KEY_MIME) ?: continue
                    if (f.containsKey(MediaFormat.KEY_DURATION)) {
                        val d = f.getLong(MediaFormat.KEY_DURATION)
                        if (d > (durationUs ?: 0L)) durationUs = d
                    }
                    if (m.startsWith("video/") && out["videoCodec"] == null) {
                        out["videoCodec"] = m
                        frameRate(f)?.let { out["frameRate"] = it }
                    } else if (m.startsWith("audio/") && out["audioCodec"] == null) {
                        out["audioCodec"] = m
                        if (f.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
                            out["sampleRate"] = f.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                        }
                        if (f.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
                            out["channels"] = f.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                        }
                    }
                }
            } catch (ignored: Exception) {
                // Metadata above is still valid without stream details.
            } finally {
                ex.release()
            }
            out["durationUs"] = durationUs

            var wroteThumb = false
            if (thumb != null) {
                val bmp: Bitmap? = if (hasVideo) {
                    val at = minOf(1_000_000L, (durationUs ?: 0L) / 3)
                    try {
                        if (Build.VERSION.SDK_INT >= 27) {
                            r.getScaledFrameAtTime(
                                at, MediaMetadataRetriever.OPTION_CLOSEST_SYNC,
                                THUMB_MAX, THUMB_MAX,
                            )
                        } else {
                            r.getFrameAtTime(at, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
                        }
                    } catch (ignored: Exception) {
                        null
                    }
                } else {
                    r.embeddedPicture?.let { BitmapFactory.decodeByteArray(it, 0, it.size) }
                }
                if (bmp != null) wroteThumb = writeThumb(bmp, thumb)
            }
            out["thumb"] = wroteThumb
            return out
        } finally {
            try { r.release() } catch (ignored: Exception) {}
        }
    }

    private fun frameRate(f: MediaFormat): Double? {
        if (!f.containsKey(MediaFormat.KEY_FRAME_RATE)) return null
        return try {
            f.getInteger(MediaFormat.KEY_FRAME_RATE).toDouble()
        } catch (ignored: Exception) {
            try { f.getFloat(MediaFormat.KEY_FRAME_RATE).toDouble() } catch (ignored: Exception) { null }
        }?.takeIf { it > 0 && it <= 1000 }
    }

    // ---------------------------------------------------------------- helpers

    private fun rotate(bmp: Bitmap, degrees: Int): Bitmap {
        if (degrees == 0) return bmp
        val m = Matrix().apply { postRotate(degrees.toFloat()) }
        return Bitmap.createBitmap(bmp, 0, 0, bmp.width, bmp.height, m, true)
    }

    private fun writeThumb(src: Bitmap, target: File): Boolean = try {
        val scale = minOf(1f, THUMB_MAX.toFloat() / maxOf(src.width, src.height))
        val bmp = if (scale < 1f) {
            Bitmap.createScaledBitmap(
                src, maxOf(1, (src.width * scale).toInt()), maxOf(1, (src.height * scale).toInt()), true,
            )
        } else {
            src
        }
        target.parentFile?.mkdirs()
        val tmp = File(target.path + PART)
        FileOutputStream(tmp).use { bmp.compress(Bitmap.CompressFormat.JPEG, 80, it) }
        tmp.renameTo(target)
    } catch (ignored: Exception) {
        false
    }

    private fun insideAppData(path: String): File {
        val root = File(activity.applicationInfo.dataDir).canonicalFile
        val f = File(path).canonicalFile
        if (!f.path.startsWith(root.path + File.separator)) {
            throw BridgeError("ARG", "Path must be inside the app's private folder")
        }
        return f
    }

    private fun runAsync(result: MethodChannel.Result, body: () -> Map<String, Any?>) {
        worker.execute {
            try {
                val value = body()
                main.post { result.success(value) }
            } catch (e: BridgeError) {
                main.post { result.error(e.code, e.message, null) }
            } catch (e: Exception) {
                main.post { result.error("io", e.message ?: e.toString(), null) }
            }
        }
    }

    fun dispose() {
        worker.shutdown()
    }
}
