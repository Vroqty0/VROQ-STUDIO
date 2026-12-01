package com.vroq.vroq_mobile

import android.app.Activity
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.media.ExifInterface
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.StatFs
import android.os.SystemClock
import android.view.WindowManager
import androidx.annotation.OptIn
import androidx.core.content.FileProvider
import androidx.media3.common.Effect
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.ChannelMixingAudioProcessor
import androidx.media3.common.audio.ChannelMixingMatrix
import androidx.media3.common.audio.SonicAudioProcessor
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.Presentation
import androidx.media3.transformer.Composition
import androidx.media3.transformer.DefaultEncoderFactory
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.EditedMediaItemSequence
import androidx.media3.transformer.Effects
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.ProgressHolder
import androidx.media3.transformer.Transformer
import androidx.media3.transformer.VideoEncoderSettings
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.RandomAccessFile
import java.util.concurrent.Executors
import kotlin.math.max
import kotlin.math.roundToLong

/**
 * Channel "vroq/export": renders the timeline to an H.264/AAC MP4 (or an
 * AAC M4A for audio-only timelines) with Media3 Transformer (hardware
 * MediaCodec encoders, no FFmpeg).
 *
 * The first sequence is the picture track (or, in audio mode, the first
 * audio track); every other audio track is a further sequence that
 * Transformer mixes in. Every audio input is converted to 44.1 kHz stereo
 * first, because the mixer needs one PCM format. Gaps in audio sequences
 * are cut from one silent WAV.
 *
 * Dart sends the sequence already cut (see export_plan.dart): video parts
 * with their source range, stills and black gaps with a duration. Stills
 * are decoded here first (EXIF rotation applied, downscaled) and gaps
 * become one black PNG, so Transformer only sees plain files. Every item
 * is letterboxed into the output size. Audio missing from stills, gaps or
 * silent videos is filled with silence.
 *
 * The file is written to cache/exports/ and only becomes visible to the
 * user through "Save as" (system document screen) or the share sheet, so
 * no storage permission is needed. While it runs, ExportService keeps the
 * app in the foreground (notification with progress and Cancel), so it
 * survives switching to another app.
 */
