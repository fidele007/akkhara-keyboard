package com.forcefidele.akkhara

import android.app.Application
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.zip.ZipInputStream

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [28, 36], application = Application::class)
class CrashReportsTest {
    @Test
    fun uncaughtErrorIsRecordedAndStillPassedToAndroidHandler() {
        val context = RuntimeEnvironment.getApplication()
        val original = Thread.getDefaultUncaughtExceptionHandler()
        val error = IllegalStateException("Dismiss test", IllegalArgumentException("Cause"))
        var delegated: Throwable? = null
        try {
            Thread.setDefaultUncaughtExceptionHandler { _, failure -> delegated = failure }
            CrashReports.install(context)
            CrashReports.mark(context, "Keyboard: finishing input view (framework)")
            Thread.getDefaultUncaughtExceptionHandler()!!.uncaughtException(Thread.currentThread(), error)
            assertSame(error, delegated)
            val entries = export()
            val report = entries.getValue("java-crash.txt")
            assertTrue(report.contains("Dismiss test"))
            assertTrue(report.contains("Caused by: java.lang.IllegalArgumentException: Cause"))
            assertTrue(report.contains("Keyboard: finishing input view (framework)"))
            assertTrue(report.contains("Build:"))
        } finally {
            Thread.setDefaultUncaughtExceptionHandler(original)
        }
    }

    @Test
    fun exportWithoutCrashIsValidAndDoesNotIncludeOtherAppFiles() {
        val context = RuntimeEnvironment.getApplication()
        File(context.filesDir, "learned-words.json").writeText("private words")
        val entries = export()
        assertTrue(entries.getValue("java-crash.txt").contains("No Java crash captured"))
        assertTrue(entries.getValue("device.txt").contains("Android:"))
        assertFalse(entries.values.any { it.contains("private words") })
    }

    private fun export(): Map<String, String> {
        val output = ByteArrayOutputStream()
        CrashReports.write(RuntimeEnvironment.getApplication(), output)
        return buildMap {
            ZipInputStream(output.toByteArray().inputStream()).use { zip ->
                while (true) {
                    val entry = zip.nextEntry ?: break
                    put(entry.name, zip.readBytes().toString(Charsets.UTF_8))
                }
            }
        }
    }
}
