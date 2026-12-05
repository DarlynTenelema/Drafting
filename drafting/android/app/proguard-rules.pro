# Flutter embedding & plugins
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.embedding.** { *; }
-keep class io.flutter.plugins.** { *; }

# Keep BuildConfig, Activity, Services and native bridge classes
-keep class com.drafting.app.BuildConfig { *; }
-keep class com.drafting.app.MainActivity { *; }
-keep class com.drafting.app.CaptureService { *; }

# Keep native methods (JNI) across all classes
-keepclasseswithmembernames,includedescriptorclasses class * {
    native <methods>;
}

# ONNX Runtime (WR-VisionNet JNI)
-keep class ai.onnxruntime.** { *; }
-dontwarn ai.onnxruntime.**

# Llamatik (llama.cpp JNI)
-keep class com.llamatik.** { *; }
-dontwarn com.llamatik.**

# Sherpa-ONNX (reflexión opcional en LocalVoiceEngine)
-keep class com.k2fsa.sherpa.onnx.** { *; }
-dontwarn com.k2fsa.sherpa.onnx.**

# Dart JNI (usado por path_provider_android y google_fonts)
-keep class com.github.dart_lang.jni.** { *; }
-dontwarn com.github.dart_lang.jni.**

# ML Kit OCR
-keep class com.google.mlkit.** { *; }
-dontwarn com.google.mlkit.**

# Gson / JSON & Reflection attributes
-keepattributes Signature
-keepattributes *Annotation*
-keepattributes EnclosingMethod
-keepattributes InnerClasses

# Google Play Core / In-App Update & Billing (el resto usa consumer rules del AAR)
-keep class com.google.android.play.core.** { *; }
-keep class com.android.billingclient.** { *; }
-keep class com.android.vending.billing.** { *; }
-keep class androidx.credentials.** { *; }
-dontwarn com.google.android.gms.**
-dontwarn com.google.android.play.core.**

# LiveKit Android SDK & WebRTC JNI
-keep class io.livekit.** { *; }
-keep class livekit.org.webrtc.** { *; }
-dontwarn io.livekit.**
-dontwarn livekit.org.webrtc.**
