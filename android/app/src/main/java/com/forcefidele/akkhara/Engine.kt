package com.forcefidele.akkhara

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.MessageQueue
import android.os.ParcelFileDescriptor
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.concurrent.Executors

/**
 * The shared Swift engine (android/core), called with JSON requests. As on
 * iOS, suggestions run on one background thread ([background]); everything
 * else runs on the main thread, where the engine keeps its main-thread state
 * and where its main queue is drained.
 */
object Engine {
    @JvmStatic private external fun nativeStart(dataDir: String, filesDir: String): Int
    @JvmStatic private external fun nativeDrainMainQueue()
    @JvmStatic private external fun nativeSupersede(generation: Long)
    @JvmStatic private external fun nativeCall(request: ByteArray): ByteArray
    @JvmStatic private external fun nativeReviewBeam(logits: FloatArray, frames: Int, vocabulary: ByteArray): ByteArray?

    @JvmStatic private external fun nativeCTCBeam(logits: FloatArray, frames: Int, vocabulary: ByteArray): ByteArray?

    /** The shared Swift CTC beam search with the character LM: (cluster id, probability) per cluster written, or null
     * (the caller keeps greedy) when the engine isn't ready or the LM file is missing. */
    fun ctcBeam(logits: Array<FloatArray>, pieces: List<String>): List<Pair<Int, Float>>? = runCatching {
        if (!isReady || logits.isEmpty() || logits.size > 1600) return null
        val flat = FloatArray(logits.size * pieces.size)
        logits.forEachIndexed { i, row -> row.copyInto(flat, i * pieces.size) }
        val out = nativeCTCBeam(flat, logits.size, JSONArray(pieces).toString().toByteArray()) ?: return null
        JSONArray(String(out)).let { all -> List(all.length()) { all.getJSONArray(it).let { t -> t.getInt(0) to t.getDouble(1).toFloat() } } }
    }.getOrNull()

    /** Shared Swift CTC beam; called on the dictation worker only when opted in. */
    fun reviewBeam(logits: Array<FloatArray>, pieces: List<String>): JSONObject? = runCatching {
        if (!isReady || logits.isEmpty()) return null
        val flat = FloatArray(logits.size * pieces.size)
        logits.forEachIndexed { i, row -> row.copyInto(flat, i * pieces.size) }
        nativeReviewBeam(flat, logits.size, JSONArray(pieces).toString().toByteArray())?.let { JSONObject(String(it)) }
    }.getOrNull()

    val main = Handler(Looper.getMainLooper())
    val background = Executors.newSingleThreadExecutor { Thread(it, "akkhara-engine") }

    private var started = false
    /** The data files are unpacked and the engine configured. */
    var isReady = false
        private set
    private val readyCallbacks = mutableListOf<() -> Unit>()

    /** Start once per process; [then] runs on the main thread when the engine can suggest. */
    fun start(context: Context, then: () -> Unit) {
        if (isReady) return then()
        readyCallbacks += then
        if (started) return
        started = true
        System.loadLibrary("c++_shared")
        System.loadLibrary("AkkharaCore")
        val app = context.applicationContext
        val data = File(app.noBackupFilesDir, "engine")
        val fd = nativeStart(data.path, app.filesDir.path)
        // Swift's main queue (DispatchQueue.main) runs when its eventfd turns readable.
        Looper.getMainLooper().queue.addOnFileDescriptorEventListener(
            ParcelFileDescriptor.fromFd(fd).fileDescriptor, MessageQueue.OnFileDescriptorEventListener.EVENT_INPUT
        ) { _, _ ->
            nativeDrainMainQueue()
            MessageQueue.OnFileDescriptorEventListener.EVENT_INPUT
        }
        background.execute {
            unpack(app, data)
            main.post {
                configure(Settings.json(app))
                isReady = true
                readyCallbacks.forEach { it() }
                readyCallbacks.clear()
            }
        }
    }

    /** Copy the dictionary and word lists out of the APK, once per install or update. */
    private fun unpack(context: Context, dir: File) {
        val stamp = File(dir, ".version")
        val version = context.packageManager.getPackageInfo(context.packageName, 0).lastUpdateTime.toString()
        if (stamp.exists() && stamp.readText() == version) return
        dir.mkdirs()
        for (name in context.assets.list("").orEmpty()) {
            if (!name.contains('.') || name == "DonationKey.txt") continue   // the donation key stays in the APK
            val target = File(dir, name)
            val partial = File(dir, "$name.part")
            context.assets.open(name).use { input -> partial.outputStream().use { input.copyTo(it) } }
            partial.renameTo(target)
        }
        stamp.writeText(version)
    }

    fun configure(settings: JSONObject) {
        call(JSONObject().put("op", "configure").put("settings", settings))
    }

    fun supersede(generation: Long) = nativeSupersede(generation)

    fun call(request: JSONObject): JSONObject {
        val reply = String(nativeCall(request.toString().toByteArray()))
        return if (reply.startsWith("{")) JSONObject(reply) else JSONObject().put("list", JSONArray(reply))
    }

    fun call(op: String, vararg fields: Pair<String, Any?>): JSONObject {
        val request = JSONObject().put("op", op)
        for ((key, value) in fields) if (value != null) request.put(key, value)
        return call(request)
    }
}

fun JSONArray.strings(): List<String> = List(length()) { getString(it) }
