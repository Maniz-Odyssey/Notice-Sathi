package com.example.notice_sathi

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.CalendarContract
import android.provider.MediaStore
import java.util.UUID
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.security.KeyStore
import java.util.concurrent.Executors
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

class MainActivity : FlutterActivity() {
    private val worker = Executors.newSingleThreadExecutor()
    private val offline by lazy { OfflineModel(applicationContext) }
    private var picker: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "notice_saathi/device")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "read" -> background(result) { read(call.arguments as String) }
                    "write" -> background(result) {
                        write(call.argument<String>("name")!!, call.argument<String>("value"))
                        null
                    }
                    "openKeyPage" -> {
                        try {
                            startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("https://aistudio.google.com/apikey")))
                            result.success(null)
                        } catch (_: Exception) {
                            result.error("browser", "Open aistudio.google.com/apikey in a browser.", null)
                        }
                    }
                    "addCalendarReminder" -> {
                        val title = call.argument<String>("title") ?: ""
                        val description = call.argument<String>("description")
                        val location = call.argument<String>("location")
                        val beginTime = call.argument<Number>("beginTimeMillis")?.toLong()
                        val endTime = call.argument<Number>("endTimeMillis")?.toLong()
                        val intent = Intent(Intent.ACTION_INSERT).apply {
                            data = CalendarContract.Events.CONTENT_URI
                            putExtra(CalendarContract.Events.TITLE, title)
                            if (!description.isNullOrBlank()) {
                                putExtra(CalendarContract.Events.DESCRIPTION, description)
                            }
                            if (!location.isNullOrBlank()) {
                                putExtra(CalendarContract.Events.EVENT_LOCATION, location)
                            }
                            if (beginTime != null) {
                                putExtra(CalendarContract.EXTRA_EVENT_BEGIN_TIME, beginTime)
                                putExtra(CalendarContract.EXTRA_EVENT_END_TIME, endTime ?: (beginTime + 3600_000L))
                            }
                        }
                        try {
                            startActivity(intent)
                            result.success(null)
                        } catch (_: Exception) {
                            result.error("calendar", "Could not open a calendar app.", null)
                        }
                    }
                    "pickNotice" -> pickNotice(result)
                    "readPhoto" -> background(result) {
                        val id = UUID.fromString(call.arguments as String).toString()
                        val photo = File(File(noBackupFilesDir, "photos"), id)
                        if (photo.isFile) photo.readBytes() else null
                    }
                    "share" -> {
                        val payload = Intent(Intent.ACTION_SEND).apply {
                            type = "text/plain"
                            putExtra(Intent.EXTRA_TEXT, call.arguments as String)
                        }
                        try {
                            startActivity(Intent.createChooser(payload, "Share update"))
                            result.success(null)
                        } catch (_: Exception) {
                            result.error("share", "Could not open Android sharing.", null)
                        }
                    }
                    "modelStatus" -> result.success(offline.status())
                    "modelDownload" -> {
                        offline.resetCancellation()
                        background(result) { offline.download()
                            null }
                    }
                    "modelCancel" -> {
                        offline.cancel()
                        result.success(null)
                    }
                    "modelRemove" -> background(result) {
                        offline.remove()
                        null
                    }
                    "modelGenerate" -> background(result) {
                        offline.generate(call.argument<String>("prompt")!!, call.argument<String>("schema")!!)
                    }
                    "openModelTerms" -> {
                        try {
                            val uri = Uri.parse("https://ai.google.dev/gemma/terms")
                            startActivity(Intent(Intent.ACTION_VIEW, uri))
                            result.success(null)
                        } catch (_: Exception) {
                            result.error("browser", "Open ai.google.dev/gemma/terms in a browser.", null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun background(result: MethodChannel.Result, action: () -> Any?) {
        worker.execute {
            try {
                val value = action()
                runOnUiThread { result.success(value) }
            } catch (error: ModelException) {
                runOnUiThread { result.error("offline", error.message, null) }
            } catch (_: Exception) {
                runOnUiThread {
                    result.error("device", "Could not access data on this device.", null)
                }
            }
        }
    }

    private fun file(name: String): AtomicFile {
        require(name in setOf("settings", "checklists", "library", "appearance"))
        return AtomicFile(File(noBackupFilesDir, name))
    }

    private fun key(): SecretKey {
        val alias = "notice_saathi_settings"
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(alias, null) as? SecretKey)?.let { return it }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
            .apply {
                init(KeyGenParameterSpec.Builder(
                    alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
                ).setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
            }.generateKey()
    }

    private fun read(name: String): String? {
        val file = file(name)
        val bytes = try {
            file.readFully()
        } catch (error: java.io.FileNotFoundException) {
            if (file.baseFile.exists()) throw error
            return null
        }
        if (name != "settings") return bytes.toString(Charsets.UTF_8)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, bytes, 0, 12))
        return cipher.doFinal(bytes, 12, bytes.size - 12).toString(Charsets.UTF_8)
    }

    private fun write(name: String, value: String?) {
        val file = file(name)
        if (value == null) {
            file.delete()
            return
        }
        var bytes = value.toByteArray(Charsets.UTF_8)
        if (name == "settings") {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.ENCRYPT_MODE, key())
            bytes = cipher.iv + cipher.doFinal(bytes)
        }
        val stream = file.startWrite()
        try {
            stream.write(bytes)
            file.finishWrite(stream)
        } catch (error: Exception) {
            file.failWrite(stream)
            throw error
        }
    }

    private val noticeTypes = arrayOf("image/jpeg", "image/png", "image/webp")

    private fun pickNotice(result: MethodChannel.Result) {
        if (picker != null) {
            result.error("picker", "A file picker is already open.", null)
            return
        }
        val intent = if (Build.VERSION.SDK_INT >= 33) {
            Intent(MediaStore.ACTION_PICK_IMAGES).apply { type = "image/*" }
        } else {
            Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "image/*"
                putExtra(Intent.EXTRA_MIME_TYPES, noticeTypes)
            }
        }
        try {
            picker = result
            startActivityForResult(intent, 310)
        } catch (_: Exception) {
            picker = null
            result.error("picker", "Could not open the file picker.", null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != 310) return
        val result = picker ?: return
        picker = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(null)
            return
        }
        worker.execute {
            try {
                val type = contentResolver.getType(uri)
                require(type in noticeTypes)
                val bytes = contentResolver.openInputStream(uri)!!.use { input ->
                    val output = ByteArrayOutputStream()
                    val buffer = ByteArray(65536)
                    while (true) {
                        val count = input.read(buffer)
                        if (count == -1) break
                        require(output.size() + count <= 10 * 1024 * 1024)
                        output.write(buffer, 0, count)
                    }
                    output.toByteArray()
                }
                require(bytes.isNotEmpty())
                val photos = File(noBackupFilesDir, "photos").apply { mkdirs() }
                val localId = UUID.randomUUID().toString()
                File(photos, localId).writeBytes(bytes)
                runOnUiThread {
                    result.success(mapOf("mimeType" to type, "bytes" to bytes, "localId" to localId))
                }
            } catch (_: Exception) {
                runOnUiThread {
                    result.error("file", "Choose a readable JPEG, PNG or WebP up to 10 MiB.", null)
                }
            }
        }
    }

    override fun onDestroy() {
        worker.shutdown()
        super.onDestroy()
    }
}
