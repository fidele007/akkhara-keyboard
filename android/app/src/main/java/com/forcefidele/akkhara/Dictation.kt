package com.forcefidele.akkhara

import ai.onnxruntime.OnnxTensor
import ai.onnxruntime.OrtEnvironment
import ai.onnxruntime.OrtSession
import android.annotation.SuppressLint
import android.content.Context
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import org.json.JSONObject
import kotlin.concurrent.thread
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.nio.FloatBuffer
import java.security.DigestInputStream
import java.security.MessageDigest
import java.util.concurrent.Executors
import java.util.zip.ZipInputStream
import kotlin.math.exp
import kotlin.math.sqrt

/**
 * Khmer dictation on Android: the model iOS runs through Core ML
 * (Darayut/Omnilingual-ASR-Khm, a 300M CTC model over Khmer letter clusters),
 * here as 8-bit ONNX (akkhara-asr tools/khmer_asr/export_onnx.py) run by
 * ONNX Runtime on the CPU. Downloaded once from the same Worker as iOS's, on
 * its "onnx" track (latest-onnx.json): a zip of model.onnx and vocab.json (named .zip.bin, as the Worker takes only .bin).
 */
object Dictation {
    private const val MODELS = "https://khmer-voice.forcefidele.workers.dev/models/"
    /** English and French: one multilingual Whisper, the file iOS runs, on its own track. */
    private val whisperFallback = Latest("ggml-whisper-turbo-q5_0-v1.bin", 1, 574_041_195,
        "394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2")
    /** What to fetch when the manifest can't be read. */
    private val khmerFallback = Latest("omni-khm-onnx-int8-v1.zip.bin", 1, 378_992_469,
        "9380279922ebf7d5af56ac13e9bd8e950cb65f17483ac61bd7918ef5567ed827")
    const val RATE = 16_000
    private const val MAX_SAMPLES = 30 * RATE
    private const val MIN_SAMPLES = RATE / 2

    data class Latest(val name: String, val version: Int, val size: Long, val sha256: String) {
        fun newerThan(installed: Latest) = version > installed.version ||
            (version == installed.version && name != installed.name)
        fun json() = JSONObject().put("name", name).put("version", version).put("size", size).put("sha256", sha256)
        companion object {
            fun parse(json: JSONObject) = Latest(json.getString("name"), json.getInt("version"),
                json.getLong("size"), json.optString("sha256")).also { require(it.size > 0) }
        }
    }

    /** "km", "en" or "fr", as last picked in the app or on the keyboard. Not mixed. */
    var language by mutableStateOf("km")
        private set
    val isKhmer get() = language == "km"
    private val fallback get() = if (isKhmer) khmerFallback else whisperFallback
    private val manifest get() = if (isKhmer) "latest-onnx.json" else "latest-whisper.json"
    fun languageName(code: String) = if (code == "km") "ខ្មែរ" else if (code == "fr") "Français" else "English"

    fun loadLanguage(context: Context) {
        language = Settings.prefs(context).getString(Settings.DICTATION_LANGUAGE, "km") ?: "km"
    }

    fun setLanguage(context: Context, code: String) {
        if (progress != null) return
        val sameModel = (code == "km") == isKhmer
        language = code
        Settings.prefs(context).edit().putString(Settings.DICTATION_LANGUAGE, code).apply()
        if (!sameModel) {
            availableModel = fallback
            checked = false
            error = null
            worker.execute { unload() }
            installs++
        }
    }

    /** The languages whose model is on the phone. */
    fun languages(context: Context): List<String> =
        (if (installed(context, true) != null) listOf("km") else emptyList()) +
            (if (installed(context, false) != null) listOf("en", "fr") else emptyList())

    var checking by mutableStateOf(false)
        private set
    var checked by mutableStateOf(false)
        private set

    fun installedInfo(context: Context): Latest? {
        val dir = installed(context) ?: return null
        return runCatching { Latest.parse(JSONObject(File(dir, "model-info.json").readText())) }.getOrNull()
            // The first Android release predates metadata and shipped this exact model.
            ?: khmerFallback.takeIf { dir.name == modelFolder(it) }
    }

