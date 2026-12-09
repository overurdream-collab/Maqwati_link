package com.maqwati.qat_link

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.provider.ContactsContract
import android.provider.ContactsContract.CommonDataKinds.Phone
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private data class Export(val bytes: ByteArray, val reply: MethodChannel.Result)

    private var pendingExport: Export? = null
    private var writingExport = false
    private var pendingContact: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.maqwati.qat_link/phone_contact"
        ).setMethodCallHandler { call, reply ->
            if (call.method == "pick") pickPhoneContact(reply)
            else reply.notImplemented()
        }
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
        if (requestCode == CONTACT_REQUEST) {
            finishPickingPhoneContact(resultCode, data?.data)
            return
        }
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

    private fun pickPhoneContact(reply: MethodChannel.Result) {
        if (pendingContact != null) {
            reply.error("contact_picker_busy", "Contact selection is already open.", null)
            return
        }
        pendingContact = reply
        try {
            val picker = Intent(Intent.ACTION_PICK).apply {
                type = Phone.CONTENT_TYPE
            }
            startActivityForResult(picker, CONTACT_REQUEST)
        } catch (_: Exception) {
            pendingContact = null
            reply.error("contact_picker_unavailable", "Couldn't open phone contacts.", null)
        }
    }

    private fun finishPickingPhoneContact(resultCode: Int, selected: Uri?) {
        val reply = pendingContact ?: return
        if (resultCode != Activity.RESULT_OK) {
            pendingContact = null
            reply.success(null)
            return
        }
        if (selected?.scheme != "content" || selected.authority != ContactsContract.AUTHORITY) {
            pendingContact = null
            reply.error("contact_selection_invalid", "No readable phone contact was selected.", null)
            return
        }
        // Only this URI is temporarily granted by the system picker. Never
        // query the address book or persist the URI grant.
        Thread({
            val picked = try {
                contentResolver.query(
                    selected, arrayOf(Phone.NUMBER, Phone.DISPLAY_NAME), null, null, null
                )?.use { cursor ->
                    if (!cursor.moveToFirst() || !cursor.isLast) null
                    else {
                        val numberIndex = cursor.getColumnIndex(Phone.NUMBER)
                        val nameIndex = cursor.getColumnIndex(Phone.DISPLAY_NAME)
                        val phone = if (numberIndex < 0) null else cursor.getString(numberIndex)?.trim()
                        val name = if (nameIndex < 0) null else cursor.getString(nameIndex)?.trim()
                        if (phone.isNullOrEmpty()) null
                        else mapOf("phone" to phone, "name" to name?.takeIf(String::isNotEmpty))
                    }
                }
            } catch (_: Exception) {
                null
            }
            runOnUiThread {
                pendingContact = null
                if (picked != null) reply.success(picked)
                else reply.error("contact_unreadable", "Couldn't read the selected number.", null)
            }
        }, "maqwati-phone-contact").start()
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
        private const val CONTACT_REQUEST = 58275
    }
}