@OptIn(markerClass = [UnstableApi::class])
class ExportBridge(
    private val activity: Activity,
    private val channel: MethodChannel,
) {
    companion object {
        const val SAVE_REQUEST = 0x7622
        private const val POLL_MS = 250L
        private const val SPACE_MARGIN = 100L * 1024 * 1024
        private const val MAX_FILE_NAME = 80
        private const val SAMPLE_RATE = 44_100
        private const val NOTIFY_PERMISSION_REQUEST = 0x7625
    }

    private class BridgeError(val code: String, message: String) : Exception(message)

    private val main = Handler(Looper.getMainLooper())
    private val io = Executors.newSingleThreadExecutor()
    private var job: Job? = null
    private var pendingSave: Pair<File, MethodChannel.Result>? = null

    private val exportDir: File get() = File(activity.cacheDir, "exports")

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "export" -> start(call, result)
                "cancel" -> {
                    cancel()
                    result.success(null)
                }
                "saveAs" -> {
                    val file = exported(call.argument<String>("path"))
                    saveAs(file, call.argument<String>("fileName") ?: file.name, result)
                }
                "share" -> {
                    share(exported(call.argument<String>("path")))
                    result.success(null)
                }
                "clearCache" -> {
                    if (job == null) {
                        exportDir.listFiles()?.forEach { it.deleteRecursively() }
                    }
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
        io.shutdown()
    }

    // ------------------------------------------------------------- export

    private inner class Job(
        val result: MethodChannel.Result,
        val work: File,
        val title: String,
    ) {
        var transformer: Transformer? = null
        var finished = false
        val startedAt = SystemClock.elapsedRealtime()
        val holder = ProgressHolder()

        val poll = object : Runnable {
            override fun run() {
                val t = transformer ?: return
                if (finished) return
                if (t.getProgress(holder) == Transformer.PROGRESS_STATE_AVAILABLE) {
                    channel.invokeMethod("progress", mapOf("progress" to holder.progress / 100.0))
                    ExportService.update(activity, title, holder.progress)
                }
                main.postDelayed(this, POLL_MS)
            }
        }

        /** Ends the job exactly once; later calls do nothing. */
        fun finish(body: () -> Unit) {
            if (finished) return
            finished = true
            main.removeCallbacks(poll)
            if (job === this) job = null
            activity.window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            ExportService.stop(activity)
            try {
                body() // may still move the output out of [work]
            } finally {
                io.execute { work.deleteRecursively() }
            }
        }
    }

    private fun start(call: MethodCall, result: MethodChannel.Result) {
        if (job != null || ExportService.active) {
            throw BridgeError("busy", "An export is already running")
        }
        val audioMode = call.argument<String>("mode") == "audio"
        val items = call.argument<List<Map<String, Any?>>>("items") ?: emptyList()
        require(items.isNotEmpty()) { "Nothing to export" }
        val beds = call.argument<List<List<Map<String, Any?>>>>("beds")
            ?.filter { it.isNotEmpty() } ?: emptyList()
        val width = call.argument<Number>("width")?.toInt() ?: 0
        val height = call.argument<Number>("height")?.toInt() ?: 0
        if (!audioMode) require(width in 2..4096 && height in 2..4096) { "Bad output size" }
        val fps = (call.argument<Number>("fps")?.toInt() ?: 30).coerceIn(1, 120)
        val muted = call.argument<Boolean>("muted") ?: false
        val ext = if (audioMode) "m4a" else "mp4"
        val name = safeName(call.argument<String>("fileName") ?: "VROQ.$ext", ext)
        val requestedBitrate = call.argument<Number>("videoBitrateBps")?.toLong()

        exportDir.mkdirs()
        val work = File(exportDir, "work-${System.currentTimeMillis()}")
        work.mkdirs()
        val j = Job(result, work, name)
        job = j
        activity.window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        askNotificationPermissionOnce()
        ExportService.onCancel = { if (job === j) cancel() }
        ExportService.start(activity, name)

        // Decoding stills can take a moment; keep it off the main thread.
        io.execute {
            try {
                if (StatFs(exportDir.path).availableBytes < SPACE_MARGIN) {
                    throw BridgeError("no_space", "Not enough free space")
                }
                val silence = SilenceSource(work)
                val sequences = ArrayList<EditedMediaItemSequence>()
                sequences.add(
                    EditedMediaItemSequence(
                        if (audioMode) {
                            buildAudioSequence(items, silence)
                        } else {
                            buildSequence(items, width, height, fps, muted, work)
                        },
                    ),
                )
                for (bed in beds) {
                    sequences.add(EditedMediaItemSequence(buildAudioSequence(bed, silence)))
                }
                val hasSound = audioMode || !muted || beds.isNotEmpty()
                main.post {
                    begin(j, sequences, hasSound, audioMode, width, height, fps, name, requestedBitrate)
                }
            } catch (e: Exception) {
                main.post { fail(j, e) }
            }
        }
    }

    private fun begin(
        j: Job,
        sequences: List<EditedMediaItemSequence>,
        hasSound: Boolean,
        audioMode: Boolean,
        width: Int,
        height: Int,
        fps: Int,
        name: String,
        requestedBitrate: Long?,
    ) {
        if (j.finished) return // cancelled while preparing
        val output = uniqueOutput(name)
        val temp = File(j.work, if (audioMode) "out.m4a" else "out.mp4")
        val composition = Composition.Builder(sequences)
            // Stills, gaps and silent clips have no audio: pad with silence.
            .experimentalSetForceAudioTrack(hasSound && !audioMode)
            .build()

        // Project setting, else roughly 0.1 bit per pixel per frame.
        val bitrate = (requestedBitrate ?: (maxOf(2, width).toLong() * maxOf(2, height) * fps / 10))
            .coerceIn(500_000L, 50_000_000L).toInt()
        val encoders = DefaultEncoderFactory.Builder(activity)
            .setRequestedVideoEncoderSettings(
                VideoEncoderSettings.Builder().setBitrate(bitrate).build(),
            )
            .build()

        val transformer = Transformer.Builder(activity)
            .setVideoMimeType(MimeTypes.VIDEO_H264)
            .setAudioMimeType(MimeTypes.AUDIO_AAC)
            .setEncoderFactory(encoders)
            .addListener(object : Transformer.Listener {
                override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                    j.finish {
                        try {
                            if (!temp.isFile || temp.length() == 0L) {
                                throw BridgeError("export", "Empty output")
                            }
                            if (!temp.renameTo(output)) {
                                temp.copyTo(output, overwrite = true)
                            }
                            j.result.success(
                                mapOf(
                                    "path" to output.path,
                                    "sizeBytes" to output.length(),
                                    "elapsedMs" to (SystemClock.elapsedRealtime() - j.startedAt),
                                ),
                            )
                        } catch (e: Exception) {
                            output.delete()
                            reportError(j.result, e)
                        }
                    }
                }

                override fun onError(
                    composition: Composition,
                    exportResult: ExportResult,
                    exportException: ExportException,
                ) {
                    j.finish {
                        j.result.error("export", exportException.errorCodeName, exportException.message)
                    }
                }
            })
            .build()
        // Each item is letterboxed into the output frame (black bars).
        j.transformer = transformer
        try {
            transformer.start(composition, temp.path)
            main.postDelayed(j.poll, POLL_MS)
        } catch (e: Exception) {
            fail(j, e)
        }
    }

    private fun fail(j: Job, e: Exception) = j.finish { reportError(j.result, e) }

    private fun reportError(result: MethodChannel.Result, e: Exception) {
        when (e) {
            is BridgeError -> result.error(e.code, e.message, null)
            is IllegalArgumentException -> result.error("ARG", e.message, null)
            else -> result.error("io", e.message ?: e.toString(), null)
        }
    }

    private fun cancel() {
        val j = job ?: return
        j.transformer?.cancel()
        j.finish { j.result.error("cancelled", "Export cancelled", null) }
    }

    // ------------------------------------------------------------- sequence

    private fun buildSequence(
        items: List<Map<String, Any?>>,
        width: Int,
        height: Int,
        fps: Int,
        muted: Boolean,
        work: File,
    ): List<EditedMediaItem> {
        val presentation = listOf<Effect>(
            Presentation.createForWidthAndHeight(width, height, Presentation.LAYOUT_SCALE_TO_FIT),
        )
        // Fresh audio processors per item: they keep state.
        val frame = Effects(emptyList(), presentation)
        fun withAudio() = Effects(normalizeAudio(), presentation)
        var black: File? = null
        val out = ArrayList<EditedMediaItem>(items.size)
        items.forEachIndexed { i, item ->
            val durationUs = (item["durationUs"] as? Number)?.toLong() ?: 0L
            require(durationUs >= 1000L) { "Item $i is too short" }
            when (val kind = item["kind"] as? String) {
                "video" -> {
                    val file = insideAppData(item["path"] as? String)
                    val start = ((item["startUs"] as? Number)?.toLong() ?: 0L).coerceAtLeast(0L)
                    val end = (item["endUs"] as? Number)?.toLong() ?: (start + durationUs)
                    require(end > start) { "Item $i ends before it starts" }
                    val media = MediaItem.Builder()
                        .setUri(Uri.fromFile(file))
                        .setClippingConfiguration(
                            MediaItem.ClippingConfiguration.Builder()
                                .setStartPositionMs(start / 1000L)
                                .setEndPositionMs(end / 1000L)
                                .build(),
                        )
                        .build()
                    out.add(
                        EditedMediaItem.Builder(media)
                            .setEffects(if (muted) frame else withAudio())
                            .setRemoveAudio(muted)
                            .build(),
                    )
                }
                "image", "gap" -> {
                    val still = if (kind == "image") {
                        prepareStill(insideAppData(item["path"] as? String), width, height, File(work, "still-$i.jpg"))
                    } else {
                        black ?: blackFrame(width, height, File(work, "black.png")).also { black = it }
                    }
                    val ms = max(1L, (durationUs / 1000.0).roundToLong())
                    val media = MediaItem.Builder()
                        .setUri(Uri.fromFile(still))
                        .setMimeType(if (still.name.endsWith(".png")) MimeTypes.IMAGE_PNG else MimeTypes.IMAGE_JPEG)
                        .setImageDurationMs(ms)
                        .build()
                    out.add(
                        EditedMediaItem.Builder(media)
                            .setDurationUs(ms * 1000L)
                            .setFrameRate(fps)
                            .setEffects(frame)
                            .build(),
                    )
                }
                else -> throw IllegalArgumentException("Unknown item kind $kind")
            }
        }
        return out
    }

    /** 44.1 kHz stereo 16-bit, the one format the mixer gets. */
    private fun normalizeAudio(): List<AudioProcessor> {
        val channels = ChannelMixingAudioProcessor().apply {
            putChannelMixingMatrix(ChannelMixingMatrix.create(1, 2))
            putChannelMixingMatrix(ChannelMixingMatrix.create(2, 2))
        }
        val rate = SonicAudioProcessor().apply { setOutputSampleRateHz(SAMPLE_RATE) }
        return listOf(channels, rate)
    }

    /**
     * An audio-only sequence: "audio" items play the sound of a file range
     * (any picture is dropped), "gap" items are silence.
     */
    private fun buildAudioSequence(
        items: List<Map<String, Any?>>,
        silence: SilenceSource,
    ): List<EditedMediaItem> = items.mapIndexed { i, item ->
        val durationUs = (item["durationUs"] as? Number)?.toLong() ?: 0L
        require(durationUs >= 1000L) { "Audio item $i is too short" }
        val (file, start, end) = when (val kind = item["kind"] as? String) {
            "audio", "video" -> {
                val f = insideAppData(item["path"] as? String)
                val s = ((item["startUs"] as? Number)?.toLong() ?: 0L).coerceAtLeast(0L)
                val e = (item["endUs"] as? Number)?.toLong() ?: (s + durationUs)
                require(e > s) { "Audio item $i ends before it starts" }
                Triple(f, s, e)
            }
            "gap" -> Triple(silence.fileFor(durationUs), 0L, durationUs)
            else -> throw IllegalArgumentException("Unknown audio item kind $kind")
        }
        val media = MediaItem.Builder()
            .setUri(Uri.fromFile(file))
            .setClippingConfiguration(
                MediaItem.ClippingConfiguration.Builder()
                    .setStartPositionMs(start / 1000L)
                    .setEndPositionMs(end / 1000L)
                    .build(),
            )
            .build()
        EditedMediaItem.Builder(media)
            .setRemoveVideo(true)
            .setEffects(Effects(normalizeAudio(), emptyList()))
            .build()
    }

    /**
     * One silent 44.1 kHz stereo WAV in the work folder, grown on demand,
     * that every gap in an audio sequence is cut from.
     */
    private inner class SilenceSource(private val work: File) {
        private var file: File? = null
        private var lengthUs = 0L

        fun fileFor(durationUs: Long): File {
            val current = file
            if (current != null && lengthUs >= durationUs) return current
            // Round up to whole seconds plus one, so clipping never runs out.
            val seconds = durationUs / 1_000_000L + 2
            val f = File(work, "silence-$seconds.wav")
            writeSilentWav(f, seconds)
            file = f
            lengthUs = seconds * 1_000_000L
            return f
        }
    }

    private fun writeSilentWav(dest: File, seconds: Long) {
        val channels = 2
        val bytesPerFrame = 2 * channels
        val dataBytes = seconds * SAMPLE_RATE * bytesPerFrame
        require(dataBytes < Int.MAX_VALUE - 64) { "Gap is too long" }
        if (StatFs(dest.parentFile!!.path).availableBytes < dataBytes + SPACE_MARGIN) {
            throw BridgeError("no_space", "Not enough free space")
        }
        RandomAccessFile(dest, "rw").use { f ->
            f.setLength(0)
            fun le32(v: Int) = byteArrayOf(
                (v and 0xff).toByte(), (v shr 8 and 0xff).toByte(),
                (v shr 16 and 0xff).toByte(), (v shr 24 and 0xff).toByte(),
            )
            fun le16(v: Int) = byteArrayOf((v and 0xff).toByte(), (v shr 8 and 0xff).toByte())
            f.write("RIFF".toByteArray(Charsets.US_ASCII))
            f.write(le32((36 + dataBytes).toInt()))
            f.write("WAVEfmt ".toByteArray(Charsets.US_ASCII))
            f.write(le32(16))
            f.write(le16(1)) // PCM
            f.write(le16(channels))
            f.write(le32(SAMPLE_RATE))
            f.write(le32(SAMPLE_RATE * bytesPerFrame))
            f.write(le16(bytesPerFrame))
            f.write(le16(16))
            f.write("data".toByteArray(Charsets.US_ASCII))
            f.write(le32(dataBytes.toInt()))
            // Extending the file fills it with zeros = silence.
            f.setLength(44L + dataBytes)
        }
    }

    /** Asks for notification permission (Android 13+) once, for progress. */
    private fun askNotificationPermissionOnce() {
        if (android.os.Build.VERSION.SDK_INT < 33) return
        val perm = android.Manifest.permission.POST_NOTIFICATIONS
        if (androidx.core.content.ContextCompat.checkSelfPermission(activity, perm) ==
            android.content.pm.PackageManager.PERMISSION_GRANTED
        ) {
            return
        }
        val prefs = activity.getSharedPreferences("vroq_export", Activity.MODE_PRIVATE)
        if (prefs.getBoolean("askedNotifications", false)) return
        prefs.edit().putBoolean("askedNotifications", true).apply()
        androidx.core.app.ActivityCompat.requestPermissions(
            activity, arrayOf(perm), NOTIFY_PERMISSION_REQUEST,
        )
    }

    /** Decodes [src] upright and no larger than needed, as a JPEG. */
    private fun prepareStill(src: File, width: Int, height: Int, dest: File): File {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(src.path, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) {
            throw BridgeError("unsupported", "Cannot read image ${src.name}")
        }
        // Keep at most about twice the output's long side.
        val limit = 2 * max(width, height)
        var sample = 1
        while (max(bounds.outWidth, bounds.outHeight) / (sample * 2) >= limit) sample *= 2
        val decoded = BitmapFactory.decodeFile(
            src.path,
            BitmapFactory.Options().apply { inSampleSize = sample },
        ) ?: throw BridgeError("unsupported", "Cannot read image ${src.name}")

        val degrees = try {
            when (
                ExifInterface(src.path).getAttributeInt(
                    ExifInterface.TAG_ORIENTATION,
                    ExifInterface.ORIENTATION_NORMAL,
                )
            ) {
                ExifInterface.ORIENTATION_ROTATE_90 -> 90f
                ExifInterface.ORIENTATION_ROTATE_180 -> 180f
                ExifInterface.ORIENTATION_ROTATE_270 -> 270f
                else -> 0f
            }
        } catch (ignored: Exception) {
            0f
        }
        val upright = if (degrees != 0f) {
            val m = Matrix().apply { postRotate(degrees) }
            Bitmap.createBitmap(decoded, 0, 0, decoded.width, decoded.height, m, true)
                .also { if (it !== decoded) decoded.recycle() }
        } else {
            decoded
        }
        // Even sizes keep every encoder happy.
        val w = upright.width - upright.width % 2
        val h = upright.height - upright.height % 2
        val even = if (w != upright.width || h != upright.height) {
            Bitmap.createBitmap(upright, 0, 0, max(2, w), max(2, h))
                .also { if (it !== upright) upright.recycle() }
        } else {
            upright
        }
        FileOutputStream(dest).use { even.compress(Bitmap.CompressFormat.JPEG, 92, it) }
        even.recycle()
        return dest
    }

    private fun blackFrame(width: Int, height: Int, dest: File): File {
        val bmp = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        Canvas(bmp).drawColor(Color.BLACK)
        FileOutputStream(dest).use { bmp.compress(Bitmap.CompressFormat.PNG, 100, it) }
        bmp.recycle()
        return dest
    }

    // ------------------------------------------------------------- save / share

    private fun saveAs(file: File, fileName: String, result: MethodChannel.Result) {
        if (pendingSave != null) throw BridgeError("busy", "A save screen is already open")
        val ext = file.extension.lowercase()
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = mimeFor(file)
            putExtra(Intent.EXTRA_TITLE, safeName(fileName, ext))
        }
        pendingSave = file to result
        try {
            activity.startActivityForResult(intent, SAVE_REQUEST)
        } catch (e: Exception) {
            pendingSave = null
            throw BridgeError("no_picker", e.message ?: "No app can save files")
        }
    }

    /** Returns true when the result belonged to the save screen. */
    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != SAVE_REQUEST) return false
        val (file, result) = pendingSave ?: return true
        pendingSave = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(false)
            return true
        }
        io.execute {
            try {
                val out = activity.contentResolver.openOutputStream(uri, "w")
                    ?: throw BridgeError("io", "Cannot write to the chosen place")
                out.use { o -> FileInputStream(file).use { it.copyTo(o, 1 shl 20) } }
                main.post { result.success(true) }
            } catch (e: Exception) {
                main.post { reportError(result, e) }
            }
        }
        return true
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

    // ------------------------------------------------------------- paths

    private fun mimeFor(file: File): String =
        if (file.extension.equals("m4a", ignoreCase = true)) "audio/mp4" else "video/mp4"

    private fun safeName(raw: String, ext: String): String {
        val suffix = ".$ext"
        var n = raw.replace(Regex("[\\\\/:*?\"<>|\\x00-\\x1f]"), "_").trim().trimStart('.')
        if (!n.lowercase().endsWith(suffix)) n += suffix
        if (n.length > MAX_FILE_NAME) {
            n = n.substring(0, MAX_FILE_NAME - suffix.length).trim() + suffix
        }
        return if (n == suffix) "VROQ$suffix" else n
    }

    private fun uniqueOutput(name: String): File {
        val ext = name.substringAfterLast('.', "mp4")
        val base = name.removeSuffix(".$ext")
        var f = File(exportDir, name)
        var n = 2
        while (f.exists()) f = File(exportDir, "$base ($n).$ext").also { n++ }
        return f
    }

    /** A finished export: must be a file directly inside cache/exports. */
    private fun exported(path: String?): File {
        require(path != null) { "path is required" }
        val dir = exportDir.canonicalFile
        val f = File(path).canonicalFile
        require(f.parentFile == dir && f.isFile) { "Not an exported file" }
        return f
    }

    private fun insideAppData(path: String?): File {
        require(path != null) { "path is required" }
        val root = File(activity.applicationInfo.dataDir).canonicalFile
        val f = File(path).canonicalFile
        require(f.path.startsWith(root.path + File.separator)) {
            "Path must be inside the app's private folder"
        }
        if (!f.isFile) throw BridgeError("missing", "Media file is missing: ${f.name}")
        return f
    }
}
