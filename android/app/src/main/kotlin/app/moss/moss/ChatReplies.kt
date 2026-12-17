package app.moss.moss

import android.app.Notification
import android.app.RemoteInput
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.provider.Settings
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * 聊天通知：只接收微信 / QQ / TIM，不把整机通知都交给模型。
 * 模型只在主人选中一条并点「起草」后，才接触那一条的原文。
 * 所有正文只保留在内存，NotificationListenerService 不写聊天内容到磁盘。
 */
object ChatReplies {
    val chatApps = mapOf(
        "com.tencent.mm" to "微信",
        "com.tencent.mobileqq" to "QQ",
        "com.tencent.tim" to "TIM",
        "cn.soulapp.android" to "SOUL",
    )

    var connected: Boolean = false
        private set
    private val lock = Any()
    private val active = LinkedHashMap<String, StatusBarNotification>()

    fun publish(sbn: StatusBarNotification) {
        if (!chatApps.containsKey(sbn.packageName)) return
        synchronized(lock) { active[sbn.key] = sbn }
    }

    fun retract(key: String) {
        synchronized(lock) { active.remove(key) }
    }

    fun replaceAll(notices: Array<StatusBarNotification>) {
        connected = true
        synchronized(lock) {
            active.clear()
            for (sbn in notices) publish(sbn)
        }
    }

    fun clearConnection() {
        connected = false
        synchronized(lock) { active.clear() }
    }

    fun granted(context: Context): Boolean {
        val enabled = Settings.Secure.getString(
            context.contentResolver, "enabled_notification_listeners",
        ) ?: return false
        val self = ComponentName(context, ChatReplyListener::class.java)
        return enabled.split(':').mapNotNull { ComponentName.unflattenFromString(it) }
            .any { it.packageName == self.packageName && it.className == self.className }
    }

    private fun textOf(sbn: StatusBarNotification): String {
        val ex = sbn.notification.extras
        val text = ex.getCharSequence(Notification.EXTRA_BIG_TEXT)?.toString()
            ?: ex.getCharSequence(Notification.EXTRA_TEXT)?.toString()
            ?: ex.getCharSequence(Notification.EXTRA_SUMMARY_TEXT)?.toString()
            ?: return ""
        return text.trim().take(4000)
    }

    private fun titleOf(sbn: StatusBarNotification): String {
        val ex = sbn.notification.extras
        return (ex.getCharSequence(Notification.EXTRA_CONVERSATION_TITLE)
            ?: ex.getCharSequence(Notification.EXTRA_TITLE)
            ?: chatApps[sbn.packageName]
            ?: "聊天消息").toString().trim().take(160)
    }

    private fun replyAction(sbn: StatusBarNotification): Notification.Action? {
        return sbn.notification.actions?.firstOrNull { action ->
            action.remoteInputs?.any { it.allowFreeFormInput } == true
        }
    }

    private fun row(sbn: StatusBarNotification): Map<String, Any?> {
        return mapOf(
            "id" to sbn.key,
            "app" to sbn.packageName,
            "appName" to chatApps[sbn.packageName],
            "sender" to titleOf(sbn),
            "body" to textOf(sbn),
            "at" to sbn.postTime,
            "canReply" to (replyAction(sbn) != null),
        )
    }

    fun snapshot(context: Context): Map<String, Any?> {
        val rows = if (!granted(context)) emptyList() else synchronized(lock) {
            active.values.sortedByDescending { it.postTime }.take(40).map { row(it) }
        }
        return mapOf(
            "granted" to granted(context),
            "connected" to connected,
            "messages" to rows,
        )
    }

