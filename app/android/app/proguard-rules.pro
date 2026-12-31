# PaddleOCR (ONNX Runtime + OpenCV + paddle_ocr_native) keep rules
-dontwarn ai.onnxruntime.**
-dontwarn org.opencv.**
-dontwarn com.flespark.paddle_ocr_native.**

-keep class ai.onnxruntime.** { *; }
-keep class org.opencv.** { *; }
-keep class com.flespark.paddle_ocr_native.** { *; }
-keep class com.baidu.paddle.** { *; }
