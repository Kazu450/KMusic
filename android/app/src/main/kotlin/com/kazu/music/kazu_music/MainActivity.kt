package com.kazu.music.kazu_music

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Bitmap
import android.graphics.Color
import android.media.AudioManager
import android.media.MediaMetadataRetriever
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
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.File
import kotlin.math.roundToInt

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

    private val connectivity by lazy {
        getSystemService(Context.CONNECTIVITY_SERVICE) as android.net.ConnectivityManager
    }
    private var wifiChannel: MethodChannel? = null
    private var networkCallbackRegistered = false
    private fun wifiActive(): Boolean = runCatching {
        connectivity.getNetworkCapabilities(connectivity.activeNetwork)
            ?.hasTransport(android.net.NetworkCapabilities.TRANSPORT_WIFI) == true
    }.getOrDefault(false)

    private val networkListener = object : android.net.ConnectivityManager.NetworkCallback() {
        private fun changed() = runOnUiThread { wifiChannel?.invokeMethod("wifi", wifiActive()) }
        override fun onLost(network: android.net.Network) = changed()
        override fun onAvailable(network: android.net.Network) = changed()
        override fun onCapabilitiesChanged(network: android.net.Network, caps: android.net.NetworkCapabilities) = changed()
    }

    override fun onDestroy() {
        if (networkCallbackRegistered) {
            runCatching { connectivity.unregisterNetworkCallback(networkListener) }
            networkCallbackRegistered = false
        }
        wifiChannel?.setMethodCallHandler(null)
        wifiChannel = null
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        wifiChannel = MethodChannel(messenger, "kmusic/wifi").apply {
            setMethodCallHandler { _, result -> result.success(wifiActive()) }
        }
        if (Build.VERSION.SDK_INT >= 24 && !networkCallbackRegistered) {
            networkCallbackRegistered = runCatching {
                connectivity.registerDefaultNetworkCallback(networkListener)
                true
            }.getOrDefault(false)
        }
        // A slow remote seek must not block local frame reads or media scans.
        MethodChannel(
            messenger,
            "com.kazu.music/motion_frame",
            StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue()
        ).setMethodCallHandler { call, result ->
            val url = call.argument<String>("path")
            if (call.method != "extractVideoFrameRgba" || url == null || !url.startsWith("https://")) {
                result.notImplemented()
            } else {
                result.success(extractVideoFrameRgba(url, streaming = true))
            }
        }

        MethodChannel(
            messenger,
            "com.kazu.music/media_scanner",
            StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue()
        ).setMethodCallHandler { call, result ->
            if (call.method == "scanFiles") {
                val paths = call.argument<List<String>>("paths").orEmpty()
                if (paths.isNotEmpty()) {
                    MediaScannerConnection.scanFile(
                        applicationContext,
                        paths.toTypedArray(),
                        null,
                        null
                    )
                }
                result.success(null)
            } else if (call.method == "resolveAudioPath") {
                val uri = call.argument<String>("uri")
                result.success(uri?.let { resolveAudioPath(Uri.parse(it)) })
            } else if (call.method == "extractVideoFrameRgba") {
                val path = call.argument<String>("path")
                result.success(path?.let { extractVideoFrameRgba(it) })
            } else {
                result.notImplemented()
            }
        }

        MethodChannel(
            messenger,
            "com.kazu.music/system_volume"
        ).setMethodCallHandler { call, result ->
            val audioManager = getSystemService(Context.AUDIO_SERVICE) as? AudioManager
            if (audioManager == null) {
                result.success(0.5)
                return@setMethodCallHandler
            }
            when (call.method) {
                "getVolume" -> result.success(readMediaVolume(audioManager))
                "setVolume" -> {
                    val value = (call.argument<Number>("volume")?.toDouble() ?: 0.5)
                        .coerceIn(0.0, 1.0)
                    val max = audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1)
                    val target = (value * max).roundToInt().coerceIn(0, max)
                    audioManager.setStreamVolume(AudioManager.STREAM_MUSIC, target, 0)
                    result.success(target.toDouble() / max.toDouble())
                }
                else -> result.notImplemented()
            }
        }

        EventChannel(
            messenger,
            "com.kazu.music/system_volume_events"
        ).setStreamHandler(object : EventChannel.StreamHandler {
            private var receiver: BroadcastReceiver? = null

            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                val audioManager = getSystemService(Context.AUDIO_SERVICE) as? AudioManager
                if (audioManager != null) {
                    events?.success(readMediaVolume(audioManager))
                }
                val r = object : BroadcastReceiver() {
                    override fun onReceive(ctx: Context?, intent: Intent?) {
                        val am = getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return
                        events?.success(readMediaVolume(am))
                    }
                }
                receiver = r
                val filter = IntentFilter("android.media.VOLUME_CHANGED_ACTION")
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    registerReceiver(r, filter, Context.RECEIVER_NOT_EXPORTED)
                } else {
                    @Suppress("DEPRECATION")
                    registerReceiver(r, filter)
                }
            }

            override fun onCancel(arguments: Any?) {
                receiver?.let {
                    runCatching { unregisterReceiver(it) }
                }
                receiver = null
            }
        })
    }

    private fun extractVideoFrameRgba(path: String, streaming: Boolean = false): Map<String, Any>? = runCatching {
        var file = File(path)
        if (!streaming && file.extension.equals("m3u8", ignoreCase = true)) {
            val siblingMp4 = File(path.substringBeforeLast('.') + ".mp4")
            if (siblingMp4.isFile) {
                file = siblingMp4
            }
        }
        if (!streaming && !file.isFile) return null
        val retriever = MediaMetadataRetriever()
        try {
            if (streaming) {
                retriever.setDataSource(path, mapOf("User-Agent" to "Mozilla/5.0"))
            } else {
                retriever.setDataSource(file.absolutePath)
            }
            val bitmap = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
                retriever.getScaledFrameAtTime(
                    500_000L,
                    MediaMetadataRetriever.OPTION_CLOSEST_SYNC,
                    48,
                    64
                ) ?: retriever.getScaledFrameAtTime(
                    0L,
                    MediaMetadataRetriever.OPTION_CLOSEST_SYNC,
                    48,
                    64
                )
            } else {
                val raw = retriever.getFrameAtTime(
                    500_000L,
                    MediaMetadataRetriever.OPTION_CLOSEST_SYNC
                ) ?: retriever.getFrameAtTime(0L)
                raw?.let {
                    val scaled = Bitmap.createScaledBitmap(it, 48, 64, true)
                    if (scaled !== it) it.recycle()
                    scaled
                }
            } ?: return null
            try {
                val w = bitmap.width
                val h = bitmap.height
                if (w <= 0 || h <= 0) return null
                val argb = IntArray(w * h)
                bitmap.getPixels(argb, 0, w, 0, 0, w, h)
                val rgba = ByteArray(w * h * 4)
                var o = 0
                for (px in argb) {
                    rgba[o++] = ((px shr 16) and 0xFF).toByte()
                    rgba[o++] = ((px shr 8) and 0xFF).toByte()
                    rgba[o++] = (px and 0xFF).toByte()
                    rgba[o++] = ((px ushr 24) and 0xFF).toByte()
                }
                mapOf("width" to w, "height" to h, "rgba" to rgba)
            } finally {
                bitmap.recycle()
            }
        } finally {
            runCatching { retriever.release() }
        }
    }.getOrNull()

    private fun readMediaVolume(audioManager: AudioManager): Double {
        val max = audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1)
        val cur = audioManager.getStreamVolume(AudioManager.STREAM_MUSIC).coerceIn(0, max)
        return cur.toDouble() / max.toDouble()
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