    /**
     * 只把即将发往所选通知的最终草稿交给系统 RemoteInput。
     * 消息 ID 和时间对不上就拒绝：通知更新后不能把旧草稿弄错对象。
     */
    fun reply(context: Context, id: String, text: String, expectedAt: Long, expectedBody: String): Map<String, Any?> {
        if (!granted(context)) return mapOf("ok" to false, "error" to "还没有通知使用权；先到系统里开启")
        val sbn = synchronized(lock) { active[id] }
            ?: return mapOf("ok" to false, "error" to "这条聊天通知已被撤回或清掉了，请重新选")
        if (sbn.postTime != expectedAt || textOf(sbn) != expectedBody) {
            return mapOf("ok" to false, "error" to "这段对话又有新消息了，请先读最新的，再重新起草")
        }
        val action = replyAction(sbn)
            ?: return mapOf("ok" to false, "error" to "这条通知没有内嵌回复按钮；请复制后打开聊天软件手动发")
        val draft = text.trim()
        if (draft.isEmpty() || draft.length > 4000) {
            return mapOf("ok" to false, "error" to "回复内容不能为空，也不能超过 4000 字")
        }
        return try {
            val inputs = action.remoteInputs
                ?: return mapOf("ok" to false, "error" to "这条通知的回复入口已经失效，请复制后打开聊天软件")
            val bundle = Bundle()
            for (input in inputs) bundle.putCharSequence(input.resultKey, draft)
            val intent = Intent()
            RemoteInput.addResultsToIntent(inputs, intent, bundle)
            action.actionIntent.send(context, 0, intent)
            mapOf("ok" to true, "message" to "已交给${chatApps[sbn.packageName]}的回复接口，可到对话里核对")
        } catch (e: Throwable) {
            mapOf("ok" to false, "error" to "回复没能交给聊天软件：${e.message ?: e.javaClass.simpleName}")
        }
    }

    fun open(context: Context, id: String): Map<String, Any?> {
        if (!granted(context)) return mapOf("ok" to false, "error" to "还没有通知使用权")
        val sbn = synchronized(lock) { active[id] }
            ?: return mapOf("ok" to false, "error" to "这条通知已被撤回或清掉了")
        return try {
            val appIntent = sbn.notification.contentIntent
            if (appIntent != null) {
                appIntent.send()
            } else {
                val launch = context.packageManager.getLaunchIntentForPackage(sbn.packageName)
                    ?: return mapOf("ok" to false, "error" to "聊天软件没有可打开的入口，请先手动打开它")
                launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                context.startActivity(launch)
            }
            mapOf("ok" to true)
        } catch (e: Throwable) {
            mapOf("ok" to false, "error" to "聊天软件没打开：${e.message ?: e.javaClass.simpleName}")
        }
    }

    fun openPermissionSettings(context: Context): Map<String, Any?> {
        return try {
            val intent = Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            context.startActivity(intent)
            mapOf("ok" to true)
        } catch (e: Throwable) {
            mapOf("ok" to false, "error" to "通知使用权页面没打开：${e.message}")
        }
    }

    fun handle(context: Context, call: MethodCall, result: MethodChannel.Result) {
        val response = when (call.method) {
            "snapshot" -> snapshot(context)
            "settings" -> openPermissionSettings(context)
            "reply" -> reply(
                context,
                call.argument<String>("id") ?: "",
                call.argument<String>("text") ?: "",
                call.argument<Number>("at")?.toLong() ?: -1L,
                call.argument<String>("body") ?: "",
            )
            "open" -> open(context, call.argument<String>("id") ?: "")
            else -> mapOf("ok" to false, "error" to "不支持的手机操作：${call.method}")
        }
        result.success(response)
    }
}

/** 系统只通过 BIND_NOTIFICATION_LISTENER_SERVICE 启动；不用 Flutter 插件。 */
class ChatReplyListener : NotificationListenerService() {
    override fun onListenerConnected() {
        try {
            ChatReplies.replaceAll(activeNotifications ?: emptyArray())
        } catch (_: Throwable) {
            ChatReplies.clearConnection()
        }
    }

    override fun onNotificationPosted(sbn: StatusBarNotification) {
        ChatReplies.publish(sbn)
    }

    override fun onNotificationRemoved(sbn: StatusBarNotification) {
        ChatReplies.retract(sbn.key)
    }

    override fun onListenerDisconnected() {
        ChatReplies.clearConnection()
    }
}