    fun updateAvailable(context: Context): Boolean = installedInfo(context)?.let { availableModel.newerThan(it) } ?: false
    private fun modelFolder(model: Latest) = model.name.removeSuffix(".bin").removeSuffix(".zip")



    /** Model metadata shown before downloading; use the bundled model if offline. */
    var availableModel by mutableStateOf(khmerFallback)
        private set

    /** Download progress, 0..1, while downloading; null otherwise. Compose redraws as it moves. */
    var progress by mutableStateOf<Float?>(null)
    var error by mutableStateOf<String?>(null)
    /** Bumped when a model is installed or removed, so screens that show it look again. */
    var installs by mutableStateOf(0)

    private val worker = Executors.newSingleThreadExecutor { Thread(it, "akkhara-dictation") }
    private var session: OrtSession? = null
    private var whisper = 0L
    private var clusters: List<String> = emptyList()
    private var allowed: BooleanArray = BooleanArray(0)

    private fun root(context: Context, khmer: Boolean = isKhmer) =
        File(context.applicationContext.noBackupFilesDir, if (khmer) "dictation" else "dictation-whisper")

    /** The installed model's folder, if there is one. */
    fun installed(context: Context, khmer: Boolean = isKhmer): File? =
        root(context, khmer).listFiles()?.firstOrNull { !it.name.startsWith(".") &&
            if (khmer) File(it, "model.onnx").isFile && File(it, "vocab.json").isFile else File(it, "model.bin").isFile }

    fun installedSize(context: Context) = installed(context)?.walkTopDown()?.filter { it.isFile }?.sumOf { it.length() } ?: 0L

    fun refreshModelInfo() {
        if (checking) return
        checking = true
        worker.execute {
            try { availableModel = fetchLatest(); checked = true; error = null }
            catch (e: Exception) { checked = false; error = t("Couldn’t check for updates. Try again.") }
            finally { checking = false }
        }
    }

    private fun fetchLatest(): Latest {
        val connection = URL(MODELS + manifest).openConnection() as HttpURLConnection
        connection.connectTimeout = 20_000
        connection.readTimeout = 30_000
        try {
            val json = connection.inputStream.bufferedReader().use { JSONObject(it.readText()) }
            return Latest.parse(json)
        } finally {
            connection.disconnect()
        }
    }

    /** A download being stopped: its waits end at once and its connection closes. */
    private class Cancellation {
        private val latch = java.util.concurrent.CountDownLatch(1)
        @Volatile var connection: HttpURLConnection? = null
        val isCancelled get() = latch.count == 0L
        fun cancel() {
            latch.countDown()
            // Closing a socket is network work, which the main thread may not do.
            connection?.let { thread(name = "cancel-download") { it.disconnect() } }
        }
        fun check() { if (isCancelled) throw java.util.concurrent.CancellationException() }
        fun sleep(ms: Long) { latch.await(ms, java.util.concurrent.TimeUnit.MILLISECONDS); check() }
    }
    private var cancellation = Cancellation()

    /** Stop the download. What arrived stays, so the next one carries on from there. */
    fun cancelDownload() = cancellation.cancel()

