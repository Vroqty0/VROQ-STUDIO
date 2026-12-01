package com.vroq.vroq_mobile

import android.app.Activity
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.view.Surface
import androidx.annotation.OptIn
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.VideoSize
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.SeekParameters
import androidx.media3.exoplayer.source.ClippingMediaSource
import androidx.media3.exoplayer.source.MediaSource
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import androidx.media3.exoplayer.source.SilenceMediaSource
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
import java.io.File

/**
 * Channel "vroq/player": timeline preview with Media3 ExoPlayer, drawn into
 * a Flutter texture (SurfaceProducer, works with Impeller).
 *
 * Dart sends a playlist of segments. A segment with a path plays that file
 * clipped to [startUs, endUs); a segment without one (still image or gap)
 * plays silence for durationUs while Flutter draws the picture on top. So a
 * single player clock drives the whole timeline.
 *
 * State goes back as "state" calls: index + positionUs inside the segment,
 * playing/ended flags, video size and the rotation Flutter must still apply.
 */
@OptIn(markerClass = [UnstableApi::class])
class PlayerBridge(
    private val activity: Activity,
    private val textures: TextureRegistry,
    private val channel: MethodChannel,
) {
    private val main = Handler(Looper.getMainLooper())
    private val players = HashMap<Long, Preview>()

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        if (call.method == "create") {
            val p = Preview()
            players[p.id] = p
            result.success(mapOf("id" to p.id, "handlesRotation" to p.handlesRotation))
            return
        }
        val id = (call.argument<Number>("id"))?.toLong()
        val p = id?.let { players[it] }
        if (p == null) {
            result.error("NO_PLAYER", "Unknown player $id", null)
            return
        }
        try {
            when (call.method) {
                "setPlaylist" -> p.setPlaylist(
                    call.argument<List<Map<String, Any?>>>("items") ?: emptyList(),
                    call.argument<Number>("index")?.toInt() ?: 0,
                    call.argument<Number>("positionUs")?.toLong() ?: 0L,
                )
                "play" -> p.play()
                "pause" -> p.player.pause()
                "seek" -> p.seek(
                    call.argument<Number>("index")?.toInt() ?: 0,
                    call.argument<Number>("positionUs")?.toLong() ?: 0L,
                    call.argument<Boolean>("fast") ?: false,
                )
                "setVolume" -> p.player.volume =
                    (call.argument<Number>("volume")?.toFloat() ?: 1f).coerceIn(0f, 1f)
                "dispose" -> {
                    players.remove(p.id)
                    p.release()
                }
                else -> {
                    result.notImplemented()
                    return
                }
            }
            result.success(null)
        } catch (e: IllegalArgumentException) {
            result.error("ARG", e.message, null)
        } catch (e: Exception) {
            result.error("player", e.message ?: e.toString(), null)
        }
    }

    fun dispose() {
        players.values.forEach { it.release() }
        players.clear()
    }

    private inner class Preview : Player.Listener, TextureRegistry.SurfaceProducer.Callback {
        val producer: TextureRegistry.SurfaceProducer = textures.createSurfaceProducer()
        val id: Long = producer.id()
        val handlesRotation: Boolean = producer.handlesCropAndRotation()
        val player: ExoPlayer = ExoPlayer.Builder(activity).build()
        private var surface: Surface? = null
        private var released = false
        private var itemCount = 0

        private val ticker = object : Runnable {
            override fun run() {
                if (released) return
                emit()
                if (player.isPlaying) main.postDelayed(this, TICK_MS)
            }
        }

        init {
            producer.setSize(DEFAULT_W, DEFAULT_H)
            producer.setCallback(this)
            player.addListener(this)
            player.repeatMode = Player.REPEAT_MODE_OFF
            attachSurface()
        }

        private fun attachSurface() {
            val s = producer.surface
            if (s !== surface) {
                surface = s
                player.setVideoSurface(s)
            }
        }

        // ---------------------------------------------------- Flutter surface

        override fun onSurfaceAvailable() {
            if (released) return
            surface = null
            attachSurface()
        }

        override fun onSurfaceCleanup() {
            // App went to background: stop drawing into a surface that is
            // about to go away. Playback state is kept.
            surface = null
            player.clearVideoSurface()
        }

        // ---------------------------------------------------- commands

        fun setPlaylist(items: List<Map<String, Any?>>, index: Int, positionUs: Long) {
            val factory = ProgressiveMediaSource.Factory(DefaultDataSource.Factory(activity))
            val sources = items.map { buildSource(it, factory) }
            itemCount = sources.size
            player.pause()
            if (sources.isEmpty()) {
                player.clearMediaItems()
                emit()
                return
            }
            val i = index.coerceIn(0, sources.size - 1)
            player.setMediaSources(sources, i, usToMs(positionUs))
            player.prepare()
            emit()
        }

        private fun buildSource(
            item: Map<String, Any?>,
            factory: ProgressiveMediaSource.Factory,
        ): MediaSource {
            val duration = (item["durationUs"] as? Number)?.toLong() ?: 0L
            require(duration > 0) { "Segment duration must be positive" }
            val path = item["path"] as? String
                ?: return SilenceMediaSource(duration)
            val file = insideAppData(path)
            val start = ((item["startUs"] as? Number)?.toLong() ?: 0L).coerceAtLeast(0L)
            val end = (item["endUs"] as? Number)?.toLong() ?: (start + duration)
            require(end > start) { "Segment end must follow its start" }
            val media = factory.createMediaSource(MediaItem.fromUri(Uri.fromFile(file)))
            // Clipping clamps an end past the file's real duration.
            return ClippingMediaSource(media, start, end)
        }

        fun play() {
            if (itemCount == 0) return
            if (player.playbackState == Player.STATE_ENDED) player.seekTo(0, 0L)
            if (player.playbackState == Player.STATE_IDLE) player.prepare()
            player.play()
        }

        fun seek(index: Int, positionUs: Long, fast: Boolean) {
            if (itemCount == 0) return
            // Scrubbing uses the nearest key frame; the final seek is exact.
            player.setSeekParameters(
                if (fast) SeekParameters.CLOSEST_SYNC
                else SeekParameters.EXACT,
            )
            player.seekTo(index.coerceIn(0, itemCount - 1), usToMs(positionUs))
            emit()
        }

        fun release() {
            if (released) return
            released = true
            main.removeCallbacks(ticker)
            player.removeListener(this)
            player.release()
            producer.release()
        }

        // ---------------------------------------------------- events

        override fun onIsPlayingChanged(isPlaying: Boolean) {
            main.removeCallbacks(ticker)
            if (isPlaying) main.post(ticker) else emit()
        }

        override fun onPlaybackStateChanged(playbackState: Int) = emit()

        override fun onMediaItemTransition(mediaItem: MediaItem?, reason: Int) = emit()

        override fun onPositionDiscontinuity(
            oldPosition: Player.PositionInfo,
            newPosition: Player.PositionInfo,
            reason: Int,
        ) = emit()

        override fun onVideoSizeChanged(videoSize: VideoSize) {
            if (videoSize.width > 0 && videoSize.height > 0) {
                producer.setSize(videoSize.width, videoSize.height)
                attachSurface()
            }
            emit()
        }

        override fun onRenderedFirstFrame() = emit(firstFrame = true)

        override fun onPlayerError(error: PlaybackException) {
            emit(error = error.errorCodeName)
        }

        private fun emit(firstFrame: Boolean = false, error: String? = null) {
            if (released) return
            val size = player.videoSize
            val rotation = if (handlesRotation) 0 else (player.videoFormat?.rotationDegrees ?: 0)
            channel.invokeMethod(
                "state",
                mapOf(
                    "id" to id,
                    "index" to player.currentMediaItemIndex,
                    "positionUs" to player.currentPosition * 1000L,
                    "playing" to player.isPlaying,
                    "buffering" to (player.playbackState == Player.STATE_BUFFERING),
                    "ended" to (player.playbackState == Player.STATE_ENDED),
                    "width" to size.width,
                    "height" to size.height,
                    "rotation" to ((rotation % 360) + 360) % 360,
                    "firstFrame" to firstFrame,
                    "error" to error,
                ),
            )
        }
    }

    private fun usToMs(us: Long): Long = if (us <= 0) 0L else us / 1000L

    private fun insideAppData(path: String): File {
        val root = File(activity.applicationInfo.dataDir).canonicalFile
        val f = File(path).canonicalFile
        require(f.path.startsWith(root.path + File.separator)) {
            "Path must be inside the app's private folder"
        }
        require(f.isFile) { "Media file is missing" }
        return f
    }

    companion object {
        private const val TICK_MS = 100L
        private const val DEFAULT_W = 1280
        private const val DEFAULT_H = 720
    }
}
