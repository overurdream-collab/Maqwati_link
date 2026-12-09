package com.maqwati.qat_link

import android.app.Activity
import android.content.Intent
import android.net.Uri
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private data class Export(val bytes: ByteArray, val reply: MethodChannel.Result)

    private var pendingExport: Export? = null
    private var writingExport = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.maqwati.qat_link/report_pdf"
        ).setMethodCallHandler { call, reply ->
            if (call.method != "save") {
                reply.notImplemented()
                return@setMethodCallHandler
            }
            val name = call.argument<String>("name")
            val bytes = call.argument<ByteArray>("bytes")
            if (name == null || !name.matches(Regex("[a-zA-Z0-9_-]{1,160}\\.pdf")) ||
                bytes == null || bytes.isEmpty()
            ) {
                reply.error("invalid_report", "Invalid PDF export.", null)
                return@setMethodCallHandler
            }
            if (pendingExport != null || writingExport) {
                reply.error("export_busy", "Another PDF export is in progress.", null)
                return@setMethodCallHandler
            }

            pendingExport = Export(bytes, reply)
            try {
                startActivityForResult(Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = "application/pdf"
                    putExtra(Intent.EXTRA_TITLE, name)
                    addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
                }, REPORT_REQUEST)
            } catch (_: Exception) {
                pendingExport = null
                reply.error("picker_unavailable", "Couldn't open the save dialog.", null)
            }
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REPORT_REQUEST) return
        val export = pendingExport ?: return
        pendingExport = null
        if (resultCode != Activity.RESULT_OK) {
            export.reply.success(false)
            return
        }
        val destination = data?.data
        if (destination == null || destination.scheme != "content") {
            export.reply.error("invalid_destination", "No writable document was returned.", null)
            return
        }
        writingExport = true
        Thread({ writeDocument(destination, export) }, "maqwati-pdf-save").start()
    }

    private fun writeDocument(destination: Uri, export: Export) {
        val saved = try {
            val output = contentResolver.openOutputStream(destination, "w")
                ?: throw IllegalStateException("No output stream")
            output.use { it.write(export.bytes) }
            true
        } catch (_: Exception) {
            false
        }
        runOnUiThread {
            writingExport = false
            if (saved) export.reply.success(true)
            else export.reply.error("write_failed", "Couldn't write the PDF.", null)
        }
    }

    companion object {
        private const val REPORT_REQUEST = 58274
    }
}