    /** Fetch the newest model, resuming if the connection drops, check its SHA-256 and unzip it. */
    fun download(context: Context) {
        if (progress != null) return
        progress = 0f
        error = null
        val khmer = isKhmer
        val cancel = Cancellation().also { cancellation = it }
        worker.execute {
            val dir = root(context, khmer)
            val partial = File(dir, ".download")
            try {
                val latest = runCatching { fetchLatest() }.getOrDefault(availableModel).also { availableModel = it }
                // Into a file that a dropped connection resumes (HTTP Range), then checked and unzipped,
                // as iOS does, so a flaky connection doesn't restart a large download.
                dir.mkdirs()
                val file = File(dir, ".${latest.name}")
                var attempts = 0
                // A part from another version of the file starts over.
                if (file.length() > latest.size) file.delete()
                while (file.length() < latest.size) {
                    cancel.check()
                    try {
                        val connection = URL(MODELS + latest.name).openConnection() as HttpURLConnection
                        cancel.connection = connection
                        connection.connectTimeout = 20_000
                        connection.readTimeout = 30_000
                        if (file.length() > 0) connection.setRequestProperty("Range", "bytes=${file.length()}-")
                        // A server that ignores Range sends the whole file again.
                        val append = connection.responseCode == HttpURLConnection.HTTP_PARTIAL
                        try {
                            connection.inputStream.use { input ->
                                java.io.FileOutputStream(file, append).use { out ->
                                    val buffer = ByteArray(256 * 1024)
                                    var done = if (append) file.length() else 0L
                                    while (true) {
                                        val n = input.read(buffer)
                                        if (n < 0) break
                                        cancel.check()
                                        out.write(buffer, 0, n)
                                        done += n
                                        progress = (done.toFloat() / latest.size).coerceIn(0f, 1f)
                                    }
                                }
                            }
                            if (file.length() < latest.size) throw java.io.EOFException("The download ended early; try again.")
                        } finally {
                            connection.disconnect()
                        }
                    } catch (e: java.io.IOException) {
                        cancel.check() // closing the connection lands here
                        if (++attempts > 8) throw e
                        cancel.sleep(2_000L * attempts)
                    }
                }
                val digest = MessageDigest.getInstance("SHA-256")
                DigestInputStream(file.inputStream(), digest).use { stream ->
                    val rest = ByteArray(256 * 1024)
                    while (stream.read(rest) >= 0) Unit
                }
                val sha = digest.digest().joinToString("") { "%02x".format(it) }
                if (latest.sha256.isNotEmpty() && sha != latest.sha256) {
                    file.delete()
                    error(t("The download was corrupted; try again."))
                }
                partial.deleteRecursively(); partial.mkdirs()
                if (!khmer) check(file.renameTo(File(partial, "model.bin"))) else {
                    ZipInputStream(file.inputStream().buffered()).use { zip ->
                        generateSequence { zip.nextEntry }.filter { !it.isDirectory && !it.name.contains("..") }.forEach { entry ->
                            File(partial, File(entry.name).name).outputStream().use { zip.copyTo(it) }
                        }
                    }
                    check(File(partial, "model.onnx").isFile && File(partial, "vocab.json").isFile) {
                        "The voice model is incomplete; try again."
                    }
                }
                File(partial, "model-info.json").writeText(latest.json().toString())
                file.delete()
                // Older models make way for the new one.
                dir.listFiles()?.filter { it != partial && !it.name.startsWith(".") }?.forEach { it.deleteRecursively() }
                check(partial.renameTo(File(dir, modelFolder(latest))))
                unload()
                installs++
            } catch (e: Exception) {
                // The downloaded part stays, so trying again picks up where this stopped.
                partial.deleteRecursively()
                if (e !is java.util.concurrent.CancellationException) error = e.message ?: e.toString()
            } finally {
                progress = null
            }
        }
    }

    fun delete(context: Context) = worker.execute {
        unload()
        root(context).deleteRecursively()
        installs++
    }

    private fun unload() {
        session?.close()
        session = null
        if (whisper != 0L) Whisper.free(whisper)
        whisper = 0L
    }

    /** Prepare the model while the user speaks. Transcription reports any model-loading error. */
    fun preload(context: Context) = worker.execute {
        runCatching { if (isKhmer) load(context) else loadWhisper(context) }
    }

    private fun loadWhisper(context: Context): Long {
        if (whisper == 0L) installed(context, false)?.let { whisper = Whisper.load(File(it, "model.bin").path) }
        return whisper
    }

    private fun whisperTranscript(context: Context, samples: FloatArray, language: String): Transcript {
        val model = loadWhisper(context)
        if (model == 0L) error(t("Couldn't load the voice model. Try downloading it again."))
        // ponytail: CPU only; the big cores, at most six. Time it on real phones.
        val threads = (Runtime.getRuntime().availableProcessors() - 2).coerceIn(1, 6)
        val text = Whisper.transcribe(model, samples, language, threads) ?: error(t("Couldn’t transcribe. Try again."))
        return Transcript(String(text, Charsets.UTF_8).trim())   // no unsure spots: the review reads Khmer
    }

