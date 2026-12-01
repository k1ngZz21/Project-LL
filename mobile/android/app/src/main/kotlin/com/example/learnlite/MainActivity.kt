package com.example.learnlite

import android.app.Activity
import android.content.ContentValues
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Saves files the learner asks to keep (certificate PDFs) to Downloads.
 *
 * Android 10 (API 29) and later: written straight into the shared Downloads
 * collection through MediaStore, which needs no storage permission.
 * Older versions: the system "save as" picker opens in Downloads, which also
 * needs no permission. Either way the result is the saved file's name, or
 * null when the learner cancels the picker.
 */
class MainActivity : FlutterActivity() {
    private val mainHandler = Handler(Looper.getMainLooper())
    private var pendingSave: PendingSave? = null

    private class PendingSave(val bytes: ByteArray, val result: MethodChannel.Result)

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                if (call.method != "saveToDownloads") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val bytes = call.argument<ByteArray>("bytes")
                val filename = call.argument<String>("filename")
                val mimeType = call.argument<String>("mimeType") ?: "application/pdf"
                if (bytes == null || filename.isNullOrBlank()) {
                    result.error("bad_arguments", "bytes and filename are required", null)
                } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    saveWithMediaStore(bytes, filename, mimeType, result)
                } else {
                    saveWithPicker(bytes, filename, mimeType, result)
                }
            }
    }

    private fun saveWithMediaStore(
        bytes: ByteArray,
        filename: String,
        mimeType: String,
        result: MethodChannel.Result,
    ) {
        Thread {
            val resolver = applicationContext.contentResolver
            var uri: Uri? = null
            try {
                val values = ContentValues().apply {
                    put(MediaStore.MediaColumns.DISPLAY_NAME, filename)
                    put(MediaStore.MediaColumns.MIME_TYPE, mimeType)
                    put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS)
                    put(MediaStore.MediaColumns.IS_PENDING, 1)
                }
                uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                    ?: throw IllegalStateException("Downloads did not accept the file")
                resolver.openOutputStream(uri)?.use { it.write(bytes) }
                    ?: throw IllegalStateException("Downloads could not be opened")
                resolver.update(
                    uri,
                    ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) },
                    null,
                    null,
                )
                // Android renames a duplicate ("name (1).pdf"): report the real name.
                val savedName = resolver.query(
                    uri,
                    arrayOf(MediaStore.MediaColumns.DISPLAY_NAME),
                    null,
                    null,
                    null,
                )?.use { cursor -> if (cursor.moveToFirst()) cursor.getString(0) else null }
                    ?: filename
                mainHandler.post { result.success(savedName) }
            } catch (error: Exception) {
                uri?.let { runCatching { resolver.delete(it, null, null) } }
                mainHandler.post { result.error("save_failed", error.message, null) }
            }
        }.start()
    }

    private fun saveWithPicker(
        bytes: ByteArray,
        filename: String,
        mimeType: String,
        result: MethodChannel.Result,
    ) {
        if (pendingSave != null) {
            result.error("busy", "Another file is being saved", null)
            return
        }
        pendingSave = PendingSave(bytes, result)
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = mimeType
            putExtra(Intent.EXTRA_TITLE, filename)
        }
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(intent, SAVE_REQUEST)
        } catch (error: Exception) {
            pendingSave = null
            result.error("save_failed", error.message, null)
        }
    }

    @Deprecated("Deprecated in Android; FlutterActivity still delivers it.")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != SAVE_REQUEST) return
        val save = pendingSave ?: return
        pendingSave = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            save.result.success(null)
            return
        }
        Thread {
            try {
                contentResolver.openOutputStream(uri)?.use { it.write(save.bytes) }
                    ?: throw IllegalStateException("The chosen file could not be opened")
                val name = uri.lastPathSegment?.substringAfterLast('/') ?: "file"
                mainHandler.post { save.result.success(name) }
            } catch (error: Exception) {
                mainHandler.post { save.result.error("save_failed", error.message, null) }
            }
        }.start()
    }

    companion object {
        private const val CHANNEL = "learnlite/files"
        private const val SAVE_REQUEST = 4107
    }
}
