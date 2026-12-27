//
//  JNI.swift
//  AkkharaCore (Android)
//
//  The native methods of com.forcefidele.akkhara.Engine. Requests and
//  replies cross as UTF-8 JSON in byte arrays: JNI's own strings are
//  "modified UTF-8", which mangles emoji.
//

import CJNI
import Foundation

@_silgen_name("_dispatch_get_main_queue_handle_4CF")
private func dispatchMainQueueHandle() -> Int32

@_silgen_name("_dispatch_main_queue_callback_4CF")
private func dispatchMainQueueDrain(_ message: UnsafeMutableRawPointer?)

private func string(_ env: UnsafeMutablePointer<JNIEnv?>, _ value: jstring) -> String {
    let jni = env.pointee!.pointee
    guard let chars = jni.GetStringUTFChars(env, value, nil) else { return "" }
    defer { jni.ReleaseStringUTFChars(env, value, chars) }
    return String(cString: chars)
}

/// Point the engine at its unpacked data files (`dataDir`) and the app's
/// private storage (`filesDir`), where Foundation keeps learned words and
/// defaults. Returns the file descriptor that turns readable when the
/// Swift main queue has work, for the main Looper to watch.
@_cdecl("Java_com_forcefidele_akkhara_Engine_nativeStart")
public func nativeStart(_ env: UnsafeMutablePointer<JNIEnv?>, _ cls: jclass,
                        _ dataDir: jstring, _ filesDir: jstring) -> jint {
    let files = string(env, filesDir)
    // Foundation finds Application Support and defaults from these.
    setenv("HOME", files, 1)
    setenv("XDG_DATA_HOME", files + "/data", 1)
    setenv("XDG_CONFIG_HOME", files + "/config", 1)
    EngineResources.directory = URL(fileURLWithPath: string(env, dataDir))
    mainQueueHandle = dispatchMainQueueHandle()
    return mainQueueHandle
}

private var mainQueueHandle: Int32 = -1

/// Float logits cross directly rather than as a large JSON array. The bounded
/// evidence reply contains text, token peaks and acoustic scores, never audio.
@_cdecl("Java_com_forcefidele_akkhara_Engine_nativeReviewBeam")
public func nativeReviewBeam(_ env: UnsafeMutablePointer<JNIEnv?>, _ cls: jclass,
                             _ logits: jfloatArray, _ frames: jint, _ vocabulary: jbyteArray) -> jbyteArray? {
    let jni = env.pointee!.pointee
    let count = Int(jni.GetArrayLength(env, logits)), bytes = Int(jni.GetArrayLength(env, vocabulary))
    guard frames > 0, frames <= 1600, count > 0, count <= 16_000_000, bytes <= 1_000_000 else { return nil }
    var raw = [UInt8](repeating: 0, count: bytes)
    raw.withUnsafeMutableBufferPointer { buffer in
        buffer.baseAddress!.withMemoryRebound(to: jbyte.self, capacity: bytes) { jni.GetByteArrayRegion(env, vocabulary, 0, jsize(bytes), $0) }
    }
    guard let pieces = try? JSONDecoder().decode([String].self, from: Data(raw)) else { return nil }
    var values = [Float](repeating: 0, count: count)
    values.withUnsafeMutableBufferPointer { jni.GetFloatArrayRegion(env, logits, 0, jsize(count), $0.baseAddress!) }
    guard let evidence = DictationReviewBeam.decode(values, frames: Int(frames), pieces: pieces),
          let data = try? JSONEncoder().encode(evidence),
          let output = jni.NewByteArray(env, jsize(data.count)) else { return nil }
    [UInt8](data).withUnsafeBufferPointer { buffer in
        buffer.baseAddress!.withMemoryRebound(to: jbyte.self, capacity: data.count) { jni.SetByteArrayRegion(env, output, 0, jsize(data.count), $0) }
    }
    return output
}

