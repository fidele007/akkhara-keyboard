package com.forcefidele.akkhara

/** whisper.cpp (whisper/jni.c, built by build-whisper.sh), for English and French dictation. */
object Whisper {
    init { System.loadLibrary("akkharawhisper") }

    /** A model's handle, or 0 if it couldn't be loaded. */
    external fun load(path: String): Long
    external fun free(handle: Long)
    /** UTF-8 text of `audio` (16 kHz mono) in `language`, or null if decoding failed. */
    external fun transcribe(handle: Long, audio: FloatArray, language: String, threads: Int): ByteArray?
}
