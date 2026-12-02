# ONNX Runtime's native code builds its Java objects (TensorInfo, OnnxTensor…) by name.
-keep class ai.onnxruntime.** { *; }
# Dictation.kt calls these by name from whisper/jni.c.
-keep class com.forcefidele.akkhara.Whisper { *; }
