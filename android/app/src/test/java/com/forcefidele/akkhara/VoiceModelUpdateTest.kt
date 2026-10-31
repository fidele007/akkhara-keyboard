package com.forcefidele.akkhara

import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class VoiceModelUpdateTest {
    @Test fun versionAndArtifactDetermineUpdates() {
        val old = Dictation.Latest("model-v1.zip.bin", 1, 100, "abc")
        assertFalse(old.newerThan(old))
        assertTrue(old.copy(version = 2).newerThan(old))
        assertTrue(old.copy(name = "fixed-v1.zip.bin").newerThan(old))
        assertFalse(old.copy(version = 0).newerThan(old))
        assertEquals(old, Dictation.Latest.parse(old.json()))
    }
}
