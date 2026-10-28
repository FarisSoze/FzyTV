package com.fzytv.fzytv

import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var backupPicker: BackupPicker? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        TvPlatform.register(this, flutterEngine)
        backupPicker = BackupPicker(this, flutterEngine.dartExecutor.binaryMessenger)
    }

    @Deprecated("Activity result for the backup file picker")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        backupPicker?.onActivityResult(requestCode, resultCode, data)
    }
}
