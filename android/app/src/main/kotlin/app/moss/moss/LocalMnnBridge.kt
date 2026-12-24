package app.moss.moss

import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/** One bounded text-only generation at a time. The model lives in app-private
 * files; there is no API key, remote inference service or autonomous sending. */
object LocalMnnBridge {
    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val nativeReady: Boolean by lazy {
        // The owning JNI is last, after MNN's symbols have been loaded globally.
        System.loadLibrary("MNN")
        System.loadLibrary("llm")
        System.loadLibrary("moss_llm_jni")
        true
    }

    @JvmStatic
    external fun libraryStatus(): String

    @JvmStatic
    external fun generate(
        configPath: String,
        messages: List<Map<String, String>>,
        maxNewTokens: Int,
    ): String

    private fun ensureReady() {
        if (!nativeReady) error("本机推理引擎不可用")
    }

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        if (call.method == "status") {
            result.success(status())
            return
        }
        if (call.method != "generate") {
            result.notImplemented()
            return
        }

        val configPath = call.argument<String>("configPath").orEmpty()
        val messages = call.argument<List<Map<String, Any?>>>("messages")
            ?.mapNotNull { row ->
                val text = row["text"]?.toString().orEmpty()
                if (text.isBlank()) null else mapOf(
                    "role" to (row["role"]?.toString() ?: "user"),
                    "text" to text,
                )
            }
            ?: emptyList()
        val maxNewTokens = call.argument<Number>("maxNewTokens")?.toInt() ?: 96

        io.execute {
            try {
                ensureReady()
                val text = generate(configPath, messages, maxNewTokens)
                main.post { result.success(text) }
            } catch (e: Throwable) {
                val message = (e.message ?: e.javaClass.simpleName).take(320)
                main.post { result.error("local-llm", message, null) }
            }
        }
    }

    fun status(): String {
        return try {
            ensureReady()
            libraryStatus()
        } catch (e: Throwable) {
            "MNN 没加载成功：${e.message ?: e.javaClass.simpleName}"
        }
    }
}
