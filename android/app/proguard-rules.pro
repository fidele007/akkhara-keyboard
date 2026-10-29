# ONNX Runtime's native code builds its Java objects (TensorInfo, OnnxTensor…) by name.
-keep class ai.onnxruntime.** { *; }
