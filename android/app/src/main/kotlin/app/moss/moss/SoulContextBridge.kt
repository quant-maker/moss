package app.moss.moss

import android.accessibilityservice.AccessibilityService
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Rect
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** A deliberately narrow, user-started SOUL window capture, not a general phone reader. */
object SoulContextBridge {
    const val soulPackage = "cn.soulapp.android"
    private const val maxNodes = 450
    private const val captureWindowMs = 60000L
    private const val clickRequired = "请打开正确的 SOUL 会话，再点一下该会话中的一条消息或内容，才会开始本次采集；未点按时仅显示提示，不会进行完整读取"

    private data class CaptureScope(val session: String, val expiresAt: Long)

    @Volatile private var scope: CaptureScope? = null
    @Volatile private var confirmedScope: CaptureScope? = null
    @Volatile private var latest: Map<String, Any?> = emptyMap()
    @Volatile private var lastScanAt = 0L
    @Volatile private var lastError = ""

    private val expiryHandler = Handler(Looper.getMainLooper())
    private val expiryTask: Runnable = Runnable {
        val current = scope ?: return@Runnable
        val delay = current.expiresAt - System.currentTimeMillis()
        if (delay <= 0L) {
            stop(erase = false)
        } else {
            expiryHandler.postDelayed(this@SoulContextBridge.expiryTask, delay)
        }
    }

    private fun selfName(context: Context) = ComponentName(context, SoulContextListener::class.java)

    private fun granted(context: Context): Boolean {
        val raw = Settings.Secure.getString(
            context.contentResolver, "enabled_accessibility_services",
        ) ?: return false
        val self = selfName(context)
        return raw.split(':').mapNotNull { ComponentName.unflattenFromString(it) }
            .any { it.packageName == self.packageName && it.className == self.className }
    }

    private fun status(context: Context): Map<String, Any?> {
        val now = System.currentTimeMillis()
        val until = scope?.expiresAt ?: 0L
        val nodes = latest["nodes"] as? List<*> ?: emptyList<Any?>()
        val active = scope != null && now < until
        return mapOf(
            "ok" to true,
            "supported" to true,
            "granted" to granted(context),
            "capturing" to active,
            "active" to active,
            "expiresAt" to until,
            "remainingMillis" to (until - now).coerceAtLeast(0),
            "expectedSession" to (scope?.session ?: ""),
            "hasSnapshot" to latest.isNotEmpty(),
            "nodeCount" to nodes.size,
            "capturedAt" to (latest["capturedAt"] ?: 0),
            "error" to lastError,
        )
    }

    private fun statusWith(context: Context, error: String): Map<String, Any?> {
        val base = HashMap(status(context))
        base["ok"] = error.isEmpty()
        base["error"] = error
        return base
    }

    private fun openPermission(context: Context): Map<String, Any?> = try {
        context.startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        mapOf("ok" to true)
    } catch (e: Throwable) {
        mapOf("ok" to false, "error" to "没能打开无障碍设置：${e.message}")
    }

    private fun begin(context: Context, title: String, consent: Boolean): Map<String, Any?> {
        if (!consent) return statusWith(context, "先确认你只想读取自己选择的这段 SOUL 会话")
        if (!granted(context)) {
            return statusWith(context, "请先在系统无障碍设置里允许 Moss 进行 SOUL 会话读取")
        }
        if (title.isEmpty()) return statusWith(context, "填上该会话在 SOUL 中显示的名字，避免读错对话")
        latest = emptyMap()
        confirmedScope = null
        lastError = clickRequired
        lastScanAt = 0L
        val until = System.currentTimeMillis() + captureWindowMs
        scope = CaptureScope(title, until)
        expiryHandler.removeCallbacks(expiryTask)
        expiryHandler.postDelayed(expiryTask, captureWindowMs)
        val intent = context.packageManager.getLaunchIntentForPackage(soulPackage)
        if (intent == null) {
            stop(erase = false)
            return statusWith(context, "没找到 SOUL 应用，请先确认它已经安装")
        }
        try {
            context.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            val r = HashMap(status(context))
            r["message"] = "$clickRequired。读取窗口只有 60 秒，不会自动点击或发送消息。"
            return r
        } catch (e: Throwable) {
            stop(erase = false)
            return statusWith(context, "没能打开 SOUL：${e.message}")
        }
    }

    internal fun stop(erase: Boolean): Map<String, Any?> {
        expiryHandler.removeCallbacks(expiryTask)
        scope = null
        confirmedScope = null
        lastScanAt = 0L
        if (erase) latest = emptyMap()
        lastError = ""
        return mapOf("ok" to true, "capturing" to false, "active" to false, "hasSnapshot" to latest.isNotEmpty())
    }

    private fun noteWindowProblem(message: String) {
        confirmedScope = null
        lastError = message.replace(Regex("\\s+"), " ").trim().take(280)
    }

