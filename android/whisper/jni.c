#include <jni.h>
#include <stdlib.h>
#include <string.h>
#include "whisper.h"

JNIEXPORT jlong JNICALL Java_com_forcefidele_akkhara_Whisper_load(JNIEnv *env, jobject self, jstring path) {
    const char *file = (*env)->GetStringUTFChars(env, path, NULL);
    struct whisper_context_params params = whisper_context_default_params();
    params.use_gpu = false;
    struct whisper_context *ctx = whisper_init_from_file_with_params(file, params);
    (*env)->ReleaseStringUTFChars(env, path, file);
    return (jlong)(intptr_t)ctx;
}

JNIEXPORT void JNICALL Java_com_forcefidele_akkhara_Whisper_free(JNIEnv *env, jobject self, jlong ctx) {
    whisper_free((struct whisper_context *)(intptr_t)ctx);
}

/* The text as UTF-8 bytes (JNI strings can't carry every character), or null if decoding failed. */
JNIEXPORT jbyteArray JNICALL Java_com_forcefidele_akkhara_Whisper_transcribe(
        JNIEnv *env, jobject self, jlong handle, jfloatArray audio, jstring language, jint threads) {
    struct whisper_context *ctx = (struct whisper_context *)(intptr_t)handle;
    /* The same call as iOS's WhisperContext: greedy, no fallback, no timestamps. */
    struct whisper_full_params params = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
    const char *lang = (*env)->GetStringUTFChars(env, language, NULL);
    params.language = lang;
    params.n_threads = threads;
    params.no_timestamps = true;
    params.temperature_inc = 0;
    params.print_progress = params.print_realtime = params.print_timestamps = params.print_special = false;
    jsize n = (*env)->GetArrayLength(env, audio);
    jfloat *samples = (*env)->GetFloatArrayElements(env, audio, NULL);
    int failed = whisper_full(ctx, params, samples, n);
    (*env)->ReleaseFloatArrayElements(env, audio, samples, JNI_ABORT);
    (*env)->ReleaseStringUTFChars(env, language, lang);
    if (failed) return NULL;
    size_t length = 0;
    int segments = whisper_full_n_segments(ctx);
    for (int i = 0; i < segments; i++) length += strlen(whisper_full_get_segment_text(ctx, i));
    jbyteArray out = (*env)->NewByteArray(env, (jsize)length);
    jsize at = 0;
    for (int i = 0; i < segments; i++) {
        const char *text = whisper_full_get_segment_text(ctx, i);
        jsize size = (jsize)strlen(text);
        (*env)->SetByteArrayRegion(env, out, at, size, (const jbyte *)text);
        at += size;
    }
    return out;
}
