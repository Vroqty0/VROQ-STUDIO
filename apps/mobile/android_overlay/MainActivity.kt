package com.vroq.vroq_mobile

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Channels:
 * - "vroq/installer": in-app updates (below).
 * - "vroq/media": import, metadata and thumbnails (see MediaBridge).
 * - "vroq/player": timeline preview playback (see PlayerBridge).
 * - "vroq/export": timeline to MP4/M4A, save and share (see ExportBridge).
 * - "vroq/tools": Media Tools screen (see ToolsBridge).
 * - "vroq/youtube": YouTube / Instagram to MP4/M4A + save to gallery (see YoutubeBridge).
 *
 * Hands a downloaded, already SHA-256-verified update APK to the Android
 * package installer. Android itself then checks that the APK is signed with
 * the same key as the installed app and asks the user to confirm.
 */
class MainActivity : FlutterActivity() {
    private var media: MediaBridge? = null
    private var player: PlayerBridge? = null
    private var export: ExportBridge? = null
    private var tools: ToolsBridge? = null
    private var youtube: YoutubeBridge? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val mediaChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vroq/media")
        val bridge = MediaBridge(this, mediaChannel)
        media?.dispose()
        media = bridge
        mediaChannel.setMethodCallHandler { call, result -> bridge.handle(call, result) }

        val playerChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vroq/player")
        val preview = PlayerBridge(this, flutterEngine.renderer, playerChannel)
        player?.dispose()
        player = preview
        playerChannel.setMethodCallHandler { call, result -> preview.handle(call, result) }

        val exportChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vroq/export")
        val exporter = ExportBridge(this, exportChannel)
        export?.dispose()
        export = exporter
        exportChannel.setMethodCallHandler { call, result -> exporter.handle(call, result) }

        val toolsChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vroq/tools")
        val toolBridge = ToolsBridge(this, toolsChannel)
        tools?.dispose()
        tools = toolBridge
        toolsChannel.setMethodCallHandler { call, result -> toolBridge.handle(call, result) }

        val youtubeChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vroq/youtube")
        val yt = YoutubeBridge(this, youtubeChannel)
        youtube?.dispose()
        youtube = yt
        youtubeChannel.setMethodCallHandler { call, result -> yt.handle(call, result) }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vroq/installer")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "canInstall" -> result.success(canInstall())
                    "openInstallSettings" -> {
                        openInstallSettings()
                        result.success(null)
                    }
                    "installApk" -> {
                        val path = call.argument<String>("path")
                        if (path == null) {
                            result.error("ARG", "path missing", null)
                        } else {
                            try {
                                installApk(path)
                                result.success(null)
                            } catch (e: Exception) {
                                result.error("INSTALL", e.message, null)
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (media?.onActivityResult(requestCode, resultCode, data) == true) return
        if (export?.onActivityResult(requestCode, resultCode, data) == true) return
        if (tools?.onActivityResult(requestCode, resultCode, data) == true) return
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        if (youtube?.onRequestPermissionsResult(requestCode, grantResults) == true) return
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    override fun onDestroy() {
        media?.dispose()
        media = null
        player?.dispose()
        player = null
        export?.dispose()
        export = null
        tools?.dispose()
        tools = null
        youtube?.dispose()
        youtube = null
        super.onDestroy()
    }

    private fun canInstall(): Boolean =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            packageManager.canRequestPackageInstalls()
        } else {
            true
        }

    private fun openInstallSettings() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            startActivity(
                Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:$packageName"),
                ),
            )
        }
    }

    private fun installApk(path: String) {
        val updatesDir = File(cacheDir, "updates").canonicalFile
        val apk = File(path).canonicalFile
        require(apk.path.startsWith(updatesDir.path + File.separator)) {
            "APK must be inside the updates cache"
        }
        require(apk.isFile) { "APK not found" }
        val uri = FileProvider.getUriForFile(this, "$packageName.updates", apk)
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        startActivity(intent)
    }
}
