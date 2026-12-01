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
import java.util.concurrent.Executors
import kotlin.math.max
import kotlin.math.roundToLong

/**
 * Channel "vroq/export": renders one timeline track to an H.264/AAC MP4
 * with Media3 Transformer (hardware MediaCodec encoders, no FFmpeg).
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
 * no storage permission is needed.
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
                "saveAs" -> saveAs(
                    exported(call.argument<String>("path")),
                    call.argument<String>("fileName") ?: "VROQ.mp4",
                    result,
                )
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

    private inner class Job(val result: MethodChannel.Result, val work: File) {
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
            try {
                body() // may still move the output out of [work]
            } finally {
                io.execute { work.deleteRecursively() }
            }
        }
    }

    private fun start(call: MethodCall, result: MethodChannel.Result) {
        if (job != null) throw BridgeError("busy", "An export is already running")
        val items = call.argument<List<Map<String, Any?>>>("items") ?: emptyList()
        require(items.isNotEmpty()) { "Nothing to export" }
        val width = call.argument<Number>("width")?.toInt() ?: 0
        val height = call.argument<Number>("height")?.toInt() ?: 0
        require(width in 2..4096 && height in 2..4096) { "Bad output size" }
        val fps = (call.argument<Number>("fps")?.toInt() ?: 30).coerceIn(1, 120)
        val muted = call.argument<Boolean>("muted") ?: false
        val name = safeName(call.argument<String>("fileName") ?: "VROQ.mp4")
        val requestedBitrate = call.argument<Number>("videoBitrateBps")?.toLong()

        exportDir.mkdirs()
        val work = File(exportDir, "work-${System.currentTimeMillis()}")
        work.mkdirs()
        val j = Job(result, work)
        job = j
        activity.window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)

        // Decoding stills can take a moment; keep it off the main thread.
        io.execute {
            try {
                if (StatFs(exportDir.path).availableBytes < SPACE_MARGIN) {
                    throw BridgeError("no_space", "Not enough free space")
                }
                val sequence = buildSequence(items, width, height, fps, muted, work)
                main.post { begin(j, sequence, width, height, fps, muted, name, requestedBitrate) }
            } catch (e: Exception) {
                main.post { fail(j, e) }
            }
        }
    }

    private fun begin(
        j: Job,
        edited: List<EditedMediaItem>,
        width: Int,
        height: Int,
        fps: Int,
        muted: Boolean,
        name: String,
        requestedBitrate: Long?,
    ) {
        if (j.finished) return // cancelled while preparing
        val output = uniqueOutput(name)
        val temp = File(j.work, "out.mp4")
        val composition = Composition.Builder(listOf(EditedMediaItemSequence(edited)))
            // Stills, gaps and silent clips have no audio: pad with silence.
            .experimentalSetForceAudioTrack(!muted)
            .build()

        // Project setting, else roughly 0.1 bit per pixel per frame.
        val bitrate = (requestedBitrate ?: (width.toLong() * height * fps / 10))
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
        val frame = Effects(
            emptyList(),
            listOf<Effect>(
                Presentation.createForWidthAndHeight(width, height, Presentation.LAYOUT_SCALE_TO_FIT),
            ),
        )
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
                            .setEffects(frame)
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
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "video/mp4"
            putExtra(Intent.EXTRA_TITLE, safeName(fileName))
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
            type = "video/mp4"
            putExtra(Intent.EXTRA_STREAM, uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        activity.startActivity(Intent.createChooser(send, null))
    }

    // ------------------------------------------------------------- paths

    private fun safeName(raw: String): String {
        var n = raw.replace(Regex("[\\\\/:*?\"<>|\\x00-\\x1f]"), "_").trim().trimStart('.')
        if (!n.lowercase().endsWith(".mp4")) n += ".mp4"
        if (n.length > MAX_FILE_NAME) n = n.substring(0, MAX_FILE_NAME - 4).trim() + ".mp4"
        return if (n == ".mp4") "VROQ.mp4" else n
    }

    private fun uniqueOutput(name: String): File {
        val base = name.removeSuffix(".mp4")
        var f = File(exportDir, name)
        var n = 2
        while (f.exists()) f = File(exportDir, "$base ($n).mp4").also { n++ }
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
