# Release 包会跑 R8：一旦压缩/重命名把插件类弄掉，
# Flutter 那套"按名字反射找 GeneratedPluginRegistrant、再一个个 new 出来"的注册
# 就会静默失败（异常被它吞掉只写日志），表现是**所有插件通道全灭**：
# prefs / path_provider / record / flutter_tts / webview 全部 channel-error，
# 但 native 库（sherpa、onnx）照常能用。2026-12-15 主人手机上就是这个现象。
#
# 所以插件相关的类和它们的构造函数必须留着，名字也不能改。
-keep class io.flutter.plugins.GeneratedPluginRegistrant { *; }

-keep class * implements io.flutter.embedding.engine.plugins.FlutterPlugin { *; }
-keep class * implements io.flutter.embedding.engine.plugins.activity.ActivityAware { *; }
-keep class * implements io.flutter.embedding.engine.plugins.service.ServiceAware { *; }
-keep class * implements io.flutter.plugin.common.PluginRegistry$PluginRegistrantCallback { *; }
-keepclassmembers class * implements io.flutter.embedding.engine.plugins.FlutterPlugin {
    public <init>(...);
}

# 逐个插件包保底（按名字反射，改名就找不到）
-keep class io.flutter.plugins.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.embedding.engine.plugins.** { *; }
-keep class com.llfbandit.** { *; }
-keep class xyz.luan.audioplayers.** { *; }
-keep class com.eyedeadevelopment.fluttertts.** { *; }
-keep class com.masicai.flutteronnxruntime.** { *; }
-keep class studio.midoridesign.gal.** { *; }
-keep class com.csdcorp.speech_to_text.** { *; }
-keep class eu.simonbinder.sqlite3_flutter_libs.** { *; }
-keep class com.google.android.play.core.** { *; }

-dontwarn io.flutter.embedding.**
-dontwarn org.jetbrains.annotations.**