/// CTC prefix beam search with the character LM, the same decoder iOS runs (CTCLanguageModel.swift). Returns
/// tokens and optional emission times as JSON, or nil for Kotlin's greedy fallback.
@_cdecl("Java_com_forcefidele_akkhara_Engine_nativeCTCBeam")
public func nativeCTCBeam(_ env: UnsafeMutablePointer<JNIEnv?>, _ cls: jclass,
                          _ logits: jfloatArray, _ frames: jint, _ vocabulary: jbyteArray) -> jbyteArray? {
    let jni = env.pointee!.pointee
    let count = Int(jni.GetArrayLength(env, logits)), bytes = Int(jni.GetArrayLength(env, vocabulary))
    guard frames > 0, frames <= 1600, count > 0, count <= 16_000_000, bytes <= 1_000_000, let lm = CTCCharLM.shared else { return nil }
    var raw = [UInt8](repeating: 0, count: bytes)
    raw.withUnsafeMutableBufferPointer { buffer in
        buffer.baseAddress!.withMemoryRebound(to: jbyte.self, capacity: bytes) { jni.GetByteArrayRegion(env, vocabulary, 0, jsize(bytes), $0) }
    }
    guard let pieces = try? JSONDecoder().decode([String].self, from: Data(raw)) else { return nil }
    var values = [Float](repeating: 0, count: count)
    values.withUnsafeMutableBufferPointer { jni.GetFloatArrayRegion(env, logits, 0, jsize(count), $0.baseAddress!) }
    let allowed = pieces.enumerated().map { i, s in
        i == 0 || (!s.hasPrefix("<") && !s.unicodeScalars.contains { $0.isASCII && CharacterSet.letters.contains($0) })
    }
    guard let tokens = values.withUnsafeBufferPointer({ CTCLMBeam.decode($0, frames: Int(frames), allowed: allowed, pieces: pieces, lm: lm) }) else { return nil }
    let times = values.withUnsafeBufferPointer {
        DictationTiming.milliseconds(tokens.map(\.id), pieces: pieces, logits: $0, frames: Int(frames))
    }
    let result: [String: Any] = ["tokens": tokens.map { [$0.id, Double($0.p)] }, "emissionMs": times]
    guard let data = try? JSONSerialization.data(withJSONObject: result),
          let output = jni.NewByteArray(env, jsize(data.count)) else { return nil }
    [UInt8](data).withUnsafeBufferPointer { buffer in
        buffer.baseAddress!.withMemoryRebound(to: jbyte.self, capacity: data.count) { jni.SetByteArrayRegion(env, output, 0, jsize(data.count), $0) }
    }
    return output
}

/// Run what the main queue holds; called on Android's main thread.
@_cdecl("Java_com_forcefidele_akkhara_Engine_nativeDrainMainQueue")
public func nativeDrainMainQueue(_ env: UnsafeMutablePointer<JNIEnv?>, _ cls: jclass) {
    // The drain leaves the eventfd readable; reset it (libdispatch makes it
    // non-blocking) or the Looper calls back forever.
    var count: UInt64 = 0
    _ = read(mainQueueHandle, &count, 8)
    dispatchMainQueueDrain(nil)
}

@_cdecl("Java_com_forcefidele_akkhara_Engine_nativeSupersede")
public func nativeSupersede(_ env: UnsafeMutablePointer<JNIEnv?>, _ cls: jclass, _ generation: jlong) {
    Engine.supersede(by: Int64(generation))
}

@_cdecl("Java_com_forcefidele_akkhara_Engine_nativeCall")
public func nativeCall(_ env: UnsafeMutablePointer<JNIEnv?>, _ cls: jclass, _ request: jbyteArray) -> jbyteArray? {
    let jni = env.pointee!.pointee
    let count = Int(jni.GetArrayLength(env, request))
    var bytes = [UInt8](repeating: 0, count: count)
    bytes.withUnsafeMutableBufferPointer { buffer in
        buffer.baseAddress!.withMemoryRebound(to: jbyte.self, capacity: count) {
            jni.GetByteArrayRegion(env, request, 0, jsize(count), $0)
        }
    }
    let reply = [UInt8](Engine.handle(Data(bytes)))
    guard let out = jni.NewByteArray(env, jsize(reply.count)) else { return nil }
    reply.withUnsafeBufferPointer { buffer in
        buffer.baseAddress!.withMemoryRebound(to: jbyte.self, capacity: reply.count) {
            jni.SetByteArrayRegion(env, out, 0, jsize(reply.count), $0)
        }
    }
    return out
}
