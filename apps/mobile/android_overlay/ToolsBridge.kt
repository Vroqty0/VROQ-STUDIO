package com.vroq.vroq_mobile

import android.app.Activity
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.ExifInterface
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.StatFs
import android.os.SystemClock
import android.provider.OpenableColumns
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
import java.io.BufferedOutputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.util.concurrent.Executors
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Channel "vroq/tools": the Media Tools screen. Works on files the user
 * picks with the system document picker (content:// URIs, no storage
 * permission), without copying them into a project.
 *
 * - info: container, streams and tags (MediaMetadataRetriever,
 *   MediaExtractor, EXIF for photos).
 * - run: one job at a time, with "progress" calls and cancel:
 *   compress / trim / merge / audio (Media3 Transformer, H.264 + AAC),
 *   gif (frames from MediaMetadataRetriever + GifEncoder), frame (JPEG).
 * - Results go to cache/tools/ and leave the app only through "Save as" or
 *   the share sheet, like exports. ExportService keeps the app in the
 *   foreground while a job runs.
 */
@OptIn(markerClass = [UnstableApi::class])
class ToolsBridge(
    private val activity: Activity,
    private val channel: MethodChannel,
) {
    companion object {
        const val PICK_REQUEST = 0x7626
        const val SAVE_REQUEST = 0x7627
        private const val POLL_MS = 250L
        private const val SPACE_MARGIN = 100L * 1024 * 1024
        private const val MAX_FILE_NAME = 80
        private const val SAMPLE_RATE = 44_100
        private const val MAX_GIF_US = 15_000_000L
        private const val MAX_SIDE = 3840
    }

    private class BridgeError(val code: String, message: String) : Exception(message)

    private val main = Handler(Looper.getMainLooper())
    private val io = Executors.newSingleThreadExecutor()
    private val gifWorker = Executors.newSingleThreadExecutor()
    private var pendingPick: MethodChannel.Result? = null
    private var pendingSave: Pair<File, MethodChannel.Result>? = null
    private var job: Job? = null

    private val toolsDir: File get() = File(activity.cacheDir, "tools")

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "pick" -> pick(
                    call.argument<List<String>>("mimes") ?: listOf("video/*", "audio/*", "image/*"),
                    call.argument<Boolean>("multiple") ?: false,
                    result,
                )
                "info" -> {
                    val uri = Uri.parse(call.argument<String>("uri") ?: throw IllegalArgumentException("uri"))
                    async(result) { info(uri) }
                }
                "run" -> run(call, result)
                "cancel" -> {
                    cancel()
                    result.success(null)
                }
                "saveAs" -> {
                    val f = produced(call.argument<String>("path"))
                    saveAs(f, call.argument<String>("fileName") ?: f.name, result)
                }
                "share" -> {
                    share(produced(call.argument<String>("path")))
                    result.success(null)
                }
                "clearCache" -> {
                    if (job == null) toolsDir.listFiles()?.forEach { it.deleteRecursively() }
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
        gifWorker.shutdown()
    }

    // ------------------------------------------------------------ picker

    private fun pick(mimes: List<String>, multiple: Boolean, result: MethodChannel.Result) {
        if (pendingPick != null) throw BridgeError("busy", "A picker is already open")
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = if (mimes.size == 1) mimes[0] else "*/*"
            putExtra(Intent.EXTRA_MIME_TYPES, mimes.toTypedArray())
            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, multiple)
        }
        pendingPick = result
        try {
            activity.startActivityForResult(intent, PICK_REQUEST)
        } catch (e: Exception) {
            pendingPick = null
            throw BridgeError("no_picker", e.message ?: "No file picker")
        }
    }

    /** Returns true when the result belonged to this bridge. */
    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        when (requestCode) {
            PICK_REQUEST -> {
                val result = pendingPick ?: return true
                pendingPick = null
                if (resultCode != Activity.RESULT_OK || data == null) {
                    result.success(emptyList<Map<String, Any?>>())
                    return true
                }
                val uris = ArrayList<Uri>()
                val clip = data.clipData
                if (clip != null) {
                    for (i in 0 until clip.itemCount) uris.add(clip.getItemAt(i).uri)
                } else {
                    data.data?.let { uris.add(it) }
                }
                result.success(uris.map { describe(it) })
                return true
            }
            SAVE_REQUEST -> {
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
                        main.post { report(result, e) }
                    }
                }
                return true
            }
            else -> return false
        }
    }

    private fun describe(uri: Uri): Map<String, Any?> {
        var name: String? = null
        var size = -1L
        try {
            activity.contentResolver.query(
                uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null,
            )?.use { c ->
                if (c.moveToFirst()) {
                    val ni = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    val si = c.getColumnIndex(OpenableColumns.SIZE)
                    if (ni >= 0 && !c.isNull(ni)) name = c.getString(ni)
                    if (si >= 0 && !c.isNull(si)) size = c.getLong(si)
                }
            }
        } catch (ignored: Exception) {
        }
        return mapOf(
            "uri" to uri.toString(),
            "name" to (name ?: uri.lastPathSegment ?: "media"),
            "size" to size,
            "mime" to activity.contentResolver.getType(uri),
        )
    }

    // ------------------------------------------------------------ info

    private fun info(uri: Uri): Map<String, Any?> {
        val base = describe(uri)
        val mime = base["mime"] as String?
        return base + if (mime != null && mime.startsWith("image/")) imageInfo(uri) else avInfo(uri)
    }

    private fun imageInfo(uri: Uri): Map<String, Any?> {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        activity.contentResolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, bounds) }
        if (bounds.outWidth <= 0) throw BridgeError("unsupported", "Image could not be decoded")
        val out = mutableMapOf<String, Any?>(
            "kind" to "image",
            "width" to bounds.outWidth,
            "height" to bounds.outHeight,
            "format" to bounds.outMimeType,
        )
        // ExifInterface(InputStream) needs Android 7.
        if (Build.VERSION.SDK_INT >= 24) try {
            activity.contentResolver.openInputStream(uri)?.use { ins ->
                val exif = ExifInterface(ins)
                val tags = linkedMapOf<String, String>()
                fun tag(label: String, key: String) {
                    exif.getAttribute(key)?.takeIf { it.isNotBlank() }?.let { tags[label] = it.trim() }
                }
                tag("make", ExifInterface.TAG_MAKE)
                tag("model", ExifInterface.TAG_MODEL)
                tag("date", ExifInterface.TAG_DATETIME_ORIGINAL)
                tag("exposure", ExifInterface.TAG_EXPOSURE_TIME)
                tag("aperture", ExifInterface.TAG_F_NUMBER)
                tag("iso", ExifInterface.TAG_ISO_SPEED_RATINGS)
                tag("focalLength", ExifInterface.TAG_FOCAL_LENGTH)
                tag("software", ExifInterface.TAG_SOFTWARE)
                val ll = FloatArray(2)
                if (exif.getLatLong(ll)) tags["location"] = "%.5f, %.5f".format(ll[0], ll[1])
                out["rotation"] = when (
                    exif.getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)
                ) {
                    ExifInterface.ORIENTATION_ROTATE_90 -> 90
                    ExifInterface.ORIENTATION_ROTATE_180 -> 180
                    ExifInterface.ORIENTATION_ROTATE_270 -> 270
                    else -> 0
                }
                out["tags"] = tags
            }
        } catch (ignored: Exception) {
        }
        return out
    }

    private fun avInfo(uri: Uri): Map<String, Any?> {
        val r = MediaMetadataRetriever()
        try {
            try {
                r.setDataSource(activity, uri)
            } catch (e: Exception) {
                throw BridgeError("unsupported", "Unsupported or damaged media")
            }
            fun key(k: Int): String? = try { r.extractMetadata(k) } catch (ignored: Exception) { null }
            val hasVideo = key(MediaMetadataRetriever.METADATA_KEY_HAS_VIDEO) == "yes"
            val hasAudio = key(MediaMetadataRetriever.METADATA_KEY_HAS_AUDIO) == "yes"
            if (!hasVideo && !hasAudio) throw BridgeError("unsupported", "No audio or video stream found")
            val out = mutableMapOf<String, Any?>(
                "kind" to if (hasVideo) "video" else "audio",
                "durationUs" to key(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull()?.times(1000),
                "bitrate" to key(MediaMetadataRetriever.METADATA_KEY_BITRATE)?.toLongOrNull(),
                "container" to key(MediaMetadataRetriever.METADATA_KEY_MIMETYPE),
            )
            if (hasVideo) {
                out["width"] = key(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull()
                out["height"] = key(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull()
                out["rotation"] = key(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)
                    ?.toIntOrNull()?.let { ((it % 360) + 360) % 360 } ?: 0
            }
            val tags = linkedMapOf<String, String>()
            fun tag(label: String, k: Int) {
                key(k)?.takeIf { it.isNotBlank() }?.let { tags[label] = it.trim() }
            }
            tag("title", MediaMetadataRetriever.METADATA_KEY_TITLE)
            tag("artist", MediaMetadataRetriever.METADATA_KEY_ARTIST)
            tag("album", MediaMetadataRetriever.METADATA_KEY_ALBUM)
            tag("genre", MediaMetadataRetriever.METADATA_KEY_GENRE)
            tag("date", MediaMetadataRetriever.METADATA_KEY_DATE)
            tag("year", MediaMetadataRetriever.METADATA_KEY_YEAR)
            tag("location", MediaMetadataRetriever.METADATA_KEY_LOCATION)
            tag("writer", MediaMetadataRetriever.METADATA_KEY_WRITER)
            out["tags"] = tags

            val streams = ArrayList<Map<String, Any?>>()
            val ex = MediaExtractor()
            try {
                ex.setDataSource(activity, uri, null)
                for (i in 0 until ex.trackCount) {
                    val f = ex.getTrackFormat(i)
                    val m = f.getString(MediaFormat.KEY_MIME) ?: continue
                    val s = mutableMapOf<String, Any?>("mime" to m)
                    s["type"] = when {
                        m.startsWith("video/") -> "video"
                        m.startsWith("audio/") -> "audio"
                        m.startsWith("text/") || m.contains("subrip") || m.contains("vtt") -> "text"
                        else -> "other"
                    }
                    if (f.containsKey(MediaFormat.KEY_DURATION)) s["durationUs"] = f.getLong(MediaFormat.KEY_DURATION)
                    if (f.containsKey(MediaFormat.KEY_WIDTH)) s["width"] = f.getInteger(MediaFormat.KEY_WIDTH)
                    if (f.containsKey(MediaFormat.KEY_HEIGHT)) s["height"] = f.getInteger(MediaFormat.KEY_HEIGHT)
                    frameRate(f)?.let { s["frameRate"] = it }
                    if (f.containsKey(MediaFormat.KEY_SAMPLE_RATE)) s["sampleRate"] = f.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                    if (f.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) s["channels"] = f.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                    if (f.containsKey(MediaFormat.KEY_BIT_RATE)) s["bitrate"] = f.getInteger(MediaFormat.KEY_BIT_RATE)
                    if (f.containsKey(MediaFormat.KEY_LANGUAGE)) {
                        f.getString(MediaFormat.KEY_LANGUAGE)?.takeIf { it != "und" }?.let { s["language"] = it }
                    }
                    streams.add(s)
                }
            } catch (ignored: Exception) {
            } finally {
                ex.release()
            }
            out["streams"] = streams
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

    /** Display size (rotation applied) and frame rate of a video. */
    private data class VideoShape(val width: Int, val height: Int, val fps: Int, val hasAudio: Boolean, val hasVideo: Boolean)

    private fun shapeOf(uri: Uri): VideoShape {
        val r = MediaMetadataRetriever()
        try {
            try {
                r.setDataSource(activity, uri)
            } catch (e: Exception) {
                throw BridgeError("unsupported", "Unsupported or damaged media")
            }
            fun key(k: Int): String? = try { r.extractMetadata(k) } catch (ignored: Exception) { null }
            val hasVideo = key(MediaMetadataRetriever.METADATA_KEY_HAS_VIDEO) == "yes"
            val hasAudio = key(MediaMetadataRetriever.METADATA_KEY_HAS_AUDIO) == "yes"
            var w = key(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull() ?: 0
            var h = key(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull() ?: 0
            val rot = key(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull() ?: 0
            if (rot % 180 != 0) { val t = w; w = h; h = t }
            var fps = 30
            try {
                val ex = MediaExtractor()
                try {
                    ex.setDataSource(activity, uri, null)
                    for (i in 0 until ex.trackCount) {
                        val f = ex.getTrackFormat(i)
                        if (f.getString(MediaFormat.KEY_MIME)?.startsWith("video/") == true) {
                            frameRate(f)?.let { fps = it.roundToInt().coerceIn(1, 120) }
                            break
                        }
                    }
                } finally {
                    ex.release()
                }
            } catch (ignored: Exception) {
            }
            return VideoShape(w, h, fps, hasAudio, hasVideo)
        } finally {
            try { r.release() } catch (ignored: Exception) {}
        }
    }

    // ------------------------------------------------------------ jobs

    private inner class Job(val result: MethodChannel.Result, val work: File, val title: String) {
        var transformer: Transformer? = null
        @Volatile var cancelled = false
        var finished = false
        val startedAt = SystemClock.elapsedRealtime()
        val holder = ProgressHolder()

        val poll = object : Runnable {
            override fun run() {
                val t = transformer ?: return
                if (finished) return
                if (t.getProgress(holder) == Transformer.PROGRESS_STATE_AVAILABLE) {
                    progress(holder.progress / 100.0)
                }
                main.postDelayed(this, POLL_MS)
            }
        }

        fun progress(p: Double) {
            channel.invokeMethod("progress", mapOf("progress" to p.coerceIn(0.0, 1.0)))
            ExportService.update(activity, title, (p * 100).roundToInt().coerceIn(0, 100))
        }

        /** Ends the job once: moves [temp] to [name] and reports it. */
        fun complete(temp: File, name: String) = finish {
            if (!temp.isFile || temp.length() == 0L) throw BridgeError("export", "Empty output")
            val output = uniqueOutput(name)
            if (!temp.renameTo(output)) temp.copyTo(output, overwrite = true)
            result.success(
                mapOf(
                    "path" to output.path,
                    "sizeBytes" to output.length(),
                    "elapsedMs" to (SystemClock.elapsedRealtime() - startedAt),
                ),
            )
        }

        fun fail(e: Exception) = finish { throw e }

        private fun finish(body: () -> Unit) {
            if (finished) return
            finished = true
            main.removeCallbacks(poll)
            if (job === this) job = null
            activity.window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            ExportService.stop(activity)
            try {
                body()
            } catch (e: Exception) {
                report(result, e)
            } finally {
                io.execute { work.deleteRecursively() }
            }
        }
    }

    private fun run(call: MethodCall, result: MethodChannel.Result) {
        if (job != null || ExportService.active) throw BridgeError("busy", "Another job is running")
        val op = call.argument<String>("op") ?: throw IllegalArgumentException("op")
        val inputs = (call.argument<List<String>>("inputs") ?: emptyList()).map { Uri.parse(it) }
        require(inputs.isNotEmpty()) { "No input" }
        require(op == "merge" || inputs.size == 1) { "$op takes one input" }
        require(op != "merge" || inputs.size in 2..50) { "Merge takes 2 to 50 files" }
        val baseName = safeBase(call.argument<String>("baseName") ?: "VROQ")

        toolsDir.mkdirs()
        if (StatFs(toolsDir.path).availableBytes < SPACE_MARGIN) throw BridgeError("no_space", "Not enough free space")
        val work = File(toolsDir, "work-${System.currentTimeMillis()}").apply { mkdirs() }
        val j = Job(result, work, baseName)
        job = j
        activity.window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        ExportService.onCancel = { if (job === j) cancel() }
        ExportService.start(activity, baseName)

        when (op) {
            "gif" -> gifWorker.execute { runGif(j, inputs[0], call, baseName) }
            "frame" -> gifWorker.execute { runFrame(j, inputs[0], call, baseName) }
            "compress", "trim", "merge", "audio" -> io.execute {
                try {
                    val plan = transformPlan(op, inputs, call, baseName)
                    main.post { startTransformer(j, plan) }
                } catch (e: Exception) {
                    main.post { j.fail(e) }
                }
            }
            else -> {
                j.fail(IllegalArgumentException("Unknown tool $op"))
            }
        }
    }

    private fun cancel() {
        val j = job ?: return
        j.cancelled = true
        j.transformer?.cancel()
        j.fail(BridgeError("cancelled", "Cancelled"))
    }

    // ------------------------------------------------------------ transformer tools

    private class TransformPlan(
        val composition: Composition,
        val outName: String,
        val audioOnly: Boolean,
        val videoBitrate: Int?,
    )

    private fun transformPlan(op: String, inputs: List<Uri>, call: MethodCall, baseName: String): TransformPlan {
        fun media(uri: Uri, startUs: Long? = null, endUs: Long? = null): MediaItem {
            val b = MediaItem.Builder().setUri(uri)
            if (startUs != null || endUs != null) {
                val c = MediaItem.ClippingConfiguration.Builder()
                if (startUs != null) c.setStartPositionMs(startUs / 1000L)
                if (endUs != null) c.setEndPositionMs(endUs / 1000L)
                b.setClippingConfiguration(c.build())
            }
            return b.build()
        }

        when (op) {
            "compress" -> {
                val shape = shapeOf(inputs[0])
                if (!shape.hasVideo) throw BridgeError("unsupported", "Not a video")
                val maxShort = call.argument<Number>("maxShortSide")?.toInt() ?: 0
                val (w, h) = fitShortSide(shape.width, shape.height, maxShort)
                val bpp = (call.argument<Number>("bitsPerPixel")?.toDouble() ?: 0.08).coerceIn(0.01, 0.5)
                val bitrate = (w.toDouble() * h * shape.fps * bpp).toLong().coerceIn(300_000L, 50_000_000L).toInt()
                val removeAudio = call.argument<Boolean>("removeAudio") ?: false
                val item = EditedMediaItem.Builder(media(inputs[0]))
                    .setRemoveAudio(removeAudio || !shape.hasAudio)
                    .setEffects(Effects(emptyList(), listOf<Effect>(presentation(w, h))))
                    .build()
                return TransformPlan(single(item), "${baseName}_${min(w, h)}p.mp4", false, bitrate)
            }
            "trim" -> {
                val start = (call.argument<Number>("startUs")?.toLong() ?: 0L).coerceAtLeast(0L)
                val end = call.argument<Number>("endUs")?.toLong()
                require(end == null || end > start + 1000) { "End must follow start" }
                val shape = shapeOf(inputs[0])
                val audioOnly = !shape.hasVideo
                val item = EditedMediaItem.Builder(media(inputs[0], start, end))
                    .setRemoveVideo(audioOnly)
                    .build()
                val ext = if (audioOnly) "m4a" else "mp4"
                return TransformPlan(single(item), "${baseName}_trim.$ext", audioOnly, null)
            }
            "audio" -> {
                val item = EditedMediaItem.Builder(media(inputs[0]))
                    .setRemoveVideo(true)
                    .build()
                return TransformPlan(single(item), "$baseName.m4a", true, null)
            }
            "merge" -> {
                val shapes = inputs.map { shapeOf(it) }
                val anyVideo = shapes.any { it.hasVideo }
                if (anyVideo && shapes.any { !it.hasVideo }) {
                    throw BridgeError("mixed", "Merge needs all videos or all audio files")
                }
                val first = shapes[0]
                val (w, h) = if (anyVideo) fitLongSide(first.width, first.height, MAX_SIDE) else 0 to 0
                val items = inputs.map { uri ->
                    EditedMediaItem.Builder(media(uri))
                        .setRemoveVideo(!anyVideo)
                        .setEffects(
                            Effects(
                                normalizeAudio(),
                                if (anyVideo) listOf<Effect>(presentation(w, h)) else emptyList(),
                            ),
                        )
                        .build()
                }
                val composition = Composition.Builder(listOf(EditedMediaItemSequence(items)))
                    // Silent clips get silence so the sound stays in step.
                    .experimentalSetForceAudioTrack(anyVideo && shapes.any { it.hasAudio })
                    .build()
                val ext = if (anyVideo) "mp4" else "m4a"
                return TransformPlan(composition, "${baseName}_merged.$ext", !anyVideo, null)
            }
            else -> throw IllegalArgumentException("Unknown tool $op")
        }
    }

    private fun single(item: EditedMediaItem): Composition =
        Composition.Builder(listOf(EditedMediaItemSequence(listOf(item)))).build()

    private fun presentation(w: Int, h: Int): Presentation =
        Presentation.createForWidthAndHeight(w, h, Presentation.LAYOUT_SCALE_TO_FIT)

    private fun normalizeAudio(): List<AudioProcessor> {
        val channels = ChannelMixingAudioProcessor().apply {
            putChannelMixingMatrix(ChannelMixingMatrix.create(1, 2))
            putChannelMixingMatrix(ChannelMixingMatrix.create(2, 2))
        }
        val rate = SonicAudioProcessor().apply { setOutputSampleRateHz(SAMPLE_RATE) }
        return listOf(channels, rate)
    }

    private fun even(v: Int) = max(2, v - v % 2)

    /** Scales so the short side is at most [maxShort] (0 = keep), even sizes. */
    private fun fitShortSide(w: Int, h: Int, maxShort: Int): Pair<Int, Int> {
        if (w <= 0 || h <= 0) throw BridgeError("unsupported", "Unknown video size")
        val short = min(w, h)
        val scale = if (maxShort in 2 until short) maxShort.toDouble() / short else 1.0
        val (sw, sh) = fitLongSide((w * scale).roundToInt(), (h * scale).roundToInt(), MAX_SIDE)
        return even(sw) to even(sh)
    }

    private fun fitLongSide(w: Int, h: Int, maxLong: Int): Pair<Int, Int> {
        if (w <= 0 || h <= 0) throw BridgeError("unsupported", "Unknown video size")
        val long = max(w, h)
        val scale = if (long > maxLong) maxLong.toDouble() / long else 1.0
        return even((w * scale).roundToInt()) to even((h * scale).roundToInt())
    }

    private fun startTransformer(j: Job, plan: TransformPlan) {
        if (j.finished) return
        val temp = File(j.work, if (plan.audioOnly) "out.m4a" else "out.mp4")
        val builder = Transformer.Builder(activity)
            .setAudioMimeType(MimeTypes.AUDIO_AAC)
        if (!plan.audioOnly) builder.setVideoMimeType(MimeTypes.VIDEO_H264)
        plan.videoBitrate?.let { bps ->
            builder.setEncoderFactory(
                DefaultEncoderFactory.Builder(activity)
                    .setRequestedVideoEncoderSettings(VideoEncoderSettings.Builder().setBitrate(bps).build())
                    .build(),
            )
        }
        val transformer = builder.addListener(object : Transformer.Listener {
            override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                j.complete(temp, plan.outName)
            }

            override fun onError(composition: Composition, exportResult: ExportResult, exportException: ExportException) {
                j.fail(BridgeError("export", exportException.errorCodeName))
            }
        }).build()
        j.transformer = transformer
        try {
            transformer.start(plan.composition, temp.path)
            main.postDelayed(j.poll, POLL_MS)
        } catch (e: Exception) {
            j.fail(e)
        }
    }

    // ------------------------------------------------------------ GIF and frame

    private fun runGif(j: Job, uri: Uri, call: MethodCall, baseName: String) {
        val r = MediaMetadataRetriever()
        try {
            try {
                r.setDataSource(activity, uri)
            } catch (e: Exception) {
                throw BridgeError("unsupported", "Unsupported or damaged media")
            }
            if (r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_HAS_VIDEO) != "yes") {
                throw BridgeError("unsupported", "Not a video")
            }
            val total = (r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L) * 1000L
            val start = (call.argument<Number>("startUs")?.toLong() ?: 0L).coerceIn(0L, max(0L, total - 1))
            var length = call.argument<Number>("durationUs")?.toLong() ?: 5_000_000L
            length = length.coerceIn(100_000L, MAX_GIF_US)
            if (total > 0) length = min(length, total - start)
            val fps = (call.argument<Number>("fps")?.toInt() ?: 10).coerceIn(2, 30)
            val longSide = (call.argument<Number>("size")?.toInt() ?: 480).coerceIn(64, 1080)
            val count = max(1, (length * fps / 1_000_000L).toInt())
            val delayMs = 1000 / fps

            val temp = File(j.work, "out.gif")
            var w = 0
            var h = 0
            var pixels = IntArray(0)
            BufferedOutputStream(FileOutputStream(temp), 1 shl 16).use { out ->
                var encoder: GifEncoder? = null
                for (i in 0 until count) {
                    if (j.cancelled) return
                    val t = start + i * 1_000_000L / fps
                    val frame = grab(r, t, longSide) ?: continue
                    if (encoder == null) {
                        val scale = longSide.toDouble() / max(frame.width, frame.height)
                        w = max(1, (frame.width * min(1.0, scale)).roundToInt())
                        h = max(1, (frame.height * min(1.0, scale)).roundToInt())
                        pixels = IntArray(w * h)
                        encoder = GifEncoder(out, w, h)
                    }
                    val sized = if (frame.width != w || frame.height != h) {
                        Bitmap.createScaledBitmap(frame, w, h, true).also { if (it !== frame) frame.recycle() }
                    } else {
                        frame
                    }
                    sized.getPixels(pixels, 0, w, 0, 0, w, h)
                    sized.recycle()
                    encoder.addFrame(pixels, delayMs)
                    val p = (i + 1).toDouble() / count
                    main.post { if (!j.finished) j.progress(p) }
                }
                if (encoder == null) throw BridgeError("unsupported", "No frames could be read")
                encoder.finish()
            }
            main.post { j.complete(temp, "$baseName.gif") }
        } catch (e: Exception) {
            main.post { j.fail(e) }
        } finally {
            try { r.release() } catch (ignored: Exception) {}
        }
    }

    private fun runFrame(j: Job, uri: Uri, call: MethodCall, baseName: String) {
        val r = MediaMetadataRetriever()
        try {
            try {
                r.setDataSource(activity, uri)
            } catch (e: Exception) {
                throw BridgeError("unsupported", "Unsupported or damaged media")
            }
            val at = (call.argument<Number>("atUs")?.toLong() ?: 0L).coerceAtLeast(0L)
            val bmp = r.getFrameAtTime(at, MediaMetadataRetriever.OPTION_CLOSEST)
                ?: throw BridgeError("unsupported", "No frame at this time")
            val temp = File(j.work, "frame.jpg")
            FileOutputStream(temp).use { bmp.compress(Bitmap.CompressFormat.JPEG, 95, it) }
            bmp.recycle()
            val sec = at / 1_000_000L
            main.post { j.complete(temp, "${baseName}_${sec / 60}m${sec % 60}s.jpg") }
        } catch (e: Exception) {
            main.post { j.fail(e) }
        } finally {
            try { r.release() } catch (ignored: Exception) {}
        }
    }

    /** Exact frame at [us], scaled to fit [longSide] where the API allows. */
    private fun grab(r: MediaMetadataRetriever, us: Long, longSide: Int): Bitmap? = try {
        if (Build.VERSION.SDK_INT >= 27) {
            r.getScaledFrameAtTime(us, MediaMetadataRetriever.OPTION_CLOSEST, longSide, longSide)
        } else {
            r.getFrameAtTime(us, MediaMetadataRetriever.OPTION_CLOSEST)
        }
    } catch (ignored: Exception) {
        null
    }

    // ------------------------------------------------------------ save / share

    private fun mimeFor(f: File): String = when (f.extension.lowercase()) {
        "m4a" -> "audio/mp4"
        "gif" -> "image/gif"
        "jpg", "jpeg" -> "image/jpeg"
        else -> "video/mp4"
    }

    private fun saveAs(file: File, fileName: String, result: MethodChannel.Result) {
        if (pendingSave != null) throw BridgeError("busy", "A save screen is already open")
        val ext = file.extension.lowercase()
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = mimeFor(file)
            putExtra(Intent.EXTRA_TITLE, "${safeBase(fileName.removeSuffix(".$ext"))}.$ext")
        }
        pendingSave = file to result
        try {
            activity.startActivityForResult(intent, SAVE_REQUEST)
        } catch (e: Exception) {
            pendingSave = null
            throw BridgeError("no_picker", e.message ?: "No app can save files")
        }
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

    // ------------------------------------------------------------ helpers

    private fun safeBase(raw: String): String {
        var n = raw.replace(Regex("[\\\\/:*?\"<>|\\x00-\\x1f]"), "_").trim().trimStart('.')
        n = n.substringBeforeLast('.', n).ifBlank { n }
        if (n.length > MAX_FILE_NAME - 20) n = n.substring(0, MAX_FILE_NAME - 20).trim()
        return n.ifBlank { "VROQ" }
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
        require(f.parentFile == dir && f.isFile) { "Not a tool result" }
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
                main.post { report(result, e) }
            }
        }
    }
}
