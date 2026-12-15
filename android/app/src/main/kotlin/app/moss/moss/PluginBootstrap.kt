package app.moss.moss

import android.util.Log
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.plugins.FlutterPlugin
import java.lang.reflect.InvocationTargetException

/**
 * 自己把插件一个一个挂上去，别指望 GeneratedPluginRegistrant。
 *
 * 主人手机上的体检结果（2026-12-15，OPPO PLJ110 / Android 17 / SDK 37）：
 * 语音库、onnx 这些 native 库都能 dlopen，我们自己写的 MethodChannel 也通，
 * **但所有插件通道一个都不通**（SharedPreferences / path_provider / record /
 * flutter_tts / webview 全是 channel-error 或 MissingPluginException）。
 *
 * Flutter 的自动注册是反射调的，而且**异常被它吞掉、只写日志**：
 * 注册过程中只要有一个插件在安卓 17 上抛，后面的插件就全都不挂，
 * 界面看起来毫无异常。这里改成一个个挂：坏的跳过并记下原因，其余照常工作。
 *
 * 注意：这里的 add / has 都走 Java 反射，不直接写 `engine.plugins.add(...)`。
 * 第一次就是这么写挂的（CI 报 Unresolved reference 'plugins'）——
 * 不同 Flutter 版本上注册表暴露的方法不一样，反射最不容易编译失败。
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
    val attachedNames = mutableListOf<String>()

    fun ensure(engine: FlutterEngine) {
        failures.clear()
        attachedNames.clear()
        val registry: Any = engine.plugins
        val addMethod = try {
            registry.javaClass.getMethod("add", FlutterPlugin::class.java)
        } catch (e: Throwable) {
            null
        }
        if (addMethod == null) {
            failures.add("注册表没有 add：${registry.javaClass.name}")
            return
        }

        for (name in pluginClasses) {
            val cls: Class<*> = try {
                Class.forName(name)
            } catch (e: Throwable) {
                failures.add("${name.substringAfterLast('.')}：包里的类不见了")
                continue
            }
            if (alreadyThere(registry, cls)) {
                attachedNames.add(cls.simpleName)
                continue
            }
            try {
                val plugin = cls.getDeclaredConstructor().newInstance() as FlutterPlugin
                addMethod.invoke(registry, plugin)
                attachedNames.add(cls.simpleName)
            } catch (e: Throwable) {
                val cause = (e as? InvocationTargetException)?.targetException ?: e
                failures.add("${cls.simpleName}：${cause.javaClass.simpleName}: ${cause.message}")
                Log.e("MossPlugins", "挂不上 $name", cause)
            }
        }
        Log.i("MossPlugins", "插件挂上 ${attachedNames.size} 个，失败 ${failures.size} 个")
    }

    /** 已经挂过的就别再挂一遍（重复挂同一个通道有时会打架）。 */
    private fun alreadyThere(registry: Any, cls: Class<*>): Boolean = try {
        val m = registry.javaClass.getMethod("has", Class::class.java)
        (m.invoke(registry, cls) as? Boolean) ?: false
    } catch (e: Throwable) {
        false
    }

    fun summary(): List<String> = listOf(
        "插件数：${attachedNames.size}",
        "插件：${if (attachedNames.isEmpty()) "一个都没有" else attachedNames.joinToString(", ")}",
        "失败 ${failures.size} 个",
    ) + failures.map { "挂不上：$it" }
}