    private fun load(context: Context): OrtSession? {
        session?.let { return it }
        val dir = installed(context) ?: return null
        val vocab = JSONObject(File(dir, "vocab.json").readText())
        val list = MutableList(vocab.length()) { "" }
        vocab.keys().forEach { key -> vocab.getInt(key).takeIf { it < list.size }?.let { list[it] = key } }
        clusters = list
        // Clusters with Latin letters are never written: dictation is Khmer (OmniContext).
        allowed = BooleanArray(list.size) { i ->
            i == 0 || (!list[i].startsWith("<") && list[i].none { it.code < 128 && it.isLetter() })
        }
        // Half the cores at most: on all of them the keyboard's own thread starved and Android called it frozen.
        val threads = (Runtime.getRuntime().availableProcessors() / 2).coerceIn(1, 4)
        val options = OrtSession.SessionOptions().apply { setIntraOpNumThreads(threads); setInterOpNumThreads(1) }
        // No usage telemetry: what's said stays on the device (the manifest also drops its starter).
        OrtEnvironment.getEnvironment().setTelemetry(false)
        return OrtEnvironment.getEnvironment().createSession(File(dir, "model.onnx").path, options).also { session = it }
    }

    /** The Khmer in `samples` (16 kHz mono), on the dictation thread; "" if there's no model. */
    fun transcribe(context: Context, samples: FloatArray, onError: (String) -> Unit = {}, then: (Transcript) -> Unit) = worker.execute {
        val code = language
        val heard = runCatching {
            val raw = if (code == "km") transcribeNow(context, samples) else whisperTranscript(context, samples, code)
            raw.cleaned(samples)
        }.onFailure { e ->
            Engine.main.post { onError(e.message ?: t("Couldn’t transcribe. Try again.")) }
        }.getOrDefault(Transcript())
        Engine.main.post { then(heard) }
    }

    /** Characters the model gave less than this probability are marked unsure, as on iOS. */
    private const val UNSURE_BELOW = 0.5f

    /** The clusters' text with spaces collapsed, and the clusters under [UNSURE_BELOW] marked unsure. */
    fun transcript(tokens: List<Pair<String, Float>>): Transcript {
        val text = StringBuilder()
        val unsure = ArrayList<Transcript.Spot>()
        for ((cluster, p) in tokens) {
            if (cluster == " ") {
                if (text.isNotEmpty() && text.last() != ' ') text.append(' ')
                continue
            }
            if (p < UNSURE_BELOW) unsure += Transcript.Spot(text.length, cluster.length)
            text.append(cluster)
        }
        if (text.endsWith(" ")) text.setLength(text.length - 1)
        return Transcript(text.toString(), unsure)
    }

    private fun transcribeNow(context: Context, samples: FloatArray): Transcript {
        val session = load(context) ?: return Transcript()
        val out = ArrayList<Pair<String, Float>>()
        val evidence = ArrayList<JSONObject>()
        var emissionMs = emptyList<Int>()
        // ponytail: audio past 30 s is cut into 30 s pieces, which can split a word, as on iOS.
        for (start in samples.indices step MAX_SAMPLES) {
            var piece = samples.copyOfRange(start, minOf(start + MAX_SAMPLES, samples.size))
            if (piece.size < MIN_SAMPLES) piece = piece.copyOf(MIN_SAMPLES)
            val env = OrtEnvironment.getEnvironment()
            OnnxTensor.createTensor(env, FloatBuffer.wrap(piece), longArrayOf(1, piece.size.toLong())).use { input ->
                session.run(mapOf("audio" to input)).use { result ->
                    @Suppress("UNCHECKED_CAST")
                    val logits = (result[0].value as Array<Array<FloatArray>>)[0]
                    if (samples.size <= MAX_SAMPLES && Settings.flag(context, Settings.EXPERIMENTAL_DICTATION_SUGGESTIONS)) {
                        Engine.reviewBeam(logits, clusters.toList())?.let { evidence += it }
                    }
                    val beam = Engine.ctcBeam(logits, clusters)
                    if (beam != null && samples.size <= MAX_SAMPLES) emissionMs = beam.emissionMs
                    out += beam?.tokens?.map { clusters[it.first] to it.second } ?: greedy(logits)
                }
            }
        }
        val result = transcript(out)
        return result.copy(emissionMs = emissionMs, reviewEvidence = evidence.filter { it.optString("text") == result.text })
    }

