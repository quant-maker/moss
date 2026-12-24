package app.moss.moss

import android.Manifest
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Build
import android.system.Os
import android.system.OsConstants
import android.webkit.WebView
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream

class MainActivity : FlutterActivity() {
    private val videoDownloads = VideoDownloadBridge(this)

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // 主人手机上 Flutter 的自动注册整个失效（见 PluginBootstrap 注释）。
        // 这里一个个手动挂，失败也照样往下走。
        PluginBootstrap.ensure(flutterEngine)
        SystemTts.attach(applicationContext)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "moss/clipboard")
            .setMethodCallHandler { call, result ->
                if (call.method != "image") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                try {
                    result.success(readClipboardImage())
                } catch (e: Exception) {
                    result.error("clipboard", e.message, null)
                }
            }

        // 体检用：这台机器到底是什么，系统说了才算。
        // 主人手机上「作品/语音/电话」一起坏，光看 Flutter 侧猜不出来。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "moss/tts")
            .setMethodCallHandler { call, result -> handleTts(call, result) }

        // 聊天软件：通知使用权必须由主人在系统设置里主动开启。
        // 不申请无障碍，不读屏幕。草稿仍由主人在应用里预览并确认。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "moss/replies")
            .setMethodCallHandler { call, result -> ChatReplies.handle(this, call, result) }

        // 本地 MNN 仅用于文字草稿，不注册为 Flutter 插件。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "moss/local_llm")
            .setMethodCallHandler { call, result -> LocalMnnBridge.handle(call, result) }

        // 只在主人主动开启一次 SOUL 采集范围后才读取；不是新增 Flutter 插件。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "moss/soul_context")
            .setMethodCallHandler { call, result -> SoulContextBridge.handle(this, call, result) }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "moss/badge")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "set" -> {
                        val count = call.argument<Number>("count")?.toInt() ?: 0
                        result.success(LauncherBadge.set(applicationContext, count))
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "moss/diag")
            .setMethodCallHandler { call, result ->
                if (call.method != "machine") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                try {
                    result.success(machineFacts(flutterEngine))
                } catch (e: Exception) {
                    result.error("diag", e.message, null)
                }
            }

        // 用户明确选择/分享后暂存；真正访问仍由 Dart 侧的显式操作触发。
        videoDownloads.attach(flutterEngine)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        videoDownloads.receive(intent)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (!videoDownloads.onActivityResult(requestCode, resultCode, data)) {
            super.onActivityResult(requestCode, resultCode, data)
        }
    }

    /**
     * 系统语音：列引擎、试引擎、说话。
     *
     * flutter_tts 在没设默认引擎的机器上一句话都说不出来（初始化失败、静默），
     * 这里按包名显式初始化，能用就用——系统语音不占空间。
     */
    private fun handleTts(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "engines" -> result.success(SystemTts.engines())
            "probe" -> {
                val pkg = call.argument<String>("package")
                SystemTts.create(pkg) { tts ->
                    if (tts == null) {
                        result.error("tts", "引擎起不来：${pkg ?: "默认"}", null)
                    } else {
                        val detail = SystemTts.probeLanguage(tts)
                        try {
                            tts.shutdown()
                        } catch (e: Throwable) {
                        }
                        result.success(detail)
                    }
                }
            }
            "speak" -> {
                val pkg = call.argument<String>("package")
                val text = call.argument<String>("text") ?: ""
                val rate = (call.argument<Double>("rate") ?: 0.52).toFloat()
                val pitch = (call.argument<Double>("pitch") ?: 1.05).toFloat()
                if (text.isBlank()) {
                    result.success(false)
                    return
                }
                SystemTts.create(pkg) { tts ->
                    if (tts == null) {
                        result.error("tts", "引擎起不来：${pkg ?: "默认"}", null)
                    } else {
                        SystemTts.speak(tts, text, rate, pitch) { err ->
                            // 别马上 shutdown：有的引擎要等音频真正播完。
                            android.os.Handler(mainLooper).postDelayed({
                                try {
                                    tts.shutdown()
                                } catch (e: Throwable) {
                                }
                            }, 1500)
                            if (err == null) {
                                result.success(true)
                            } else {
                                result.error("tts", err, null)
                            }
                        }
                    }
                }
            }
            else -> result.notImplemented()
        }
    }

    /**
     * 机型、系统版本、ABI、内存页面大小、WebView 提供者、录音权限。
     *
     * 「页面大小」是这次最想看的：安卓 15 起有 16 KB 页面设备，
     * 老 NDK 编出来的 .so 在这种机器上 dlopen 会直接失败，
     * 表现就是语音、超分、本机模型全都不工作。
     */
    private fun machineFacts(engine: FlutterEngine): Map<String, Any?> {
        val facts = HashMap<String, Any?>()
        facts["机型"] = "${Build.MANUFACTURER} ${Build.MODEL}"
        facts["系统"] = "Android ${Build.VERSION.RELEASE}（SDK ${Build.VERSION.SDK_INT}）"
        facts["ABI"] = Build.SUPPORTED_ABIS.joinToString(", ")
        // 这行只验证 MNN / llm / 自有 JNI 能否加载；**不代表模型已能生成**。
        try {
            facts["mnn_native"] = LocalMnnBridge.status()
        } catch (e: Throwable) {
            facts["mnn_native"] = "加载失败：${e.message ?: e.javaClass.simpleName}"
        }
        val repliesGranted = ChatReplies.granted(this)
        facts["chat_reply_access"] = repliesGranted && ChatReplies.connected
        facts["聊天通知读取"] = if (!repliesGranted) {
            "还没开：顶栏更多 → 手机行动 → 去系统开启通知使用权（只限微信/QQ/TIM/SOUL）"
        } else if (!ChatReplies.connected) {
            "开关已开，服务还没接上：回手机行动里刷新；没有就别反复重装"
        } else {
            "已开，只接收微信/QQ/TIM/SOUL；发送前仍由主人确认"
        }
        facts["桌面角标"] = LauncherBadge.describe(applicationContext)

        try {
            val page = Os.sysconf(OsConstants._SC_PAGESIZE)
            val kb = page / 1024
            facts["页面大小"] = "${page} 字节（${kb} KB）"
        } catch (e: Throwable) {
            facts["页面大小"] = "读不到：${e.message}"
        }

        try {
            val pkg = WebView.getCurrentWebViewPackage()
            facts["WebView"] = if (pkg == null) {
                "没有可用的 WebView"
            } else {
                "${pkg.packageName} ${pkg.versionName}"
            }
        } catch (e: Throwable) {
            facts["WebView"] = "查不到：${e.message}"
        }

        // 相机：插件已经在 PluginBootstrap 里。这里探的是镜头和系统拍照 Activity，
        // 不是只看看 ImagePicker 的类在不在。
        try {
            val cameraFeature = packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY)
            val activity = packageManager.queryIntentActivities(
                Intent(android.provider.MediaStore.ACTION_IMAGE_CAPTURE), 0,
            ).isNotEmpty()
            val available = cameraFeature || activity
            facts["can_take_photo"] = available
            facts["系统相机"] = if (available) {
                "有镜头和系统拍照入口；主人点快门才拍一张"
            } else {
                "没找到镜头或系统拍照应用；可以先从相册选图"
            }
        } catch (e: Throwable) {
            facts["can_take_photo"] = false
            facts["系统相机"] = "查不到：${e.message}"
        }

        try {
            val granted = checkSelfPermission(Manifest.permission.RECORD_AUDIO) ==
                PackageManager.PERMISSION_GRANTED
            facts["录音权限"] = if (granted) "已授权" else "没授权"
        } catch (e: Throwable) {
            facts["录音权限"] = "查不到：${e.message}"
        }

        // 装了哪些朗读引擎。ColorOS 这类国内 ROM 经常一个 TTS 引擎都没有，
        // flutter_tts 那边只会得到空列表——光看那个看不出是"没引擎"还是"引擎坏了"。
        try {
            val intent = Intent("android.intent.action.TTS_SERVICE")
            val engines = packageManager.queryIntentServices(intent, 0)
                .mapNotNull { it.serviceInfo?.packageName }
                .distinct()
            facts["朗读引擎"] = if (engines.isEmpty()) {
                "一个都没装（系统里没有语音合成引擎）"
            } else {
                engines.joinToString(", ")
            }
        } catch (e: Throwable) {
            facts["朗读引擎"] = "查不到：${e.message}"
        }

        // 超分用的 ORT（Java 侧）：必须用 System.loadLibrary 探。
        // 用 Dart 的 DynamicLibrary.open 探会自相矛盾——同一进程里先 dlopen 了
        // libonnxruntime.so（本地作用域），再 dlopen 依赖它的 jni shim，
        // 链接器会报 "cannot locate symbol OrtGetApiBase"。
        // 主人 12-16 的体检单上那条红字就是我的探法自己造出来的。
        try {
            System.loadLibrary("onnxruntime4j_jni")
            facts["onnx4j"] = "能加载"
        } catch (e: Throwable) {
            facts["onnx4j"] = "加载失败：" + (e.message ?: e.javaClass.simpleName)
        }

        // 插件到底挂上了几个：这是"通道全不通"最直接的一条证据。
        try {
            PluginBootstrap.summary().forEachIndexed { i, line ->
                facts["插件" + (if (i == 0) "" else "_$i")] = line
            }
        } catch (e: Throwable) {
            facts["插件"] = "查不到：${e.message}"
        }
        return facts
    }

    /**
     * 剪贴板里如果是图，就把字节交回 Flutter。
     *
     * 截图在 Android 上一般是一个 content:// Uri（也有厂商塞 Bitmap 的），
     * 直链路和 Uri 都试一遍；顺带压到长边 1280，别让一张 4K 图
     * base64 之后把上下文撑爆——和选图那条路的上限保持一致。
     */
    private fun readClipboardImage(): ByteArray? {
        val cm = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        val clip = cm.primaryClip ?: return null
        for (i in 0 until clip.itemCount) {
            val item = clip.getItemAt(i)
            val uri: Uri? = item.uri
            if (uri != null) {
                val raw = contentResolver.openInputStream(uri)?.use { it.readBytes() }
                if (raw != null) {
                    shrink(raw)?.let { return it }
                }
            }
            val bitmap = item.intent?.extras?.getParcelable<android.graphics.Bitmap>("bitmap")
            if (bitmap != null) {
                return compress(bitmap)
            }
        }
        return null
    }

    private fun shrink(raw: ByteArray): ByteArray? {
        val bitmap = BitmapFactory.decodeByteArray(raw, 0, raw.size) ?: return null
        return compress(bitmap)
    }

    private fun compress(src: android.graphics.Bitmap): ByteArray {
        val longest = maxOf(src.width, src.height)
        val bitmap = if (longest > 1280) {
            val scale = 1280f / longest
            android.graphics.Bitmap.createScaledBitmap(
                src,
                maxOf(1, (src.width * scale).toInt()),
                maxOf(1, (src.height * scale).toInt()),
                true,
            )
        } else {
            src
        }
        val out = ByteArrayOutputStream()
        bitmap.compress(android.graphics.Bitmap.CompressFormat.JPEG, 88, out)
        return out.toByteArray()
    }
}
