package com.fzytv.fzytv

import android.app.UiModeManager
import android.content.Context
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/** Tells the Dart side whether it runs on a TV (Android TV / Google TV), so it can switch to remote control mode. */
object TvPlatform {
    fun register(context: Context, engine: FlutterEngine) {
        MethodChannel(engine.dartExecutor.binaryMessenger, "fzytv/platform").setMethodCallHandler { call, result ->
            when (call.method) {
                "isTv" -> result.success(isTv(context))
                // Receiver mode: the name the phone shows ("FzyTV - <name>") and whether this is a tablet.
                "deviceInfo" -> result.success(mapOf(
                    "name" to deviceName(context),
                    "smallestWidthDp" to context.resources.configuration.smallestScreenWidthDp,
                ))
                else -> result.notImplemented()
            }
        }
    }

    /** The name the owner gave the device (Settings > About), else the model. */
    fun deviceName(context: Context): String {
        val r = context.contentResolver
        for (read in listOf<() -> String?>(
            { if (Build.VERSION.SDK_INT >= 25) Settings.Global.getString(r, Settings.Global.DEVICE_NAME) else null },
            { Settings.Secure.getString(r, "bluetooth_name") },
        )) {
            val n = try { read() } catch (_: Exception) { null }
            if (!n.isNullOrBlank()) return n.trim()
        }
        val model = Build.MODEL ?: "Android"
        val maker = Build.MANUFACTURER ?: ""
        return if (maker.isNotEmpty() && !model.startsWith(maker, ignoreCase = true)) "${maker.replaceFirstChar { it.uppercase() }} $model" else model
    }

    fun isTv(context: Context): Boolean {
        val ui = context.getSystemService(Context.UI_MODE_SERVICE) as? UiModeManager
        if (ui?.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION) return true
        val pm = context.packageManager
        return pm.hasSystemFeature(PackageManager.FEATURE_LEANBACK) || pm.hasSystemFeature("android.software.leanback_only")
    }
}
