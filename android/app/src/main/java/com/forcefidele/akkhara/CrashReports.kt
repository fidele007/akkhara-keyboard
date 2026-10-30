package com.forcefidele.akkhara

import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.Context
import android.os.Build
import android.os.Process
import android.util.AtomicFile
import android.util.Log
import java.io.File
import java.io.OutputStream
import java.time.Instant
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream
import kotlin.system.exitProcess

/** Local crash details, exported only when the user chooses a destination. */
object CrashReports {
    @Volatile private var stage = "App starting"
    private const val MAX_TEXT = 64 * 1024
    private const val MAX_TRACE = 4 * 1024 * 1024

    internal fun install(context: Context) {
        val previous = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { thread, error ->
            runCatching { record(context, thread, error) }
            // Preserve Android's normal crash handling, including its crash dialog.
            if (previous != null) previous.uncaughtException(thread, error)
            else { Process.killProcess(Process.myPid()); exitProcess(10) }
        }
    }

    fun mark(context: Context, value: String) {
        stage = value
        // Android retains this small breadcrumb even for native crashes.
        if (Build.VERSION.SDK_INT >= 30) runCatching {
            context.getSystemService(ActivityManager::class.java)?.setProcessStateSummary(value.toByteArray().take(128).toByteArray())
        }
    }

    private fun lastCrash(context: Context) = AtomicFile(File(context.noBackupFilesDir, "last-crash.txt"))

    internal fun record(context: Context, thread: Thread, error: Throwable) {
        val text = header(context) + "\nCrash: ${Instant.now()}\nStage: $stage\nThread: ${thread.name}\n\n" +
            Log.getStackTraceString(error).take(MAX_TEXT)
        val file = lastCrash(context)
        val stream = file.startWrite()
        try {
            stream.write(text.toByteArray())
            file.finishWrite(stream)
        } catch (failure: Throwable) {
            file.failWrite(stream)
            throw failure
        }
    }

    fun write(context: Context, output: OutputStream) = ZipOutputStream(output).use { zip ->
        fun text(name: String, value: String) {
            zip.putNextEntry(ZipEntry(name))
            zip.write(value.toByteArray())
            zip.closeEntry()
        }
        text("device.txt", header(context))
        val saved = runCatching { lastCrash(context).openRead().bufferedReader().use { it.readText() } }.getOrNull()
        text("java-crash.txt", saved ?: "No Java crash captured yet. Reproduce the crash with this build, then export again.")
        if (Build.VERSION.SDK_INT >= 30) {
            val exits = runCatching {
                context.getSystemService(ActivityManager::class.java)
                    ?.getHistoricalProcessExitReasons(context.packageName, 0, 20).orEmpty()
                    .filter { it.reason in listOf(ApplicationExitInfo.REASON_CRASH,
                        ApplicationExitInfo.REASON_CRASH_NATIVE, ApplicationExitInfo.REASON_ANR) }.take(3)
            }
            text("system-exits.txt", exits.fold(onSuccess = { list ->
                list.joinToString("\n\n") { exit ->
                    "Time: ${Instant.ofEpochMilli(exit.timestamp)}\nProcess: ${exit.processName}\n" +
                        "Reason: ${exit.reason} (4=Java crash, 5=native crash, 6=not responding)\n" +
                        "Status: ${exit.status}\nDescription: ${exit.description}\n" +
                        "Stage: ${exit.processStateSummary?.toString(Charsets.UTF_8).orEmpty()}"
                }.ifEmpty { "Android has no retained crash records for this app." }
            }, onFailure = { "Android crash history unavailable: ${it.javaClass.simpleName}" }))
            exits.getOrDefault(emptyList()).forEachIndexed { index, exit ->
                runCatching { exit.traceInputStream }.getOrNull()?.use { input ->
                    val suffix = if (exit.reason == ApplicationExitInfo.REASON_CRASH_NATIVE) "tombstone.pb" else "trace.txt"
                    zip.putNextEntry(ZipEntry("exit-$index-$suffix"))
                    val buffer = ByteArray(8192)
                    var remaining = MAX_TRACE
                    while (remaining > 0) {
                        val count = input.read(buffer, 0, minOf(buffer.size, remaining))
                        if (count <= 0) break
                        zip.write(buffer, 0, count)
                        remaining -= count
                    }
                    zip.closeEntry()
                }
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun header(context: Context): String {
        val info = context.packageManager.getPackageInfo(context.packageName, 0)
        return "Akkhara ${info.versionName} (${info.longVersionCode})\n" +
            "Build: ${Instant.ofEpochMilli(BuildConfig.BUILD_TIMESTAMP)}\n" +
            "Device: ${Build.MANUFACTURER} ${Build.MODEL}\nAndroid: ${Build.VERSION.RELEASE} (SDK ${Build.VERSION.SDK_INT})\n"
    }
}