    internal fun noteWindowError(error: Throwable) {
        if (scope == null) return
        val detail = error.message?.trim().orEmpty().ifEmpty { error.javaClass.simpleName }
        noteWindowProblem("读取 SOUL 窗口失败：$detail")
    }

    internal fun noteWindowMismatch() {
        if (scope != null) noteWindowProblem("当前窗口不属于 SOUL，未更新快照。")
    }

    private fun containsTitle(root: AccessibilityNodeInfo, title: String): Boolean {
        val candidates = root.findAccessibilityNodeInfosByText(title) ?: return false
        try {
            return candidates.any {
                val nodeText = it.text?.toString()?.trim() ?: ""
                val description = it.contentDescription?.toString()?.trim() ?: ""
                nodeText == title || description == title
            }
        } finally {
            if (Build.VERSION.SDK_INT < 33) candidates.forEach { it.recycle() }
        }
    }

    private fun isReadableConfirmation(source: AccessibilityNodeInfo?): Boolean {
        if (source == null) return false
        if (source.packageName?.toString() != soulPackage) return false
        if (source.isEditable || source.isPassword || !source.isVisibleToUser) return false
        // Read content only after package and secret/input checks have passed.
        val text = source.text?.toString()?.trim().orEmpty()
        val description = source.contentDescription?.toString()?.trim().orEmpty()
        return text.isNotEmpty() || description.isNotEmpty()
    }

    private fun textHint(node: AccessibilityNodeInfo): String {
        val raw = node.contentDescription?.toString()?.trim() ?: ""
        return if (raw.contains("图片") || raw.contains("照片") ||
            raw.contains("语音消息") || raw.contains("视频消息") || raw.contains("表情")) {
            "attachment_hint"
        } else {
            "ui"
        }
    }

    private fun recurse(
        node: AccessibilityNodeInfo,
        path: String,
        depth: Int,
        visited: IntArray,
        skippedInputs: IntArray,
        secretsSkipped: IntArray,
        truncated: BooleanArray,
        nodes: MutableList<Map<String, Any?>>,
    ) {
        if (visited[0] >= maxNodes) {
            truncated[0] = true
            return
        }
        visited[0] += 1
        // Never read an editing surface or a password node, including its children.
        if (node.isEditable) {
            skippedInputs[0] += 1
            return
        }
        if (node.isPassword) {
            secretsSkipped[0] += 1
            return
        }

        if (node.isVisibleToUser) {
            val text = node.text?.toString()?.trim().orEmpty()
            val describer = node.contentDescription?.toString()?.trim().orEmpty()
            val hint = textHint(node)
            if (text.isNotEmpty() || describer.isNotEmpty()) {
                val rect = Rect()
                node.getBoundsInScreen(rect)
                nodes += mapOf(
                    "text" to (if (text.isNotEmpty()) text else describer).take(4000),
                    "kind" to (if (text.isEmpty() || hint == "attachment_hint") hint else "text"),
                    "className" to (node.className?.toString() ?: ""),
                    "viewId" to (node.viewIdResourceName?.take(240) ?: ""),
                    "path" to path,
                    "left" to rect.left,
                    "top" to rect.top,
                    "right" to rect.right,
                    "bottom" to rect.bottom,
                    "direction" to "unknown",
                    "isPassword" to false,
                    "isEditable" to false,
                )
            }
        }
        // ImageView contentDescription can be a useful marker, but no image pixels,
        // arbitrary URIs, captions or semantic roles are invented here.
        for (index in 0 until node.childCount) {
            val child = node.getChild(index) ?: continue
            try {
                recurse(child, "$path/$index", depth + 1, visited, skippedInputs,
                    secretsSkipped, truncated, nodes)
            } finally {
                if (Build.VERSION.SDK_INT < 33) child.recycle()
            }
            if (visited[0] >= maxNodes) {
                truncated[0] = true
                break
            }
        }
    }

    private fun capture(root: AccessibilityNodeInfo?, session: CaptureScope): Map<String, Any?>? {
        if (root == null) return null
        if (root.packageName?.toString() != soulPackage) return null
        if (!containsTitle(root, session.session)) return null
        val nodes = mutableListOf<Map<String, Any?>>()
        val visited = intArrayOf(0)
        val skippedInputs = intArrayOf(0)
        val secretsSkipped = intArrayOf(0)
        val truncated = booleanArrayOf(false)
        recurse(root, "root", 0, visited, skippedInputs, secretsSkipped, truncated, nodes)
        lastError = ""
        return mapOf(
            "ok" to true,
            "granted" to true,
            "capturing" to true,
            "active" to true,
            "source" to "soul_accessibility",
            "expectedSession" to session.session,
            "capturedAt" to System.currentTimeMillis(),
            "expiresAt" to session.expiresAt,
            "nodes" to nodes,
            "skippedInputs" to skippedInputs[0],
            "secretsSkipped" to secretsSkipped[0],
            "truncated" to truncated[0],
            "partial" to true,
            "error" to "",
            "warning" to "这是当前 SOUL 屏幕可见的信息，不等于完整聊天历史；发言身份和时间未知时不要猜。",
        )
    }