    /** CTC best path over the allowed clusters: repeats merged, blanks (id 0) dropped, each cluster with
     * its highest probability over the frames that wrote it. */
    private fun greedy(logits: Array<FloatArray>): List<Pair<String, Float>> {
        val out = ArrayList<Pair<String, Float>>()
        var previous = -1
        for (frame in logits) {
            var best = 0
            var top = Float.NEGATIVE_INFINITY
            var peak = Float.NEGATIVE_INFINITY
            for (i in frame.indices) {
                if (frame[i] > peak) peak = frame[i]
                if (allowed.getOrElse(i) { false } && frame[i] > top) { top = frame[i]; best = i }
            }
            if (best != 0 && !clusters[best].startsWith("<")) {
                var sum = 0f
                for (v in frame) sum += exp(v - peak)
                val p = exp(top - peak) / sum
                if (best == previous && out.isNotEmpty()) out[out.lastIndex] = out.last().first to maxOf(out.last().second, p)
                else out += clusters[best] to p
            }
            previous = best
        }
        return out
    }

    /** The microphone, 16 kHz mono, while dictating: samples so far and the voice's level for the meter. */
    class Recorder(private val context: Context, private val onLevel: (Float) -> Unit) {
        private val samples = ArrayList<Float>(RATE * 10)
        @Volatile private var running = false
        private var thread: Thread? = null

        @SuppressLint("MissingPermission")
        fun start(): Boolean {
            // Debug builds dictate files/dictation-test.wav (16 kHz mono 16-bit) in place of the microphone, as
            // iOS's -dictationFile does, so a test device without a microphone hears known speech.
            val test = File(context.filesDir, "dictation-test.wav")
            if (context.applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE != 0 && test.exists()) {
                val bytes = test.readBytes()
                val pcm = java.nio.ByteBuffer.wrap(bytes, 44, bytes.size - 44).order(java.nio.ByteOrder.LITTLE_ENDIAN).asShortBuffer()
                synchronized(samples) { while (pcm.hasRemaining()) samples += pcm.get() / 32768f }
                onLevel(0.05f)
                return true
            }
            val size = maxOf(AudioRecord.getMinBufferSize(RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_FLOAT), RATE / 5 * 4)
            val record = runCatching {
                AudioRecord(MediaRecorder.AudioSource.VOICE_RECOGNITION, RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_FLOAT, size)
            }.getOrNull()?.takeIf { it.state == AudioRecord.STATE_INITIALIZED } ?: return false
            running = true
            record.startRecording()
            thread = Thread {
                val buffer = FloatArray(RATE / 10)
                while (running) {
                    val n = record.read(buffer, 0, buffer.size, AudioRecord.READ_BLOCKING)
                    if (n <= 0) continue
                    var energy = 0f
                    synchronized(samples) { for (i in 0 until n) { samples += buffer[i]; energy += buffer[i] * buffer[i] } }
                    val level = sqrt(energy / n)
                    Engine.main.post { onLevel(level) }
                }
                record.stop()
                record.release()
            }.apply { start() }
            return true
        }

        /** The samples from `from` on. */
        fun snapshot(from: Int = 0): FloatArray = synchronized(samples) { FloatArray(maxOf(samples.size - from, 0)) { samples[from + it] } }

        fun stop(): FloatArray {
            running = false
            thread?.join(500)
            return snapshot()
        }
    }

    /** Smooths the meter: a level in 0..1 from the recent RMS. */
    fun meter(rms: Float) = (1 - exp(-rms * 25)).coerceIn(0f, 1f)
}

/** Decoded text, and the characters in it (UTF-16 offsets) the model was unsure of. */
data class Transcript(val text: String = "", val unsure: List<Spot> = emptyList(), val reviewEvidence: List<JSONObject> = emptyList(),
                      val emissionMs: List<Int> = emptyList()) {
    data class Spot(val location: Int, val length: Int)

    /** This text, then [next] after a space. */
    operator fun plus(next: Transcript): Transcript = when {
        next.text.isEmpty() -> this
        text.isEmpty() -> next
        else -> Transcript("$text ${next.text}", unsure + next.unsure.map { Spot(it.location + text.length + 1, it.length) },
            reviewEvidence + next.reviewEvidence.map { JSONObject(it.toString()).put("start", it.optInt("start") + text.length + 1) })
    }
}
