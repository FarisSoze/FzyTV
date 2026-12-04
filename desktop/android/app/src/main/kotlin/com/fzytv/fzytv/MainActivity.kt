package com.fzytv.fzytv

import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import android.view.WindowManager
import android.provider.Settings

class MainActivity : FlutterActivity() {
    private var backupPicker: BackupPicker? = null
    private var castBridge: CastBridge? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        TvPlatform.register(this, flutterEngine)
        castBridge = CastBridge(applicationContext, flutterEngine)
        backupPicker = BackupPicker(this, flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "fzytv/brightness").setMethodCallHandler { call, result ->
            when (call.method) {
                "get" -> result.success(if (window.attributes.screenBrightness < 0f)
                    Settings.System.getInt(contentResolver, Settings.System.SCREEN_BRIGHTNESS, 128) / 255.0
                    else window.attributes.screenBrightness.toDouble())
                "set" -> {
                    val level = (call.arguments as? Number)?.toFloat()
                    if (level == null) result.error("argument", "Brightness level required", null)
                    else {
                        val params = window.attributes
                        params.screenBrightness = level.coerceIn(0.01f, 1f)
                        window.attributes = params
                        result.success(null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    @Deprecated("Activity result for the backup file picker")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        backupPicker?.onActivityResult(requestCode, resultCode, data)
    }
}
