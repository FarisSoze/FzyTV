package com.fzytv.fzytv

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Android Storage Access Framework: no storage permission or filesystem path needed. */
class BackupPicker(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "fzytv/backup")
    private var pending: MethodChannel.Result? = null
    private var exportJson: String? = null
    private val openRequest = 9011
    private val saveRequest = 9012

    init {
        channel.setMethodCallHandler { call, result ->
            if (pending != null) {
                result.error("busy", "File picker is already open", null)
                return@setMethodCallHandler
            }
            when (call.method) {
                "open" -> {
                    pending = result
                    val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "*/*"
                    }
                    launch(intent, openRequest)
                }
                "save" -> {
                    exportJson = call.argument<String>("json")
                    pending = result
                    val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "application/json"
                        putExtra(Intent.EXTRA_TITLE, "fzytv-backup.json")
                    }
                    launch(intent, saveRequest)
                }
                else -> result.notImplemented()
            }
        }
    }

    /** A device without a file picker app (some TVs) answers with an error instead of hanging. */
    private fun launch(intent: Intent, request: Int) {
        try {
            activity.startActivityForResult(intent, request)
        } catch (e: ActivityNotFoundException) {
            pending?.error("no_picker", "No file picker on this device", null)
            pending = null
            exportJson = null
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != openRequest && requestCode != saveRequest) return
        val result = pending ?: return
        pending = null
        try {
            val uri = if (resultCode == Activity.RESULT_OK) data?.data else null
            if (uri == null) {
                result.success(null)
            } else if (requestCode == openRequest) {
                val json = activity.contentResolver.openInputStream(uri)?.bufferedReader(Charsets.UTF_8)?.use { it.readText() }
                    ?: throw IllegalStateException("Cannot open backup")
                result.success(json)
            } else {
                activity.contentResolver.openOutputStream(uri, "wt")?.use {
                    it.write((exportJson ?: "").toByteArray(Charsets.UTF_8))
                } ?: throw IllegalStateException("Cannot save backup")
                result.success(true)
            }
        } catch (e: Exception) {
            result.error("file_error", e.message, null)
        } finally {
            exportJson = null
        }
    }
}
