# Ignore missing Play Core classes (not used, but referenced by Flutter)
-dontwarn com.google.android.play.core.splitcompat.**
-dontwarn com.google.android.play.core.splitinstall.**
-dontwarn com.google.android.play.core.tasks.**

# Ignore missing javax.xml.stream (not used on Android)
-dontwarn javax.xml.stream.**

# The FFmpeg plugin ships its JNI keep rules in its AAR.

# UniFFI/JNA resolves FFI methods and structure fields by their generated names.
# Preserve JNA runtime internals and the generated Rust FFI bridge surface.
-keep class com.sun.jna.** { *; }
-keep class com.musesapp.backend.UniffiLib { *; }
-keep class com.musesapp.backend.UniffiLib$* { *; }
-keep class com.musesapp.backend.* implements com.sun.jna.Structure$ByValue { *; }
-keep class com.musesapp.backend.* extends com.sun.jna.Structure { *; }
-keep class com.musesapp.backend.* implements com.sun.jna.Callback { *; }
# JNA's desktop AWT helpers are unavailable and unused on Android.
# https://github.com/java-native-access/jna/blob/master/www/FrequentlyAskedQuestions.md#jna-on-android
-dontwarn java.awt.Component
-dontwarn java.awt.GraphicsEnvironment
-dontwarn java.awt.HeadlessException
-dontwarn java.awt.Window

-keepclasseswithmembernames class * {
    native <methods>;
}

# Kotlin coroutines - expanded rules
-keepnames class kotlinx.coroutines.internal.MainDispatcherFactory {}
-keepnames class kotlinx.coroutines.CoroutineExceptionHandler {}
-keepclassmembers class kotlinx.coroutines.** {
    volatile <fields>;
}
-keepclassmembernames class kotlinx.** {
    volatile <fields>;
}
-dontwarn kotlinx.coroutines.**

# Runtime annotations used by serializers and generated bindings.
-keepattributes RuntimeVisibleAnnotations,AnnotationDefault
-dontwarn kotlin.**

# Android instantiates these components from the manifest. Preserve only their
# names and constructors; normal reachability can now shrink/optimize helpers,
# coroutine state machines, and unused members in the rest of the app package.
-keep,allowoptimization class com.musesapp.muses.MainActivity {
    public <init>();
}
-keep,allowoptimization class com.musesapp.muses.DownloadService {
    public <init>();
}
-keep,allowoptimization class com.musesapp.muses.DownloadQueueWidgetProvider {
    public <init>();
}

# Flutter's fragment builders instantiate this class through reflection.
-keep,allowoptimization class com.musesapp.muses.MainActivity$ImpellerAwareFlutterFragment {
    public <init>();
}

-keepattributes SourceFile,LineNumberTable
-keepattributes Signature
-keepattributes Exceptions
-keepattributes InnerClasses
-keepattributes EnclosingMethod

# Flutter invokes the generated registrant by name. Individual plugins are
# referenced by this class and retain their own consumer rules.
-keep class io.flutter.plugins.GeneratedPluginRegistrant { *; }

# The Media3 FFmpeg JNI registers these classes and looks up growOutputBuffer.
-keep,includedescriptorclasses class androidx.media3.decoder.ffmpeg.FfmpegAudioDecoder { *; }
-keep class androidx.media3.decoder.ffmpeg.FfmpegLibrary { *; }

# NewPipeExtractor uses Rhino to evaluate YouTube's JavaScript player code (reused from Podcasty).
-keep class org.mozilla.javascript.** { *; }
-keep class org.mozilla.classfile.ClassFileWriter
-dontwarn org.mozilla.javascript.tools.**
-dontwarn org.schabi.newpipe.extractor.**
-dontwarn java.beans.**
-dontwarn javax.script.**
-dontwarn jdk.dynalink.**

# Room and WorkManager instantiate these classes by reflection in release builds.
-keep class androidx.work.impl.WorkDatabase_Impl { *; }
-keep class com.musesapp.muses.updates.UpdateWorker { *; }
