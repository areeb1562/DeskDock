package com.lyseibug.deskdock

import android.Manifest
import android.annotation.SuppressLint
import android.app.ActivityManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Color
import android.hardware.display.DisplayManager
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.telephony.PhoneStateListener
import android.telephony.TelephonyCallback
import android.telephony.TelephonyManager
import android.view.Display
import android.view.Surface
import android.view.SurfaceHolder
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.view.WindowManager
import androidx.annotation.RequiresApi
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.view.ViewCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterSurfaceView
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        const val CHANNEL = "com.lyseibug.deskdock/device"
        const val BOOT_PREFS = "deskdock_boot_prefs"
        const val KEY_LAUNCH_ON_BOOT = "launch_on_boot"
        const val REQ_READ_PHONE_STATE = 4091
        const val MIN_HIGH_REFRESH_RATE_HZ = 100f
        private const val REFRESH_RATE_EPSILON = 0.5f
    }

    private var multicastLock: WifiManager.MulticastLock? = null
    private var immersiveActive: Boolean = true
    private var displayManager: DisplayManager? = null
    private var targetRefreshRate: Float = 0f
    private var flutterSurfaceHolder: SurfaceHolder? = null
    private var kioskDesired: Boolean = false
    private var allowCallsInKiosk: Boolean = false
    private var temporarilyUnpinnedForCall: Boolean = false
    private var repinAfterPermissionDialog: Boolean = false
    private var isActivityResumed: Boolean = false
    private var currentCallState: Int = TelephonyManager.CALL_STATE_IDLE
    private var pendingCallPermissionResult: MethodChannel.Result? = null
    private var telephonyManager: TelephonyManager? = null
    private var modernCallCallback: Any? = null
    private var legacyPhoneListener: Any? = null

    private val displayListener = object : DisplayManager.DisplayListener {
        override fun onDisplayAdded(displayId: Int) = Unit
        override fun onDisplayRemoved(displayId: Int) = Unit
        override fun onDisplayChanged(displayId: Int) {
            val activeId = getActiveDisplay()?.displayId ?: return
            if (displayId == activeId) {
                runOnUiThread { applyMaxRefreshRate() }
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        applyCutoutModeNever()
        installCutoutPaddingListener()
        displayManager = (getSystemService(Context.DISPLAY_SERVICE) as? DisplayManager)?.also {
            it.registerDisplayListener(displayListener, Handler(Looper.getMainLooper()))
        }
        applyMaxRefreshRate()
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        applyCutoutModeNever()
        findViewById<View>(android.R.id.content)?.let { ViewCompat.requestApplyInsets(it) }
        applyMaxRefreshRate()
    }

    override fun onResume() {
        super.onResume()
        isActivityResumed = true
        applyCutoutModeNever()
        applyMaxRefreshRate()
        maybeResumeKioskLockTask()
    }

    override fun onFlutterUiDisplayed() {
        super.onFlutterUiDisplayed()
        applyMaxRefreshRate()
    }

    override fun onPause() {
        isActivityResumed = false
        super.onPause()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) {
            applyCutoutModeNever()
            applyMaxRefreshRate()
            maybeResumeKioskLockTask()
            if (immersiveActive) {
                applyImmersiveSystemBars(true)
            }
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != REQ_READ_PHONE_STATE) return

        val pending = pendingCallPermissionResult
        pendingCallPermissionResult = null
        val granted = grantResults.isNotEmpty() &&
            grantResults[0] == PackageManager.PERMISSION_GRANTED

        if (granted) {
            allowCallsInKiosk = true
            registerCallStateListener()
        } else {
            allowCallsInKiosk = false
            unregisterCallStateListener()
        }

        maybeResumeKioskLockTask()
        pending?.success(granted)
    }

    private fun isInLockTask(): Boolean {
        val am = getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager ?: return false
        return am.lockTaskModeState != ActivityManager.LOCK_TASK_MODE_NONE
    }

    private fun maybeResumeKioskLockTask() {
        val callActive =
            allowCallsInKiosk && currentCallState != TelephonyManager.CALL_STATE_IDLE
        if (kioskDesired &&
            (temporarilyUnpinnedForCall || repinAfterPermissionDialog) &&
            !callActive
        ) {
            temporarilyUnpinnedForCall = false
            repinAfterPermissionDialog = false
            if (!isInLockTask()) {
                try {
                    startLockTask()
                } catch (_: Exception) {
                }
            }
        }
    }

    private fun handleSetAllowCallsInKiosk(
        enabled: Boolean,
        requestPermission: Boolean,
        result: MethodChannel.Result
    ) {
        if (!enabled) {
            allowCallsInKiosk = false
            unregisterCallStateListener()
            maybeResumeKioskLockTask()
            result.success(false)
            return
        }

        val granted = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.READ_PHONE_STATE
        ) == PackageManager.PERMISSION_GRANTED

        if (granted) {
            allowCallsInKiosk = true
            registerCallStateListener()
            result.success(true)
            return
        }

        if (!requestPermission) {
            allowCallsInKiosk = false
            unregisterCallStateListener()
            result.success(false)
            return
        }

        if (pendingCallPermissionResult != null) {
            result.success(false)
            return
        }

        pendingCallPermissionResult = result
        repinAfterPermissionDialog = isInLockTask()
        if (repinAfterPermissionDialog) {
            // Temporarily unpin so Android does not block its runtime permission dialog.
            try {
                stopLockTask()
            } catch (_: Exception) {
            }
        }
        ActivityCompat.requestPermissions(
            this,
            arrayOf(Manifest.permission.READ_PHONE_STATE),
            REQ_READ_PHONE_STATE
        )
    }

    @SuppressLint("MissingPermission")
    private fun registerCallStateListener() {
        if (ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.READ_PHONE_STATE
            ) != PackageManager.PERMISSION_GRANTED
        ) {
            return
        }

        val tm = telephonyManager
            ?: (getSystemService(Context.TELEPHONY_SERVICE) as? TelephonyManager)?.also {
                telephonyManager = it
            }
            ?: return

        unregisterCallStateListener()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            registerModernCallCallback(tm)
        } else {
            registerLegacyPhoneListener(tm)
        }
    }

    @RequiresApi(Build.VERSION_CODES.S)
    @SuppressLint("MissingPermission")
    private fun registerModernCallCallback(tm: TelephonyManager) {
        val callback = object : TelephonyCallback(), TelephonyCallback.CallStateListener {
            override fun onCallStateChanged(state: Int) {
                runOnUiThread { handleCallStateChanged(state) }
            }
        }
        modernCallCallback = callback
        tm.registerTelephonyCallback(mainExecutor, callback)
    }

    @Suppress("DEPRECATION")
    @SuppressLint("MissingPermission")
    private fun registerLegacyPhoneListener(tm: TelephonyManager) {
        val listener = object : PhoneStateListener() {
            @Deprecated("Deprecated in Java")
            override fun onCallStateChanged(state: Int, phoneNumber: String?) {
                runOnUiThread { handleCallStateChanged(state) }
            }
        }
        legacyPhoneListener = listener
        tm.listen(listener, PhoneStateListener.LISTEN_CALL_STATE)
    }

    private fun unregisterCallStateListener() {
        val tm = telephonyManager ?: return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val cb = modernCallCallback as? TelephonyCallback
            if (cb != null) {
                try {
                    tm.unregisterTelephonyCallback(cb)
                } catch (_: Exception) {
                }
            }
            modernCallCallback = null
        } else {
            @Suppress("DEPRECATION")
            val listener = legacyPhoneListener as? PhoneStateListener
            if (listener != null) {
                try {
                    @Suppress("DEPRECATION")
                    tm.listen(listener, PhoneStateListener.LISTEN_NONE)
                } catch (_: Exception) {
                }
            }
            legacyPhoneListener = null
        }
        currentCallState = TelephonyManager.CALL_STATE_IDLE
    }

    private fun handleCallStateChanged(state: Int) {
        currentCallState = state
        if (!allowCallsInKiosk) return
        when (state) {
            TelephonyManager.CALL_STATE_RINGING,
            TelephonyManager.CALL_STATE_OFFHOOK -> {
                if (kioskDesired && isInLockTask()) {
                    temporarilyUnpinnedForCall = true
                    try {
                        stopLockTask()
                    } catch (_: Exception) {
                    }
                }
            }

            TelephonyManager.CALL_STATE_IDLE -> {
                if (isActivityResumed) {
                    maybeResumeKioskLockTask()
                }
            }
        }
    }

    private fun applyCutoutModeNever() {
        try {
            window.decorView.setBackgroundColor(Color.BLACK)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                val params = window.attributes
                if (params.layoutInDisplayCutoutMode !=
                    WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_NEVER
                ) {
                    params.layoutInDisplayCutoutMode =
                        WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_NEVER
                    window.attributes = params
                }
            }
        } catch (_: Exception) {
        }
    }

    private fun installCutoutPaddingListener() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) return
        val contentView = findViewById<ViewGroup>(android.R.id.content) ?: return
        contentView.setBackgroundColor(Color.BLACK)
        ViewCompat.setOnApplyWindowInsetsListener(contentView) { view, windowInsets ->
            val group = view as ViewGroup
            val cutout = windowInsets.getInsets(WindowInsetsCompat.Type.displayCutout())
            if (group.paddingLeft != cutout.left ||
                group.paddingTop != cutout.top ||
                group.paddingRight != cutout.right ||
                group.paddingBottom != cutout.bottom
            ) {
                group.setPadding(cutout.left, cutout.top, cutout.right, cutout.bottom)
            }

            val hasCutout =
                cutout.left > 0 || cutout.top > 0 || cutout.right > 0 || cutout.bottom > 0
            val outgoing = if (hasCutout) {
                stripDisplayCutout(
                    windowInsets.inset(cutout.left, cutout.top, cutout.right, cutout.bottom),
                    group
                )
            } else {
                windowInsets
            }

            for (i in 0 until group.childCount) {
                ViewCompat.dispatchApplyWindowInsets(group.getChildAt(i), outgoing)
            }
            WindowInsetsCompat.CONSUMED
        }
        ViewCompat.requestApplyInsets(contentView)
    }

    private fun stripDisplayCutout(windowInsets: WindowInsetsCompat, view: View): WindowInsetsCompat {
        val platformInsets = windowInsets.toWindowInsets() ?: return windowInsets
        val cleaned = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            WindowInsets.Builder(platformInsets)
                .setDisplayCutout(null)
                .setInsets(WindowInsets.Type.displayCutout(), android.graphics.Insets.NONE)
                .build()
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            @Suppress("DEPRECATION")
            platformInsets.consumeDisplayCutout()
        } else {
            platformInsets
        }
        return WindowInsetsCompat.toWindowInsetsCompat(cleaned, view)
    }

    override fun onFlutterSurfaceViewCreated(flutterSurfaceView: FlutterSurfaceView) {
        super.onFlutterSurfaceViewCreated(flutterSurfaceView)
        flutterSurfaceHolder = flutterSurfaceView.holder
        flutterSurfaceView.holder.addCallback(object : SurfaceHolder.Callback {
            override fun surfaceCreated(holder: SurfaceHolder) {
                applySurfaceFrameRate(holder.surface)
            }

            override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {
                applySurfaceFrameRate(holder.surface)
            }

            override fun surfaceDestroyed(holder: SurfaceHolder) = Unit
        })
        applySurfaceFrameRate(flutterSurfaceView.holder.surface)
    }

    private fun getActiveDisplay(): Display? {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            display ?: @Suppress("DEPRECATION") windowManager.defaultDisplay
        } else {
            @Suppress("DEPRECATION")
            windowManager.defaultDisplay
        }
    }

    private fun applyMaxRefreshRate() {
        try {
            val activeDisplay = getActiveDisplay() ?: return
            val currentMode = activeDisplay.mode ?: return
            val sameResModes = activeDisplay.supportedModes.filter { mode ->
                mode.physicalWidth == currentMode.physicalWidth &&
                    mode.physicalHeight == currentMode.physicalHeight
            }
            val modePool = if (sameResModes.isNotEmpty()) {
                sameResModes
            } else {
                activeDisplay.supportedModes.toList()
            }
            val highRefreshModes = modePool.filter {
                it.refreshRate >= MIN_HIGH_REFRESH_RATE_HZ - REFRESH_RATE_EPSILON
            }
            val bestMode = (if (highRefreshModes.isNotEmpty()) highRefreshModes else modePool)
                .maxByOrNull { it.refreshRate }
                ?: return

            targetRefreshRate = bestMode.refreshRate
            val params = window.attributes
            var changed = false
            if (params.preferredDisplayModeId != bestMode.modeId) {
                params.preferredDisplayModeId = bestMode.modeId
                changed = true
            }
            if (params.preferredRefreshRate != targetRefreshRate) {
                params.preferredRefreshRate = targetRefreshRate
                changed = true
            }
            if (changed) {
                window.attributes = params
            }
            flutterSurfaceHolder?.surface?.let { applySurfaceFrameRate(it) }
        } catch (_: Exception) {
        }
    }

    private fun applySurfaceFrameRate(surface: Surface?) {
        if (surface == null || !surface.isValid || targetRefreshRate <= 0f) return
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                surface.setFrameRate(
                    targetRefreshRate,
                    Surface.FRAME_RATE_COMPATIBILITY_DEFAULT,
                    Surface.CHANGE_FRAME_RATE_ALWAYS
                )
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                surface.setFrameRate(
                    targetRefreshRate,
                    Surface.FRAME_RATE_COMPATIBILITY_DEFAULT
                )
            }
        } catch (_: Exception) {
        }
    }

    private fun applyImmersiveSystemBars(enabled: Boolean) {
        val controller = WindowCompat.getInsetsController(window, window.decorView)
        controller.systemBarsBehavior =
            WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        if (enabled) {
            controller.hide(WindowInsetsCompat.Type.systemBars())
        } else {
            controller.show(WindowInsetsCompat.Type.systemBars())
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)

        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "setKeepScreenOn" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    runOnUiThread {
                        if (enabled) {
                            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        } else {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        }
                    }
                    result.success(true)
                }

                "setWindowBrightness" -> {
                    val brightness = (call.argument<Double>("brightness") ?: -1.0).toFloat()
                    runOnUiThread {
                        val params = window.attributes
                        params.screenBrightness = if (brightness < 0f) {
                            WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                        } else {
                            brightness.coerceIn(0.01f, 1.0f)
                        }
                        window.attributes = params
                    }
                    result.success(true)
                }

                "setImmersiveMode" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    immersiveActive = enabled
                    runOnUiThread {
                        applyImmersiveSystemBars(enabled)
                    }
                    result.success(true)
                }

                "setLockTaskMode" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    try {
                        kioskDesired = enabled
                        if (enabled) {
                            if (allowCallsInKiosk &&
                                currentCallState != TelephonyManager.CALL_STATE_IDLE
                            ) {
                                temporarilyUnpinnedForCall = true
                            } else {
                                temporarilyUnpinnedForCall = false
                                startLockTask()
                            }
                        } else {
                            temporarilyUnpinnedForCall = false
                            repinAfterPermissionDialog = false
                            try {
                                stopLockTask()
                            } catch (_: Exception) {
                            }
                        }
                        result.success(true)
                    } catch (ex: Exception) {
                        result.error("LOCK_TASK_FAILED", ex.message, null)
                    }
                }

                "setAllowCallsInKiosk" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    val requestPermission =
                        call.argument<Boolean>("requestPermission") ?: true
                    runOnUiThread {
                        handleSetAllowCallsInKiosk(enabled, requestPermission, result)
                    }
                }

                "quitApp" -> {
                    runOnUiThread {
                        kioskDesired = false
                        temporarilyUnpinnedForCall = false
                        repinAfterPermissionDialog = false
                        try {
                            stopLockTask()
                        } catch (_: Exception) {
                        }
                        finishAndRemoveTask()
                    }
                    result.success(true)
                }

                "isInLockTaskMode" -> {
                    result.success(isInLockTask())
                }

                "canDrawOverlays" -> {
                    result.success(Settings.canDrawOverlays(this))
                }

                "openOverlaySettings" -> {
                    val intent = Intent(
                        Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                        Uri.parse("package:$packageName")
                    )
                    intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    startActivity(intent)
                    result.success(true)
                }

                "setLaunchOnBoot" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    getSharedPreferences(BOOT_PREFS, Context.MODE_PRIVATE)
                        .edit()
                        .putBoolean(KEY_LAUNCH_ON_BOOT, enabled)
                        .apply()
                    result.success(true)
                }

                "isLaunchOnBootEnabled" -> {
                    val enabled = getSharedPreferences(BOOT_PREFS, Context.MODE_PRIVATE)
                        .getBoolean(KEY_LAUNCH_ON_BOOT, false)
                    result.success(enabled)
                }

                "acquireMulticastLock" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: true
                    updateMulticastLock(enabled)
                    result.success(true)
                }

                "applyMaxRefreshRate" -> {
                    if (Looper.myLooper() == Looper.getMainLooper()) {
                        applyMaxRefreshRate()
                    } else {
                        runOnUiThread { applyMaxRefreshRate() }
                    }
                    val activeDisplay = getActiveDisplay()
                    val currentRate = if (targetRefreshRate > 0f) {
                        targetRefreshRate.toDouble()
                    } else {
                        activeDisplay?.mode?.refreshRate?.toDouble() ?: 60.0
                    }
                    val maxRate = activeDisplay?.supportedModes
                        ?.maxOfOrNull { it.refreshRate.toDouble() } ?: currentRate
                    result.success(
                        mapOf(
                            "refreshRate" to currentRate,
                            "maxRefreshRate" to maxRate
                        )
                    )
                }

                "getDeviceInfo" -> {
                    val activeDisplay = getActiveDisplay()
                    val currentRate = activeDisplay?.mode?.refreshRate?.toDouble() ?: 60.0
                    val maxRate = activeDisplay?.supportedModes
                        ?.maxOfOrNull { it.refreshRate.toDouble() } ?: currentRate
                    result.success(
                        mapOf(
                            "model" to "${Build.MANUFACTURER} ${Build.MODEL}",
                            "sdkInt" to Build.VERSION.SDK_INT,
                            "refreshRate" to currentRate,
                            "maxRefreshRate" to maxRate
                        )
                    )
                }

                else -> result.notImplemented()
            }
        }
    }

    private fun updateMulticastLock(enabled: Boolean) {
        if (enabled) {
            if (multicastLock == null) {
                val wifiManager = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
                multicastLock = wifiManager?.createMulticastLock("deskdock_mdns")?.apply {
                    setReferenceCounted(false)
                }
            }
            if (multicastLock?.isHeld == false) {
                multicastLock?.acquire()
            }
        } else {
            if (multicastLock?.isHeld == true) {
                multicastLock?.release()
            }
        }
    }

    override fun onDestroy() {
        pendingCallPermissionResult = null
        unregisterCallStateListener()
        displayManager?.unregisterDisplayListener(displayListener)
        updateMulticastLock(false)
        super.onDestroy()
    }
}
