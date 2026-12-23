package com.kazu.music.kazu_music

import android.graphics.Color
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.DocumentsContract
import android.provider.MediaStore
import androidx.core.view.WindowCompat
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : AudioServiceActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        WindowCompat.setDecorFitsSystemWindows(window, false)
        @Suppress("DEPRECATION")
        window.statusBarColor = Color.TRANSPARENT
        @Suppress("DEPRECATION")
        window.navigationBarColor = Color.TRANSPARENT
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            window.isNavigationBarContrastEnforced = false
            window.isStatusBarContrastEnforced = false
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.kazu.music/media_scanner"
        ).setMethodCallHandler { call, result ->
            if (call.method == "scanFile") {
                val path = call.argument<String>("path")
                if (path != null && path.isNotEmpty()) {
                    MediaScannerConnection.scanFile(
                        applicationContext,
                        arrayOf(path),
                        null,
                        null
                    )
                }
                result.success(null)
            } else if (call.method == "resolveAudioPath") {
                val uri = call.argument<String>("uri")
                result.success(uri?.let { resolveAudioPath(Uri.parse(it)) })
            } else {
                result.notImplemented()
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun resolveAudioPath(uri: Uri): String? = runCatching {
        if (uri.scheme != "content") return null
        val documentId = if (DocumentsContract.isDocumentUri(this, uri)) {
            DocumentsContract.getDocumentId(uri)
        } else {
            null
        }
        val path = when (uri.authority) {
            "com.android.externalstorage.documents" -> {
                val parts = documentId?.split(':', limit = 2) ?: return null
                if (parts.size != 2) return null
                val volume = parts[0]
                val root = when {
                    volume.equals("primary", ignoreCase = true) ->
                        Environment.getExternalStorageDirectory()
                    volume.matches(Regex("[A-Fa-f0-9]+-[A-Fa-f0-9]+")) ->
                        File("/storage", volume)
                    else -> return null
                }.canonicalFile
                val file = File(root, parts[1]).canonicalFile
                if (!file.path.startsWith(root.path + File.separator)) return null
                file.path
            }
            "com.android.providers.downloads.documents" -> {
                if (documentId?.startsWith("raw:") == true) {
                    documentId.removePrefix("raw:")
                } else {
                    queryMediaPath(uri)
                }
            }
            "com.android.providers.media.documents" -> {
                val mediaUri = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    MediaStore.getMediaUri(this, uri)
                } else {
                    null
                }
                mediaUri?.let { queryMediaPath(it) } ?: queryMediaPath(uri)
            }
            "media" -> queryMediaPath(uri)
            else -> null
        } ?: return null
        val file = File(path).canonicalFile
        file.path.takeIf { it.startsWith("/storage/") && file.isFile }
    }.getOrNull()

    @Suppress("DEPRECATION")
    private fun queryMediaPath(uri: Uri): String? {
        return contentResolver.query(uri, arrayOf(MediaStore.MediaColumns.DATA), null, null, null)
            ?.use { cursor -> if (cursor.moveToFirst()) cursor.getString(0) else null }
    }
}
