package app.moss.moss

import android.util.Log
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.plugins.FlutterPlugin

/**
 * 自己把插件一个一个挂上去，别指望 GeneratedPluginRegistrant。
 *
 * 主人手机上的体检结果（2026-12-15，OPPO PLJ110 / Android 17）：
 * 语音库、onnx 这些 native 库都能 dlopen，但我们自带的 MethodChannel 通，
 * **所有插件通道一个都不通**（SharedPreferences / path_provider / record /
 * flutter_tts / webview 全是 channel-error 或 MissingPluginException）。
 *
 * Flutter 那边的自动注册是反射调的，而且**异常被它吞掉只写日志**：
 * 只要注册过程中有一个插件在安卓 17 上抛异常，后面的插件就全都不会挂上，
 * 表现就是"插件全没了、App 其他部分照常"。这里改成一个个来，
 * 一个坏了不影响其他，失败原因还能在体检单里看到。
 */
object PluginBootstrap {
    /** 和 `.flutter-plugins-dependencies` 里 android 那一段一一对应。 */
    private val pluginClasses = arrayOf(
        "xyz.luan.audioplayers.AudioplayersPlugin",
        "com.masicai.flutteronnxruntime.FlutterOnnxruntimePlugin",
        "io.flutter.plugins.flutter_plugin_android_lifecycle.FlutterAndroidLifecyclePlugin",
        "com.eyedeadevelopment.fluttertts.FlutterTtsPlugin",
        "studio.midoridesign.gal.GalPlugin",
        "io.flutter.plugins.imagepicker.ImagePickerPlugin",
        "io.flutter.plugins.pathprovider.PathProviderPlugin",
        "com.llfbandit.record.RecordPlugin",
        "io.flutter.plugins.sharedpreferences.SharedPreferencesPlugin",
        "com.csdcorp.speech_to_text.SpeechToTextPlugin",
        "eu.simonbinder.sqlite3_flutter_libs.Sqlite3FlutterLibsPlugin",
        "io.flutter.plugins.videoplayer.VideoPlayerPlugin",
        "io.flutter.plugins.webviewflutter.WebViewFlutterPlugin",
    )

    /** 这一次挂的时候谁失败了，直接进体检单。 */
    val failures = mutableListOf<String>()
    var attached = 0

    fun ensure(engine: FlutterEngine) {
        failures.clear()
        attached = 0
        val present = engine.plugins.plugins.map { it.javaClass.name }.toSet()
        for (name in pluginClasses) {
            if (present.contains(name)) {
                attached += 1
                continue
            }
            try {
                val plugin = Class.forName(name)
                    .getDeclaredConstructor()
                    .newInstance() as FlutterPlugin
                engine.plugins.add(plugin)
                attached += 1
            } catch (e: Throwable) {
                failures.add("${name.substringAfterLast('.')}：${e.javaClass.simpleName}: ${e.message}")
                Log.e("MossPlugins", "挂不上 $name", e)
            }
        }
        Log.i("MossPlugins", "插件挂上 $attached 个，失败 ${failures.size} 个")
    }

    fun summary(engine: FlutterEngine): List<String> {
        val names = engine.plugins.plugins.map { it.javaClass.simpleName }.sorted()
        return listOf(
            "插件数：${names.size}",
            "插件：${if (names.isEmpty()) "一个都没有" else names.joinToString(", ")}",
            "自己挂的结果：成功 $attached 个，失败 ${failures.size} 个",
        ) + failures.map { "挂不上：$it" }
    }
}
