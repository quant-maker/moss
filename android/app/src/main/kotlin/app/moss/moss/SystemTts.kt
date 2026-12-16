package app.moss.moss

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import java.util.Locale

/**
 * 用**系统自带的**语音引擎说话，不走 flutter_tts。
 *
 * 为什么自己写：主人 12-16 手机上 flutter_tts 拿到的是空语言列表，
 * 但不一定是"没装引擎"——ColorOS 这类 ROM 常有引擎却没设默认，
 * flutter_tts 内部那个 TextToSpeech 初始化失败，于是什么都不报。
 * 这里按包名把引擎列出来，再逐个显式初始化：能用就用。
 * 用系统语音不占空间（离线 Kokoro 要好几百 MB）。
 */
object SystemTts {
    private var appContext: Context? = null

    fun attach(context: Context) {
        appContext = context.applicationContext
    }

    /** 已装引擎：包名 + 名字（给主人看的）。 */
    fun engines(): List<Map<String, String>> {
        val ctx = appContext ?: return emptyList()
        val out = ArrayList<Map<String, String>>()
        try {
            val pm = ctx.packageManager
            val intent = Intent("android.intent.action.TTS_SERVICE")
            val seen = HashSet<String>()
            for (info in pm.queryIntentServices(intent, 0)) {
                val svc = info.serviceInfo ?: continue
                val pkg = svc.packageName ?: continue
                if (!seen.add(pkg)) continue
                val label = try {
                    pm.getApplicationLabel(pm.getApplicationInfo(pkg, 0)).toString()
                } catch (e: Throwable) {
                    pkg
                }
                out.add(mapOf("package" to pkg, "name" to label))
            }
        } catch (e: Throwable) {
            // 查不到就是空表，调用方写"一个都没装"
        }
        return out
    }

    /**
     * 按包名建一个引擎实例，等它就绪。
     * [onReady] 收到 null 表示初始化失败（引擎坏了 / 包名不对）。
     */
    fun create(packageName: String?, onReady: (TextToSpeech?) -> Unit) {
        val ctx = appContext
        if (ctx == null) {
            onReady(null)
            return
        }
        val holder = arrayOfNulls<TextToSpeech>(1)
        val listener = TextToSpeech.OnInitListener { status ->
            val tts = holder[0]
            if (status == TextToSpeech.SUCCESS && tts != null) onReady(tts) else onReady(null)
        }
        holder[0] = if (packageName.isNullOrEmpty()) {
            TextToSpeech(ctx, listener)
        } else {
            TextToSpeech(ctx, listener, packageName)
        }
    }

    /** 就绪检查：这个引擎能不能说中文。 */
    fun probeLanguage(tts: TextToSpeech): String {
        val locale: Locale = try {
            tts.voice?.locale ?: tts.defaultVoice?.locale ?: Locale.getDefault()
        } catch (e: Throwable) {
            Locale.getDefault()
        }
        return when (tts.isLanguageAvailable(Locale.SIMPLIFIED_CHINESE)) {
            TextToSpeech.LANG_AVAILABLE,
            TextToSpeech.LANG_COUNTRY_AVAILABLE,
            TextToSpeech.LANG_COUNTRY_VAR_AVAILABLE -> "能说中文（当前 ${locale.toLanguageTag()}）"
            TextToSpeech.LANG_MISSING_DATA -> "缺中文语音数据"
            else -> "不支持中文（当前 ${locale.toLanguageTag()}）"
        }
    }

    /** 说一句；说完/出错都回调，只回调一次。 */
    fun speak(
        tts: TextToSpeech,
        text: String,
        rate: Float,
        pitch: Float,
        onDone: (String?) -> Unit,
    ) {
        val finished = booleanArrayOf(false)
        fun finish(error: String?) {
            if (finished[0]) return
            finished[0] = true
            onDone(error)
        }
        try {
            val zh = Locale.SIMPLIFIED_CHINESE
            val available = tts.isLanguageAvailable(zh)
            if (available == TextToSpeech.LANG_MISSING_DATA ||
                available == TextToSpeech.LANG_NOT_SUPPORTED
            ) {
                finish("这个引擎说不了中文")
                return
            }
            tts.language = zh
            tts.setSpeechRate(rate.coerceIn(0.1f, 2.0f))
            tts.setPitch(pitch.coerceIn(0.5f, 2.0f))
            tts.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                override fun onStart(utteranceId: String?) {}
                override fun onDone(utteranceId: String?) = finish(null)
                @Deprecated("老接口")
                override fun onError(utteranceId: String?) = finish("引擎报错")
                override fun onError(utteranceId: String?, errorCode: Int) =
                    finish("引擎报错（$errorCode）")
            })
            val id = "moss-" + System.currentTimeMillis()
            val code = tts.speak(text, TextToSpeech.QUEUE_FLUSH, null, id)
            if (code != TextToSpeech.SUCCESS) finish("引擎拒绝朗读（$code）")
        } catch (e: Throwable) {
            finish("说不出话：${e.message}")
        }
    }

    fun engineCountHint(pm: PackageManager): String {
        val n = try {
            pm.queryIntentServices(Intent("android.intent.action.TTS_SERVICE"), 0).size
        } catch (e: Throwable) {
            0
        }
        return if (n == 0) "一个都没装" else "装了 $n 个服务"
    }
}
