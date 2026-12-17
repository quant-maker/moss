package app.moss.moss

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle

/**
 * 手机厂商自己的桌面角标接口，不是 Android 的统一 API。
 *
 * ColorOS 这条路核对自 ShortcutBadger 的 OPPOHomeBader（注意它的类名就是
 * Bader）：content://com.android.badge/badge.setAppBadgeCount，
 * extras 的 key 是 app_badge_count。旧系统没有 provider 时走显式 launcher 广播。
 * 新增这种接口一定说明"已发给桌面"而不是保证"桌面已经显示"。
 */
object LauncherBadge {
    fun set(context: Context, count: Int): Map<String, Any?> {
        val number = count.coerceIn(0, 99)
        val manufacturer = Build.MANUFACTURER.lowercase()
        val brand = Build.BRAND.lowercase()
        val supportedFamily = manufacturer.contains("oppo") || brand.contains("oppo") ||
            brand.contains("oneplus")
        if (!supportedFamily) {
            return mapOf(
                "ok" to false,
                "detail" to "这台桌面没有公开的角标接口；应用内的未读提示仍会用",
            )
        }
        try {
            val extras = Bundle()
            extras.putInt("app_badge_count", number)
            context.contentResolver.call(
                Uri.parse("content://com.android.badge/badge"),
                "setAppBadgeCount",
                null,
                extras,
            )
            return mapOf(
                "ok" to true,
                "detail" to "已交给 ColorOS 桌面（显示与否还看系统的桌面角标开关）",
            )
        } catch (providerFailure: Throwable) {
            // 老 ColorOS 没有 provider；不能因一个角标把真的聊天发不出去。
            try {
                val intent = Intent("com.oppo.unsettledevent")
                    .setPackage("com.oppo.launcher")
                    .putExtra("pakeageName", context.packageName) // 厂商原版拼写
                    .putExtra("number", if (number == 0) -1 else number)
                    .putExtra("upgradeNumber", number)
                context.sendBroadcast(intent)
                return mapOf(
                    "ok" to true,
                    "detail" to "已交给旧版 ColorOS 桌面的角标通道",
                )
            } catch (fallbackFailure: Throwable) {
                return mapOf(
                    "ok" to false,
                    "detail" to "桌面角标没发出去：" + (providerFailure.message ?: "ColorOS 没响应"),
                )
            }
        }
    }

    fun describe(context: Context): String {
        val manufacturer = Build.MANUFACTURER.lowercase()
        val brand = Build.BRAND.lowercase()
        if (!manufacturer.contains("oppo") && !brand.contains("oppo") && !brand.contains("oneplus")) {
            return "这台桌面未公开角标接口；应用内仍会显示真实未读"
        }
        return "用 ColorOS 的桌面角标通道；只在他离开后有真消息时点亮"
    }
}
