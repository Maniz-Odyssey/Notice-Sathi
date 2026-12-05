package com.example.notice_sathi

import android.content.Context
import android.os.Build
import android.os.StatFs
import com.google.ai.edge.litertlm.Backend
import com.google.ai.edge.litertlm.ConversationConfig
import com.google.ai.edge.litertlm.Engine
import com.google.ai.edge.litertlm.EngineConfig
import com.google.ai.edge.litertlm.LogSeverity
import com.google.ai.edge.litertlm.ResponseFormat
import com.google.ai.edge.litertlm.SamplerConfig
import java.io.File
import java.io.IOException
import java.net.URL
import java.security.MessageDigest
import java.util.concurrent.CancellationException
import javax.net.ssl.HttpsURLConnection

internal class OfflineModel(private val context: Context) {
    private val model = File(context.noBackupFilesDir, "gemma3-1b-q4.litertlm")
    private val runtimeCache = File(context.cacheDir, "gemma3-1b-q4")
    private val partial = File(context.noBackupFilesDir, "gemma3-1b-q4.part")
    private val expectedBytes = 584417280L
    private val requiredFreeBytes = expectedBytes + 512 * 1024 * 1024
    private val sha256 = "1325ae366d31950f137c9c357b9fa89448b176d76998180c08ceaca78bba98be"
    private val source = "https://huggingface.co/cuesetac/gemma-3-1b-it-litertlm/resolve/" +
        "fa24f0b6d88a93cb4610ab958480a52525cc720a/Gemma3-1B-IT_multi-prefill-seq_q4_ekv4096.litertlm"
    private val supported = "arm64-v8a" in Build.SUPPORTED_64_BIT_ABIS
    private val freeBytes get() = StatFs(context.noBackupFilesDir.path).availableBytes
    private val installed get() = model.length() == expectedBytes

    @Volatile private var downloaded = 0L
    @Volatile private var cancelled = false

    fun status() = mapOf(
        "supported" to supported,
        "installed" to installed,
        "downloadBytes" to expectedBytes,
        "availableBytes" to freeBytes,
        "requiredFreeBytes" to requiredFreeBytes,
        "downloadedBytes" to downloaded
    )

    fun resetCancellation() { cancelled = false }
    fun cancel() { cancelled = true }

    fun download() {
        if (!supported) throw ModelException("Offline analysis requires an ARM64 Android device.")
        if (installed) return
        partial.delete()
        if (freeBytes < requiredFreeBytes) {
            throw ModelException("Free at least 1.13 GB for the model and runtime cache, then retry.")
        }

        downloaded = 0
        val connection = URL(source).openConnection() as HttpsURLConnection
        connection.connectTimeout = 15000
        connection.readTimeout = 15000
        val digest = MessageDigest.getInstance("SHA-256")
        try {
            if (cancelled) throw CancellationException()
            if (connection.responseCode != 200) {
                throw ModelException("The model server returned HTTP ${connection.responseCode}. Retry the download.")
            }
            connection.inputStream.use { input ->
                partial.outputStream().buffered().use { output ->
                    val buffer = ByteArray(128 * 1024)
                    while (true) {
                        if (cancelled) throw CancellationException()
                        val count = input.read(buffer)
                        if (count < 0) break
                        if (downloaded + count > expectedBytes) {
                            throw ModelException("The downloaded model has an unexpected size.")
                        }
                        output.write(buffer, 0, count)
                        digest.update(buffer, 0, count)
                        downloaded += count
                    }
                }
            }
            if (cancelled) throw CancellationException()
            val actualHash = digest.digest().joinToString("") { "%02x".format(it) }
            if (downloaded != expectedBytes || actualHash != sha256) {
                throw ModelException("The download failed the model integrity check. Retry the download.")
            }
            if (!partial.renameTo(model)) throw ModelException("Could not store the downloaded model.")
        } catch (_: CancellationException) {
            throw ModelException("Download canceled.")
        } catch (_: IOException) {
            if (cancelled) throw ModelException("Download canceled.")
            throw ModelException("The download was interrupted. Check internet and available storage, then retry.")
        } finally {
            connection.disconnect()
            partial.delete()
            downloaded = 0
        }
    }

    fun remove() {
        if (model.exists() && !model.delete()) {
            throw ModelException("Could not remove the model from this device.")
        }
        partial.delete()
        if (!runtimeCache.deleteRecursively()) {
            throw ModelException("The model was removed, but Android could not clear its runtime cache.")
        }
    }

    fun generate(prompt: String, schema: String): String {
        if (!installed) throw ModelException("Download the offline model in AI settings.")
        if (!supported) throw ModelException("Offline analysis requires an ARM64 Android device.")
        try {
            Engine.setNativeMinLogSeverity(LogSeverity.ERROR)
            runtimeCache.mkdirs()
            val config = EngineConfig(
                modelPath = model.path,
                backend = Backend.CPU(),
                maxNumTokens = 4096,
                cacheDir = runtimeCache.path
            )
            Engine(config).use { engine ->
                engine.initialize()
                val conversation = ConversationConfig(
                    samplerConfig = SamplerConfig(topK = 1, topP = 1.0, temperature = 0.0),
                    maxOutputToken = 1024,
                    enableResponseFormat = true
                )
                return engine.createConversation(conversation).use { chat ->
                    chat.sendMessage(prompt, responseFormat = ResponseFormat.json(schema)).toString()
                }
            }
        } catch (_: LinkageError) {
            throw ModelException("The LiteRT-LM runtime could not load on this Android device.")
        } catch (_: Exception) {
            throw ModelException("Gemma could not analyze this input on this device. Try shorter pasted text or retry setup.")
        }
    }
}

internal class ModelException(message: String) : Exception(message)
