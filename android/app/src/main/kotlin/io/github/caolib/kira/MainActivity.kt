package io.github.caolib.kira

import android.app.Activity
import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Color
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.SystemClock
import android.provider.Settings
import android.util.Log
import android.view.Display
import android.view.KeyEvent
import android.view.WindowManager
import androidx.annotation.RequiresApi
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.util.zip.GZIPInputStream

class MainActivity : FlutterActivity() {
    private var volumeChannel: MethodChannel? = null
    private var hlsChannel: MethodChannel? = null
    private var displayModeChannel: MethodChannel? = null
    private var iconChannel: MethodChannel? = null
    private var installChannel: MethodChannel? = null
    private var safExportChannel: MethodChannel? = null
    private var pendingSafSourcePath: String? = null
    private var pendingSafResult: MethodChannel.Result? = null
    private var interceptVolume = false
    private var activeVolumeKeyCode: Int? = null
    private var lastVolumeRepeatAtMs = 0L
    private var volumeRepeatInFlight = false
    private var volumeRepeatInFlightSinceMs = 0L

    companion object {
        private const val TAG = "KiraMainActivity"
        private const val REQUEST_CODE_SAF_EXPORT = 9042
        // 长按音量键连发节流间隔（约 10 页/秒）：跳过 Android 原生 ~50ms（20Hz）的高频重复，
        // 配合单在途背压门控，防止 MethodChannel 积压造成单帧连翻卡顿与松手后冲页。
        private const val VOLUME_REPEAT_INTERVAL_MS = 90L
        private const val VOLUME_IN_FLIGHT_TIMEOUT_MS = 400L
        private val LAUNCHER_ALIASES = listOf(
            ".LauncherDefault",
            ".LauncherAlt1",
        )
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.statusBarColor = Color.TRANSPARENT
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            window.isStatusBarContrastEnforced = false
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            window.attributes = window.attributes.apply {
                layoutInDisplayCutoutMode =
                    WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_DEFAULT
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        BackupCryptoChannel.configure(flutterEngine)
        SrImageCodecChannel.configure(flutterEngine)
        volumeChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "io.github.caolib.kira/volume"
        )
        volumeChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "enable" -> {
                    interceptVolume = true
                    result.success(null)
                }
                "disable" -> {
                    interceptVolume = false
                    releaseActiveVolumeKey(notifyDart = false)
                    result.success(null)
                }
                "enableImmersive" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                        window.attributes = window.attributes.apply {
                            layoutInDisplayCutoutMode =
                                WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
                        }
                    }
                    result.success(null)
                }
                "disableImmersive" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                        window.attributes = window.attributes.apply {
                            layoutInDisplayCutoutMode =
                                WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_DEFAULT
                        }
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        hlsChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "io.github.caolib.kira/hls"
        )
        hlsChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "fetch" -> {
                    val url = call.argument<String>("url")
                    val headers = call.argument<Map<String, String>>("headers") ?: emptyMap()
                    val range = call.argument<String>("range")
                    if (url.isNullOrEmpty()) {
                        result.error("bad_request", "Missing url", null)
                        return@setMethodCallHandler
                    }
                    Thread {
                        try {
                            val response = fetchHlsWithRetry(url, headers, range)
                            runOnUiThread { result.success(response) }
                        } catch (e: Exception) {
                            runOnUiThread {
                                result.error(
                                    "fetch_failed",
                                    "${e.javaClass.simpleName}: ${e.message}",
                                    null
                                )
                            }
                        }
                    }.start()
                }
                else -> result.notImplemented()
            }
        }

        displayModeChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "io.github.caolib.kira/display_mode"
        )
        displayModeChannel?.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "setPreferredRefreshRate" -> {
                        val refreshRate = call.argument<Number>("refreshRate")?.toFloat() ?: 0f
                        setWindowPreferredRefreshRate(refreshRate)
                        result.success(null)
                    }
                    "getSupportedRefreshRates" -> result.success(getSupportedRefreshRates())
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                Log.w(TAG, "Display mode request failed: ${call.method}", e)
                result.error("display_mode_unavailable", "${e.javaClass.simpleName}: ${e.message}", null)
            } catch (e: LinkageError) {
                // Missing framework APIs are Errors, not Exceptions; return to Dart's fallback.
                Log.w(TAG, "Display mode API unavailable: ${call.method}", e)
                result.error("display_mode_unavailable", "${e.javaClass.simpleName}: ${e.message}", null)
            }
        }

        iconChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "io.github.caolib.kira/app_icon"
        )
        iconChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "setAppIcon" -> {
                    val index = call.argument<Int>("index") ?: 0
                    setAppIcon(index)
                    result.success(null)
                }
                "getAppIconIndex" -> {
                    val index = getCurrentIconIndex()
                    result.success(index)
                }
                else -> result.notImplemented()
            }
        }

        installChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "io.github.caolib.kira/install_apk"
        )
        installChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "installApk" -> {
                    val path = call.argument<String>("path")
                    if (path.isNullOrEmpty()) {
                        result.error("bad_request", "Missing path", null)
                        return@setMethodCallHandler
                    }
                    try {
                        installApk(path)
                        result.success(null)
                    } catch (e: Exception) {
                        Log.e(TAG, "installApk failed", e)
                        result.error(
                            "install_failed",
                            "${e.javaClass.simpleName}: ${e.message}",
                            null
                        )
                    }
                }
                "canRequestInstallPackages" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        result.success(packageManager.canRequestPackageInstalls())
                    } else {
                        result.success(true)
                    }
                }
                "openInstallPermissionSettings" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        val intent = Intent(
                            Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                            Uri.parse("package:$packageName")
                        ).apply {
                            flags = Intent.FLAG_ACTIVITY_NEW_TASK
                        }
                        startActivity(intent)
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        safExportChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "io.github.caolib.kira/saf_export"
        )
        safExportChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "saveFileToSaf" -> {
                    val sourcePath = call.argument<String>("sourcePath")
                    val suggestedName = call.argument<String>("suggestedName") ?: "export.kirapack"
                    val mimeType = call.argument<String>("mimeType") ?: "application/octet-stream"
                    if (sourcePath.isNullOrEmpty()) {
                        result.error("bad_request", "Missing sourcePath", null)
                        return@setMethodCallHandler
                    }
                    val srcFile = File(sourcePath)
                    if (!srcFile.exists() || !srcFile.isFile) {
                        result.error("not_found", "Source file not found: $sourcePath", null)
                        return@setMethodCallHandler
                    }
                    if (pendingSafResult != null) {
                        result.error("busy", "Another SAF export is already in progress", null)
                        return@setMethodCallHandler
                    }
                    val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = mimeType
                        putExtra(Intent.EXTRA_TITLE, suggestedName)
                    }
                    try {
                        pendingSafSourcePath = sourcePath
                        pendingSafResult = result
                        @Suppress("DEPRECATION")
                        startActivityForResult(intent, REQUEST_CODE_SAF_EXPORT)
                    } catch (e: Exception) {
                        pendingSafSourcePath = null
                        pendingSafResult = null
                        result.error(
                            "saf_unavailable",
                            "${e.javaClass.simpleName}: ${e.message}",
                            null
                        )
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == REQUEST_CODE_SAF_EXPORT) {
            val pendingResult = pendingSafResult
            val sourcePath = pendingSafSourcePath
            pendingSafResult = null
            pendingSafSourcePath = null
            if (pendingResult == null) return
            val targetUri = if (resultCode == Activity.RESULT_OK) data?.data else null
            if (targetUri == null || sourcePath.isNullOrEmpty()) {
                pendingResult.success(null)
                return
            }
            Thread {
                try {
                    val srcFile = File(sourcePath)
                    val outStream = contentResolver.openOutputStream(targetUri, "w")
                        ?: throw IllegalStateException("Cannot open output stream for $targetUri")
                    outStream.use { output ->
                        srcFile.inputStream().use { input ->
                            input.copyTo(output, bufferSize = 256 * 1024)
                        }
                        output.flush()
                    }
                    runOnUiThread { pendingResult.success(targetUri.toString()) }
                } catch (e: Exception) {
                    Log.e(TAG, "saveFileToSaf stream copy failed", e)
                    runOnUiThread {
                        pendingResult.error(
                            "saf_write_failed",
                            "${e.javaClass.simpleName}: ${e.message}",
                            null
                        )
                    }
                }
            }.start()
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    private fun installApk(path: String) {
        val file = File(path)
        if (!file.exists()) {
            throw IllegalArgumentException("APK file not found: $path")
        }
        val authority = "$packageName.fileprovider"
        val uri = FileProvider.getUriForFile(this, authority, file)
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        startActivity(intent)
    }

    private fun setWindowPreferredRefreshRate(refreshRate: Float) {
        val nextRefreshRate = if (refreshRate > 0f) refreshRate else 0f
        window.attributes = window.attributes.apply {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                preferredDisplayModeId = 0
            }
            preferredRefreshRate = nextRefreshRate
        }
    }

    /**
     * Every refresh rate the display can be driven at: all supported modes,
     * the active mode, and each mode's alternative refresh rates. The
     * alternatives matter on VRR panels whose getSupportedModes() comes back
     * empty or incomplete when seamless refresh rate switching is in effect.
     */
    private fun getSupportedRefreshRates(): List<Double> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return emptyList()
        return collectSupportedRefreshRates()
    }

    @RequiresApi(api = Build.VERSION_CODES.M)
    private fun collectSupportedRefreshRates(): List<Double> {
        val display = currentDisplay()
        val rates = sortedSetOf<Double>()
        for (mode in display.supportedModes) {
            rates.add(mode.refreshRate.toDouble())
            // Alternative rates were added in Android 12; ordinary modes work on older devices.
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                mode.alternativeRefreshRates?.forEach { rates.add(it.toDouble()) }
            }
        }
        val active = display.mode
        rates.add(active.refreshRate.toDouble())
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            active.alternativeRefreshRates?.forEach { rates.add(it.toDouble()) }
        }
        return rates.toList()
    }

    @Suppress("DEPRECATION")
    private fun currentDisplay(): Display =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            display
        } else {
            windowManager.defaultDisplay
        }

    private fun setAppIcon(index: Int) {
        val pm = packageManager
        val packageName = packageName
        val clamped = index.coerceIn(0, LAUNCHER_ALIASES.size - 1)
        for ((i, alias) in LAUNCHER_ALIASES.withIndex()) {
            val fullName = "$packageName$alias"
            val newState = if (i == clamped)
                PackageManager.COMPONENT_ENABLED_STATE_ENABLED
            else
                PackageManager.COMPONENT_ENABLED_STATE_DISABLED
            pm.setComponentEnabledSetting(
                ComponentName(packageName, fullName),
                newState,
                PackageManager.DONT_KILL_APP,
            )
        }
    }

    private fun getCurrentIconIndex(): Int {
        val pm = packageManager
        val packageName = packageName
        for ((i, alias) in LAUNCHER_ALIASES.withIndex()) {
            val fullName = "$packageName$alias"
            val state = pm.getComponentEnabledSetting(
                ComponentName(packageName, fullName)
            )
            if (state == PackageManager.COMPONENT_ENABLED_STATE_ENABLED
                || state == PackageManager.COMPONENT_ENABLED_STATE_DEFAULT
            ) {
                return i
            }
        }
        return 0
    }

    private fun fetchHlsWithRetry(
        url: String,
        headers: Map<String, String>,
        range: String?
    ): Map<String, Any?> {
        var lastError: Exception? = null
        for (attempt in 1..3) {
            try {
                return fetchHls(url, headers, range)
            } catch (e: Exception) {
                lastError = e
                if (attempt < 3) {
                    Thread.sleep((250L * attempt))
                }
            }
        }
        throw lastError ?: IllegalStateException("HLS fetch failed")
    }

    private fun fetchHls(
        url: String,
        headers: Map<String, String>,
        range: String?
    ): Map<String, Any?> {
        val connection = (URL(url).openConnection() as HttpURLConnection).apply {
            requestMethod = "GET"
            connectTimeout = 10000
            readTimeout = 20000
            instanceFollowRedirects = true
            useCaches = false
            headers.forEach { (key, value) -> setRequestProperty(key, value) }
            if (!range.isNullOrEmpty()) {
                setRequestProperty("Range", range)
            }
        }

        try {
            val statusCode = connection.responseCode
            val rawStream = if (statusCode >= 400) {
                connection.errorStream
            } else {
                connection.inputStream
            }
            val body = if (rawStream == null) {
                ByteArray(0)
            } else {
                val inputStream = if (connection.contentEncoding.equals("gzip", ignoreCase = true)) {
                    GZIPInputStream(rawStream)
                } else {
                    rawStream
                }
                inputStream.use { stream ->
                    val buffer = ByteArray(64 * 1024)
                    val output = ByteArrayOutputStream()
                    while (true) {
                        val read = stream.read(buffer)
                        if (read < 0) break
                        output.write(buffer, 0, read)
                    }
                    output.toByteArray()
                }
            }

            return mapOf(
                "statusCode" to statusCode,
                "contentType" to connection.contentType,
                "contentLength" to body.size,
                "acceptRanges" to connection.getHeaderField("Accept-Ranges"),
                "contentRange" to connection.getHeaderField("Content-Range"),
                "body" to body
            )
        } finally {
            connection.disconnect()
        }
    }

    private fun releaseActiveVolumeKey(notifyDart: Boolean) {
        val hadActive = activeVolumeKeyCode != null
        activeVolumeKeyCode = null
        volumeRepeatInFlight = false
        volumeRepeatInFlightSinceMs = 0L
        if (notifyDart && hadActive) {
            volumeChannel?.invokeMethod("volumeKeyUp", null)
        }
    }

    override fun onPause() {
        releaseActiveVolumeKey(notifyDart = interceptVolume)
        super.onPause()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (!hasFocus) {
            releaseActiveVolumeKey(notifyDart = interceptVolume)
        }
    }

    override fun onKeyDown(keyCode: Int, event: KeyEvent?): Boolean {
        if (interceptVolume &&
            (keyCode == KeyEvent.KEYCODE_VOLUME_UP || keyCode == KeyEvent.KEYCODE_VOLUME_DOWN)
        ) {
            val method =
                if (keyCode == KeyEvent.KEYCODE_VOLUME_UP) "volumeUp" else "volumeDown"
            val repeatCount = event?.repeatCount ?: 0
            val now = SystemClock.uptimeMillis()
            if (repeatCount == 0) {
                activeVolumeKeyCode = keyCode
                lastVolumeRepeatAtMs = now
                volumeRepeatInFlight = false
                volumeRepeatInFlightSinceMs = 0L
                volumeChannel?.invokeMethod(
                    method,
                    mapOf("repeat" to false, "repeatCount" to 0),
                )
                return true
            }
            if (volumeRepeatInFlight &&
                now - volumeRepeatInFlightSinceMs < VOLUME_IN_FLIGHT_TIMEOUT_MS
            ) {
                return true
            }
            if (now - lastVolumeRepeatAtMs < VOLUME_REPEAT_INTERVAL_MS) {
                return true
            }
            activeVolumeKeyCode = keyCode
            lastVolumeRepeatAtMs = now
            volumeRepeatInFlight = true
            volumeRepeatInFlightSinceMs = now
            volumeChannel?.invokeMethod(
                method,
                mapOf("repeat" to true, "repeatCount" to repeatCount),
                object : MethodChannel.Result {
                    override fun success(result: Any?) {
                        volumeRepeatInFlight = false
                    }

                    override fun error(
                        errorCode: String,
                        errorMessage: String?,
                        errorDetails: Any?,
                    ) {
                        volumeRepeatInFlight = false
                    }

                    override fun notImplemented() {
                        volumeRepeatInFlight = false
                    }
                },
            )
            return true
        }
        return super.onKeyDown(keyCode, event)
    }

    override fun onKeyUp(keyCode: Int, event: KeyEvent?): Boolean {
        if (interceptVolume &&
            (keyCode == KeyEvent.KEYCODE_VOLUME_UP || keyCode == KeyEvent.KEYCODE_VOLUME_DOWN)
        ) {
            if (activeVolumeKeyCode == keyCode || activeVolumeKeyCode == null) {
                releaseActiveVolumeKey(notifyDart = true)
            }
            return true
        }
        return super.onKeyUp(keyCode, event)
    }
}