    internal fun acceptWindow(
        root: AccessibilityNodeInfo?,
        eventType: Int,
        eventSource: AccessibilityNodeInfo?,
    ) {
        try {
            val current = scope ?: return
            val now = System.currentTimeMillis()
            if (now >= current.expiresAt) {
                stop(erase = false)
                return
            }
            if (root == null) {
                noteWindowProblem("当前没有可读取的 SOUL 窗口，无法建立会话上下文。$clickRequired。")
                return
            }
            if (root.packageName?.toString() != soulPackage) {
                noteWindowProblem("当前窗口不属于 SOUL，未更新快照。")
                return
            }

            val isContentClick = eventType == AccessibilityEvent.TYPE_VIEW_CLICKED
            if (!isContentClick && confirmedScope !== current) {
                noteWindowProblem(clickRequired)
                return
            }
            if (isContentClick && !isReadableConfirmation(eventSource)) {
                noteWindowProblem("这次点按没有提供可读的只读 View 节点，无法建立会话上下文。$clickRequired。")
                return
            }
            // Title matching alone never unlocks a page; content changes only reuse this scope's click.
            if (!containsTitle(root, current.session)) {
                noteWindowProblem("当前 SOUL 窗口没有精确匹配所选会话名。$clickRequired。")
                return
            }
            if (isContentClick) {
                // A contact row containing the expected name is not confirmation from inside a chat.
                if (eventSource == null || containsTitle(eventSource, current.session)) {
                    noteWindowProblem("不能只用联系人列表中的会话名确认。$clickRequired。")
                    return
                }
                confirmedScope = current
            }

            // An explicit click must not be lost to throttling; subsequent updates reuse the gate.
            if (!isContentClick && now - lastScanAt < 220L) return
            lastScanAt = now
            val captured = capture(root, current)
            if (captured == null) {
                noteWindowProblem("当前 SOUL 窗口已变化，无法建立会话上下文。$clickRequired。")
                return
            }
            if (scope !== current || System.currentTimeMillis() >= current.expiresAt) {
                if (scope === current) stop(erase = false)
                return
            }
            latest = captured
        } finally {
            if (Build.VERSION.SDK_INT < 33) {
                root?.recycle()
                if (eventSource !== root) eventSource?.recycle()
            }
        }
    }

    private fun snapshot(context: Context): Map<String, Any?> {
        if (!granted(context)) {
            return mapOf(
                "ok" to false,
                "granted" to false,
                "capturing" to false,
                "active" to false,
                "nodes" to emptyList<Any>(),
                "error" to "无障碍权限已关闭，不能把之前读到的内容当作当前会话",
            )
        }
        if (latest.isEmpty() || lastError.isNotEmpty()) {
            val out = HashMap(status(context))
            out["ok"] = false
            out["error"] = if (lastError.isNotEmpty()) lastError
                else if (scope != null) "还没有建立会话上下文。$clickRequired。"
                else "本次读取已停止或到期，请重新发起 60 秒读取，再点一下会话内容。"
            out["nodes"] = emptyList<Any>()
            return out
        }
        val out = HashMap(latest)
        val active = scope != null && System.currentTimeMillis() < (scope?.expiresAt ?: 0L)
        out["capturing"] = active
        out["active"] = active
        if (!active) {
            out["warning"] = "采集已停止或已到期；这里仅是最近一次缓存快照，不代表当前 SOUL 窗口或完整聊天历史。"
        }
        return out
    }

    fun handle(context: Context, call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "status" -> result.success(status(context))
                "settings" -> result.success(openPermission(context))
                "arm" -> result.success(begin(
                    context,
                    call.argument<String>("session").orEmpty().trim().take(160),
                    call.argument<Boolean>("consent") == true,
                ))
                "snapshot" -> result.success(snapshot(context))
                "stop" -> result.success(stop(erase = false))
                "clear" -> result.success(stop(erase = true))
                else -> result.notImplemented()
            }
        } catch (e: Throwable) {
            result.error("soul-context", e.message ?: e.javaClass.simpleName, null)
        }
    }
}

/** System-bound only. Nothing is captured until the owner explicitly arms a scope. */
class SoulContextListener : AccessibilityService() {
    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        if (event?.packageName?.toString() != SoulContextBridge.soulPackage) {
            SoulContextBridge.noteWindowMismatch()
            return
        }
        try {
            val source = if (event.eventType == AccessibilityEvent.TYPE_VIEW_CLICKED) event.source else null
            SoulContextBridge.acceptWindow(rootInActiveWindow, event.eventType, source)
        } catch (e: Throwable) {
            // A missing/transient node must not turn into an imagined conversation.
            SoulContextBridge.noteWindowError(e)
        }
    }

    override fun onInterrupt() {
        SoulContextBridge.stop(erase = true)
    }

    override fun onUnbind(intent: Intent?): Boolean {
        SoulContextBridge.stop(erase = true)
        return super.onUnbind(intent)
    }
}
