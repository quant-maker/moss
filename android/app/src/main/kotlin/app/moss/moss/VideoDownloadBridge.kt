package app.moss.moss

import android.app.Activity
import android.content.ClipData
import android.content.ContentValues
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import android.webkit.CookieManager
import androidx.core.content.FileProvider
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.io.InputStream
import java.io.PushbackInputStream
import java.net.HttpURLConnection
import java.net.InetAddress
import java.net.URI
import java.net.URLDecoder
import java.security.MessageDigest
import java.util.Locale
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.LinkedBlockingQueue

/** Downloads explicitly chosen public media, without a third-party extractor. */
class VideoDownloadBridge(private val activity: Activity) {
    companion object {
        private const val CHANNEL = "moss/video_downloads"
        private const val MAX_URL = 4096
        private const val MAX_PAGE = 2L * 1024L * 1024L
        private const val MAX_VIDEO = 512L * 1024L * 1024L
        private const val PICK_VIDEO = 27341
        private const val MAX_LINK_REDIRECTS = 5
        private const val MAX_COOKIE = 16 * 1024
        private val LOGIN_PAGES = mapOf(
            "douyin" to URI("https://www.douyin.com/"),
            "shipinhao" to URI("https://channels.weixin.qq.com/"),
        )
        private val COOKIE_HOSTS = setOf(
            "www.douyin.com", "www.iesdouyin.com", "channels.weixin.qq.com",
        )
        private val pool = Executors.newSingleThreadExecutor()
    }

    private data class SessionGrant(val platform: String, val host: String, val cookie: String)
    @Volatile private var sessionGrant: SessionGrant? = null

    private val stateLock = Any()
    private val pending = LinkedBlockingQueue<Map<String, Any?>>(4)
    private var channel: MethodChannel? = null
    private class PendingImport(val result: MethodChannel.Result, val saveToGallery: Boolean)
    private var pendingImport: PendingImport? = null

    @Volatile private var activeConnection: HttpURLConnection? = null
    @Volatile private var activeStream: InputStream? = null
    @Volatile private var activeTicket: String? = null
    @Volatile private var cancelRequested = false

    fun attach(engine: FlutterEngine) {
        channel = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
        channel?.setMethodCallHandler { call, result -> handle(call, result) }
        receive(activity.intent)
    }

    /** Sharing or pasting a link never starts a network request or reads the file. */
    fun receive(intent: Intent?) {
        if (intent == null || intent.action != Intent.ACTION_SEND) return
        val uri = intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)
        if (uri != null && uri.scheme.equals("content", ignoreCase = true) &&
            intent.type?.startsWith("video/") == true) {
            pending.offer(mapOf("kind" to "file", "uri" to uri.toString()))
            return
        }
        val text = intent.getStringExtra(Intent.EXTRA_TEXT)
        if (!text.isNullOrBlank() && text.length <= MAX_URL) {
            pending.offer(mapOf("kind" to "text", "text" to text))
        }
    }

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "takePending" -> result.success(pending.poll())
            "cancel" -> result.success(mapOf("cancelRequested" to cancel(call.argument<String>("ticket").orEmpty())))
            "list" -> runAsync(result) { mapOf("videos" to listFiles()) }
            "download" -> {
                val url = call.argument<String>("url")
                if (url == null) return result.error("INVALID_URL", "没有提供链接", null)
                val ticket = call.argument<String>("ticket").orEmpty()
                val saveToGallery = call.argument<Boolean>("saveGallery") == true
                val useSession = call.argument<Boolean>("useSession") == true
                runExclusive(result, ticket) { download(url, ticket, saveToGallery, useSession) }
            }
            "loginPage" -> runAsync(result) {
                loginPage(call.argument<String>("platform").orEmpty())
            }
            "authorizeSession" -> runAsync(result) {
                authorizeSession(call.argument<String>("platform").orEmpty())
            }
            "clearSessionAuthorization" -> runAsync(result) {
                sessionGrant = null
                mapOf("cleared" to true, "siteLogout" to false)
            }
            "importUri" -> {
                val uri = call.argument<String>("uri")
                if (uri == null) return result.error("INVALID_INPUT", "没有收到要导入的文件", null)
                val saveToGallery = call.argument<Boolean>("saveGallery") == true
                runExclusive(result, "import-${UUID.randomUUID()}") { importUri(uri, saveToGallery) }
            }
            "pick" -> pick(result, call.argument<Boolean>("saveGallery") == true)
            "openUrl" -> runIntent(result) { openUrlIntent(call.argument<String>("url").orEmpty()) }
            "share" -> runIntent(result) { shareIntent(call.argument<String>("path").orEmpty()) }
            "saveGallery" -> runAsync(result) { saveOwnedToGallery(call.argument<String>("path").orEmpty()) }
            else -> result.notImplemented()
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != PICK_VIDEO) return false
        val callback = pendingImport ?: return true
        pendingImport = null
        if (resultCode != Activity.RESULT_OK || data?.data == null) {
            callback.result.success(mapOf("cancelled" to true))
            return true
        }
        runExclusive(callback.result, "import-${UUID.randomUUID()}") {
            importUri(data.data.toString(), callback.saveToGallery)
        }
        return true
    }

    private fun pick(result: MethodChannel.Result, saveToGallery: Boolean) {
        if (pendingImport != null || activeTicket != null) {
            result.error("BUSY", "已有文件选择或下载在进行，请先完成或取消它。", null)
            return
        }
        pendingImport = PendingImport(result, saveToGallery)
        try {
            activity.startActivityForResult(
                Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = "video/*"
                }, PICK_VIDEO,
            )
        } catch (e: Exception) {
            pendingImport = null
            result.error("NO_PICKER", "系统没有可用的视频选择器：${humanMessage(e)}", null)
        }
    }

    private fun runAsync(result: MethodChannel.Result, block: () -> Map<String, Any?>) {
        pool.execute {
            try {
                val response = block()
                activity.runOnUiThread { result.success(response) }
            } catch (e: DownloadError) {
                postError(result, e.code, e.message)
            } catch (e: Exception) {
                postError(result, "NATIVE_FAILED", humanMessage(e))
            }
        }
    }

    private fun runExclusive(result: MethodChannel.Result, ticket: String, block: () -> Map<String, Any?>) {
        if (ticket.isBlank() || ticket.length > 128 || ticket.any { it < ' ' || it == '\u007f' }) {
            result.error("INVALID_TICKET", "下载标识为空或格式不正确。", null)
            return
        }
        synchronized(stateLock) {
            if (activeTicket != null) {
                result.error("BUSY", "上一次下载还没结束，请先完成或取消它。", null)
                return
            }
            activeTicket = ticket
            cancelRequested = false
        }
        pool.execute {
            try {
                checkCancelled()
                val response = block()
                activity.runOnUiThread { result.success(response) }
            } catch (e: DownloadError) {
                postError(result, e.code, e.message)
            } catch (e: Exception) {
                if (cancelRequested) {
                    postError(result, "CANCELLED", "已停止这次操作；没有把未完成文件算作视频。")
                } else {
                    postError(result, "DOWNLOAD_FAILED", humanMessage(e))
                }
            } finally {
                closeActiveConnection()
                synchronized(stateLock) {
                    if (activeTicket == ticket) activeTicket = null
                    cancelRequested = false
                }
            }
        }
    }

    private fun runIntent(result: MethodChannel.Result, build: () -> Intent) {
        pool.execute {
            try {
                val intent = build()
                activity.runOnUiThread {
                    try {
                        if (intent.resolveActivity(activity.packageManager) == null) {
                            result.error("NO_ACTIVITY", "系统没有找到能处理这个操作的应用。", null)
                        } else {
                            activity.startActivity(intent)
                            result.success(mapOf("opened" to true))
                        }
                    } catch (e: Exception) {
                        result.error("OPEN_FAILED", "系统未能打开这个操作：${humanMessage(e)}", null)
                    }
                }
            } catch (e: DownloadError) {
                postError(result, e.code, e.message)
            } catch (e: Exception) {
                postError(result, "NATIVE_FAILED", humanMessage(e))
            }
        }
    }

    private fun postError(result: MethodChannel.Result, code: String, message: String?) {
        activity.runOnUiThread { result.error(code, message?.take(500) ?: code, null) }
    }

    private fun humanMessage(error: Throwable): String {
        val value = (error.message ?: error.javaClass.simpleName)
            .replace(Regex("[\\r\\n\\t]+"), " ").trim()
        return (if (value.isEmpty()) error.javaClass.simpleName else value).take(500)
    }

    private fun officialLogin(platform: String): Pair<String, URI> {
        val normalized = platform.trim().lowercase(Locale.ROOT)
        val uri = LOGIN_PAGES[normalized]
            ?: throw DownloadError("UNSUPPORTED_PLATFORM", "只支持抖音或视频号的官方 WebView 登录页。")
        return normalized to uri
    }

    /** This returns navigation metadata only; it never reads WebView cookies. */
    private fun loginPage(platform: String): Map<String, Any?> {
        val (normalized, uri) = officialLogin(platform)
        return mapOf("url" to uri.toString(), "platform" to normalized)
    }

    /** Only an explicit owner tap copies the matching WebView cookie into memory. */
    private fun authorizeSession(platform: String): Map<String, Any?> {
        // A failed re-authorization must not retain an older usable cookie copy.
        sessionGrant = null
        val (normalized, uri) = officialLogin(platform)
        val cookie = CookieManager.getInstance().getCookie(uri.toString())
        if (cookie.isNullOrBlank()) {
            throw DownloadError("SESSION_NOT_AVAILABLE", "官方 WebView 没有提供这个主页的会话；请确认你已亲自完成登录。这不等于账号验证失败。")
        }
        if (cookie.length > MAX_COOKIE || cookie.any { it != ' ' && (it < '!' || it > '~') }) {
            throw DownloadError("SESSION_INVALID", "官方 WebView 会话内容过长或含有不能用于请求头的字符，未复制到下载器。")
        }
        val host = uri.host.lowercase(Locale.ROOT)
        sessionGrant = SessionGrant(normalized, host, cookie)
        return mapOf(
            "authorized" to true,
            "platform" to normalized,
            "host" to host,
            "scope" to "in_memory_official_host",
        )
    }

    /** No cookie lookup occurs before authorization; other hosts remain public. */
    private fun sessionCookie(uri: URI, useSession: Boolean): String? {
        if (!useSession) return null
        val grant = sessionGrant
            ?: throw DownloadError("SESSION_REQUIRED", "本次下载请求了授权会话，但内存授权不存在或已用完，请重新明确授权。")
        val host = uri.host?.lowercase(Locale.ROOT)?.trimEnd('.')
        if (uri.scheme != "https" || uri.userInfo != null || uri.port !in setOf(-1, 443)) return null
        if (grant.host !in COOKIE_HOSTS || host != grant.host) return null
        return grant.cookie
    }

    /** Returns whether cancellation was actually requested for the active ticket. */
    private fun cancel(ticket: String): Boolean {
        val matches = synchronized(stateLock) {
            if (ticket.isNotEmpty() && ticket == activeTicket) {
                cancelRequested = true
                true
            } else {
                false
            }
        }
        if (matches) closeActiveConnection()
        return matches
    }

    private fun checkCancelled() {
        if (cancelRequested) {
            throw DownloadError("CANCELLED", "已停止这次操作；没有把未完成文件算作视频。")
        }
    }

    private fun closeActiveConnection() {
        try { activeStream?.close() } catch (_: Exception) {}
        try { activeConnection?.disconnect() } catch (_: Exception) {}
        activeStream = null
        activeConnection = null
    }

    private fun mediaDir(): File {
        val directory = File(activity.filesDir, "moss/videos").canonicalFile
        if (directory.exists() && !directory.isDirectory) {
            throw DownloadError("STORAGE", "Moss 的视频目录被同名文件占用。")
        }
        if (!directory.exists() && !directory.mkdirs() && !directory.isDirectory) {
            throw DownloadError("STORAGE", "无法建立 Moss 的视频目录。")
        }
        return directory.canonicalFile
    }

    private fun assertSafeUrl(raw: String): URI {
        if (raw.isBlank() || raw.length > MAX_URL || raw.any { it < ' ' || it == '\u007f' }) {
            throw DownloadError("INVALID_URL", "链接为空、过长或含控制字符，请提供正常的公开 http/https 地址。")
        }
        try {
            val upgraded = raw.trim().replace(Regex("^http://", RegexOption.IGNORE_CASE), "https://")
            val parsed = URI(upgraded)
            val scheme = parsed.scheme?.lowercase(Locale.ROOT)
            val host = parsed.host?.lowercase(Locale.ROOT)?.trimEnd('.').orEmpty()
            if (scheme != "https" || host.isEmpty() || parsed.userInfo != null) {
                throw DownloadError("INVALID_URL", "链接格式或协议不对，只会访问公开视频，不访问文件、本机地址或带用户信息的链接。")
            }
            if (parsed.port !in setOf(-1, 80, 443)) {
                throw DownloadError("INVALID_URL", "不接受非标准网络端口的视频链接。")
            }
            if (host == "localhost" || host.endsWith(".localhost") ||
                host.endsWith(".local") || host.endsWith(".lan") || host.endsWith(".internal")) {
                throw DownloadError("PRIVATE_ADDRESS", "阻止了本机或局域网地址，不会下载它们。")
            }
            val addresses = InetAddress.getAllByName(host)
            if (addresses.isEmpty() || addresses.any { isForbiddenAddress(it) }) {
                throw DownloadError("PRIVATE_ADDRESS", "链接解析到了本机、私网或保留地址，已停止访问。")
            }
            return parsed
        } catch (e: DownloadError) {
            throw e
        } catch (e: Exception) {
            throw DownloadError("INVALID_URL", "无法识别或解析这个链接：${humanMessage(e)}")
        }
    }

    /** Best-effort preflight only; validation is repeated for every redirect. */
    private fun isForbiddenAddress(address: InetAddress): Boolean {
        if (address.isAnyLocalAddress || address.isLoopbackAddress || address.isLinkLocalAddress ||
            address.isSiteLocalAddress || address.isMulticastAddress) return true
        val bytes = address.address.map { it.toInt() and 255 }
        if (bytes.size == 4) return isForbiddenIpv4(bytes)
        if (bytes.size != 16 || bytes.isEmpty()) return true
        if ((bytes[0] and 0xfe) == 0xfc) return true // IPv6 unique-local fc00::/7.
        val mapped = (0 until 10).all { bytes[it] == 0 } && bytes[10] == 255 && bytes[11] == 255
        if (mapped) return isForbiddenIpv4(bytes.takeLast(4))
        return false
    }

    private fun isForbiddenIpv4(parts: List<Int>): Boolean {
        if (parts.size != 4) return true
        val a = parts[0]
        val b = parts[1]
        val c = parts[2]
        return a == 0 || a == 10 || a == 127 || a >= 224 ||
            (a == 100 && b in 64..127) ||
            (a == 169 && b == 254) ||
            (a == 172 && b in 16..31) ||
            (a == 192 && b == 168) ||
            (a == 192 && b == 0 && c == 0) ||
            (a == 192 && b == 0 && c == 2) ||
            (a == 192 && b == 88 && c == 99) ||
            (a == 198 && b in 18..19) ||
            (a == 198 && b == 51 && c == 100) ||
            (a == 203 && b == 0 && c == 113)
    }

    private class OpenPage(
        val connection: HttpURLConnection,
        val uri: URI,
        val stream: PushbackInputStream,
        val contentType: String,
        val firstBytes: ByteArray,
        val length: Long,
    )

    private fun openPublic(raw: String, redirects: Int = 0, useSession: Boolean = false): OpenPage {
        checkCancelled()
        val uri = assertSafeUrl(raw)
        val cookie = sessionCookie(uri, useSession)
        val connection = (uri.toURL().openConnection() as HttpURLConnection).apply {
            instanceFollowRedirects = false
            connectTimeout = 15000
            readTimeout = 45000
            setRequestProperty("User-Agent", "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0 Mobile Safari/537.36")
            setRequestProperty("Accept", "text/html,application/xhtml+xml,video/*,application/octet-stream;q=0.9,*/*;q=0.8")
            setRequestProperty("Accept-Language", "zh-CN,zh;q=0.9,en;q=0.6")
            if (cookie != null) setRequestProperty("Cookie", cookie)
        }
        activeConnection = connection
        try {
            checkCancelled()
            val status = connection.responseCode
            if (status in 300..399) {
                val location = connection.getHeaderField("Location")
                closeActiveConnection()
                if (location.isNullOrBlank()) {
                    throw DownloadError("BAD_REDIRECT", "平台返回了一个没有目标的转跳。")
                }
                if (redirects >= MAX_LINK_REDIRECTS) {
                    throw DownloadError("TOO_MANY_REDIRECTS", "链接转跳超过 5 次，已停止。")
                }
                val next = uri.resolve(location).toString()
                // Every hop re-checks the exact grant host and does its own DNS/IP checks.
                return openPublic(next, redirects + 1, useSession)
            }
            if (status !in 200..299) {
                if (cookie != null && status in setOf(401, 403)) {
                    throw DownloadError("HTTP_$status", "使用本次授权会话的请求仍返回 HTTP $status；会话可能已过期或账号无权访问，没有尝试绕过权限。")
                }
                throw DownloadError("HTTP_$status", "公开链接返回 HTTP $status；可能要求登录、验证码、付费访问或已失效，没有尝试绕过这些限制。")
            }
            val length = connection.contentLengthLong
            if (length > MAX_VIDEO) {
                throw DownloadError("TOO_LARGE", "响应超过 512 MiB。本版不留下超出上限的半成品。")
            }
            val input = connection.inputStream
            activeStream = input
            val stream = PushbackInputStream(input, 16)
            val header = readPrefix(stream)
            if (header.isNotEmpty()) stream.unread(header)
            val type = connection.contentType?.substringBefore(';')?.trim()?.lowercase(Locale.ROOT).orEmpty()
            val html = type == "text/html" || type == "application/xhtml+xml" || looksLikeHtml(header)
            if (html) {
                if (length > MAX_PAGE) {
                    throw DownloadError("TOO_LARGE_PAGE", "分享网页超过 2 MiB，已停止读取。")
                }
                return OpenPage(connection, uri, stream, "text/html", header, length)
            }
            if (isVideo(type, header)) return OpenPage(connection, uri, stream, type, header, length)
            throw DownloadError("NOT_VIDEO", "这不是可以直接保存的完整 MP4/MOV/M4V/WebM；不会把 JSON、HTML、播放列表或其他正文改成视频扩展名。")
        } catch (e: Exception) {
            closeActiveConnection()
            throw e
        }
    }

    private fun closePage(page: OpenPage) {
        try { page.stream.close() } catch (_: Exception) {}
        if (activeConnection === page.connection) {
            closeActiveConnection()
        } else {
            try { page.connection.disconnect() } catch (_: Exception) {}
        }
    }

    private fun isVideo(contentType: String, header: ByteArray): Boolean {
        if (!hasVideoMagic(header)) return false
        if (contentType.startsWith("text/") || contentType.contains("json") ||
            contentType.contains("mpegurl")) return false
        return contentType.startsWith("video/") || contentType == "application/octet-stream" ||
            contentType == "binary/octet-stream" || contentType.isEmpty()
    }

    private fun hasVideoMagic(header: ByteArray): Boolean {
        return isIsoBmff(header) || isWebm(header)
    }

    private fun isIsoBmff(header: ByteArray): Boolean {
        return header.size >= 12 && header.copyOfRange(4, 8).toAscii() == "ftyp"
    }

    private fun isWebm(header: ByteArray): Boolean {
        return header.size >= 4 && (header[0].toInt() and 255) == 0x1a &&
            (header[1].toInt() and 255) == 0x45 && (header[2].toInt() and 255) == 0xdf &&
            (header[3].toInt() and 255) == 0xa3
    }

    private fun looksLikeHtml(header: ByteArray): Boolean {
        val text = header.toAscii().trimStart { it <= ' ' }.lowercase(Locale.ROOT)
        return text.startsWith("<!doctype html") || text.startsWith("<html")
    }

    private fun ByteArray.toAscii(): String = String(this, Charsets.ISO_8859_1).trim { it <= ' ' }

    private fun readPage(page: OpenPage): String {
        try {
            val output = ByteArrayOutputStream()
            readChunks(page.stream, MAX_PAGE) { checkCancelled(); output.write(it) }
            return String(output.toByteArray(), Charsets.UTF_8)
        } finally {
            closePage(page)
        }
    }

    private fun readChunks(input: InputStream, limit: Long, onChunk: (ByteArray) -> Unit) {
        val buffer = ByteArray(8192)
        var count = 0L
        while (true) {
            checkCancelled()
            val size = input.read(buffer)
            if (size < 0) break
            if (size == 0) continue
            count += size
            if (count > limit) throw DownloadError("TOO_LARGE", "读取内容超出本次允许的大小，已停止。")
            onChunk(buffer.copyOf(size))
        }
        checkCancelled()
    }

    /** Reads public RENDER_DATA only. Login, CAPTCHA and DRM are not bypassed. */
    private fun publicUrls(pageText: String): List<String> {
        val out = LinkedHashSet<String>()
        val scripts = Regex(
            """<script[^>]*\bid\s*=\s*["'](?:RENDER_DATA|_ROUTER_DATA)["'][^>]*>(.*?)</script\s*>""",
            setOf(RegexOption.IGNORE_CASE, RegexOption.DOT_MATCHES_ALL),
        )
        for (match in scripts.findAll(pageText)) {
            val body = match.groupValues[1].trim()
            val decoded = try { URLDecoder.decode(body, "UTF-8") } catch (_: Exception) { body }
            for (candidate in listOf(body, decoded)) {
                try {
                    val root = if (candidate.startsWith("{")) JSONObject(candidate) else JSONArray(candidate)
                    collectUrls(root, out, 0, IntArray(1))
                } catch (_: Exception) {}
            }
        }
        return out.filter { looksLikeMediaUrl(it) }.take(6)
    }

    private fun collectUrls(value: Any, out: MutableSet<String>, depth: Int, visits: IntArray) {
        if (depth > 64 || ++visits[0] > 20000 || out.size >= 12) return
        when (value) {
            is JSONObject -> {
                for (key in value.keys()) {
                    val child = value.get(key)
                    if (key in setOf("play_addr", "play_url", "download_addr", "url_list", "playApi")) {
                        collectUrls(child, out, depth + 1, visits)
                    } else if (child is JSONObject || child is JSONArray) {
                        collectUrls(child, out, depth + 1, visits)
                    }
                    if (child is String && key in setOf("playApi", "play_url")) out.add(child)
                }
            }
            is JSONArray -> for (i in 0 until value.length()) {
                if (depth > 64 || ++visits[0] > 20000 || out.size >= 12) return
                val item = value.get(i)
                if (item is JSONObject || item is JSONArray) collectUrls(item, out, depth + 1, visits)
                if (item is String && item.startsWith("http", ignoreCase = true)) out.add(item)
            }
            is String -> if (value.startsWith("http", ignoreCase = true)) out.add(value)
        }
    }

    private fun looksLikeMediaUrl(raw: String): Boolean {
        return try {
            val uri = assertSafeUrl(raw)
            val host = uri.host.lowercase(Locale.ROOT)
            val path = uri.path.lowercase(Locale.ROOT)
            val known = listOf(
                "douyin.com", "iesdouyin.com", "douyincdn.com", "bytedance.com", "douyinstatic.com",
                "bytecdn.cn", "bytefcdn.com", "volccdn.com", "zjcdn.com", "amemv.com",
                "channels.weixin.qq.com", "weixin.qq.com", "finder.video.qq.com", "qq.com",
            )
            known.any { host == it || host.endsWith(".$it") } ||
                path.endsWith(".mp4") || path.endsWith(".m4v") || path.endsWith(".mov") || path.endsWith(".webm")
        } catch (_: Exception) {
            false
        }
    }

    private fun download(
        raw: String,
        ticket: String,
        saveToGallery: Boolean,
        useSession: Boolean = false,
    ): Map<String, Any?> {
        val initial = assertSafeUrl(raw)
        if (useSession && sessionGrant == null) {
            throw DownloadError("SESSION_REQUIRED", "本次下载请求了授权会话，但内存授权不存在或已用完，请重新明确授权。")
        }
        var page = try {
            openPublic(initial.toString(), useSession = useSession)
        } catch (e: Exception) {
            if (useSession) sessionGrant = null // An attempted terminal request consumes the grant.
            throw e
        }
        var part: File? = null
        try {
            if (page.contentType == "text/html") {
                val html = readPage(page)
                val addresses = publicUrls(html)
                var lastError: Exception? = null
                var found: OpenPage? = null
                for (address in addresses) {
                    checkCancelled()
                    try {
                        val opened = openPublic(address, useSession = useSession)
                        if (opened.contentType == "text/html") {
                            closePage(opened)
                            lastError = DownloadError("NO_PUBLIC_VIDEO", "公开播放地址又返回了网页，没有把它当作视频。")
                            continue
                        }
                        found = opened
                        break
                    } catch (e: DownloadError) {
                        if (e.code == "CANCELLED") throw e
                        lastError = e
                    } catch (e: Exception) {
                        lastError = e
                    }
                }
                checkCancelled()
                if (found == null) {
                    val reason = lastError?.let { "\n最后一项原因：${humanMessage(it)}" }.orEmpty()
                    throw DownloadError(
                        "NO_PUBLIC_VIDEO",
                        "页面中没有找到可直接保存的视频地址。平台可能要求登录、验证码、付费/DRM 或只给分段播放地址；请用官方保存后导入，不会绕过限制。$reason",
                    )
                }
                page = found
            }

            emitProgress(ticket, 0L, page.length, "downloading")
            val directory = mediaDir()
            val base = "moss-video-${System.currentTimeMillis()}-${UUID.randomUUID()}"
            val temporary = File(directory, "$base.part").canonicalFile
            requireInside(temporary, directory)
            part = temporary
            val digest = MessageDigest.getInstance("SHA-256")
            val prefixBuffer = ByteArrayOutputStream()
            var size = 0L
            var lastProgress = 0L
            try {
                FileOutputStream(temporary).buffered().use { output ->
                    readChunks(page.stream, MAX_VIDEO) { chunk ->
                        digest.update(chunk)
                        size += chunk.size
                        val remaining = 16 - prefixBuffer.size()
                        if (remaining > 0) prefixBuffer.write(chunk, 0, minOf(remaining, chunk.size))
                        output.write(chunk)
                        if (size - lastProgress >= 1024L * 1024L) {
                            lastProgress = size
                            emitProgress(ticket, size, page.length, "downloading")
                        }
                    }
                    output.flush()
                }
            } finally {
                closePage(page)
            }
            if (size == 0L) throw DownloadError("EMPTY_FILE", "对方返回了空文件，没有当成下载成功。")
            if (page.length >= 0L && size != page.length) {
                throw DownloadError("INCOMPLETE_FILE", "实际字节数与响应声明不一致，已丢弃可能截断的文件。")
            }
            val prefix = prefixBuffer.toByteArray()
            if (!isVideo(page.contentType, prefix)) {
                throw DownloadError("NOT_VIDEO", "最终保存的视频头不匹配，已丢弃未通过校验的内容。")
            }
            checkCancelled()
            val extension = if (isWebm(prefix)) "webm" else "mp4"
            val completed = File(directory, "$base.$extension").canonicalFile
            requireInside(completed, directory)
            if (!temporary.renameTo(completed)) {
                temporary.delete()
                part = null
                throw DownloadError("STORAGE", "完整文件已写入临时文件，但无法转换为正式视频。没有谎报成功。")
            }
            part = null
            val saved = if (saveToGallery) {
                emitProgress(ticket, size, size, "saving_gallery")
                galleryResult(completed, page.contentType)
            } else {
                GalleryResult(false, null, null)
            }
            val response = finishDownload(completed, raw, page.uri.toString(), size, digest.toHex(), saved)
            emitProgress(ticket, size, size, "saved")
            return response
        } finally {
            closePage(page)
            part?.delete()
            // One owner grant covers this logical download (including hops/candidates), not later ones.
            if (useSession) sessionGrant = null
        }
    }

    private fun importUri(raw: String, saveToGallery: Boolean): Map<String, Any?> {
        val uri = Uri.parse(raw)
        if (!uri.scheme.equals("content", ignoreCase = true)) {
            throw DownloadError("INVALID_INPUT", "只允许导入系统文件选择器或分享来的 content:// 视频文件。")
        }
        checkCancelled()
        val directory = mediaDir()
        val base = "moss-video-${System.currentTimeMillis()}-${UUID.randomUUID()}"
        val temporary = File(directory, "$base.part").canonicalFile
        requireInside(temporary, directory)
        val digest = MessageDigest.getInstance("SHA-256")
        val prefix = ByteArrayOutputStream()
        var size = 0L
        try {
            val opened = activity.contentResolver.openInputStream(uri)
                ?: throw DownloadError("READ_FAILED", "这个视频文件的读取权限已失效，请重新选择或分享一次。")
            activeStream = opened
            opened.use { input ->
                FileOutputStream(temporary).buffered().use { output ->
                    readChunks(input, MAX_VIDEO) { bytes ->
                        val remaining = 16 - prefix.size()
                        if (remaining > 0) prefix.write(bytes, 0, minOf(remaining, bytes.size))
                        digest.update(bytes)
                        output.write(bytes)
                        size += bytes.size
                    }
                    output.flush()
                }
            }
            activeStream = null
            val header = prefix.toByteArray()
            if (size == 0L || !hasVideoMagic(header)) {
                throw DownloadError("NOT_VIDEO", "这不是可识别的 MP4/MOV/M4V/WebM 视频，未把它导入本地视频库。")
            }
            checkCancelled()
            val extension = if (isWebm(header)) "webm" else "mp4"
            val completed = File(directory, "$base.$extension").canonicalFile
            requireInside(completed, directory)
            if (!temporary.renameTo(completed)) {
                temporary.delete()
                throw DownloadError("STORAGE", "文件已读取，但未能写入本地视频目录。")
            }
            val saved = if (saveToGallery) {
                galleryResult(completed, if (isWebm(header)) "video/webm" else "video/mp4")
            } else {
                GalleryResult(false, null, null)
            }
            return finishDownload(completed, raw, "", size, digest.toHex(), saved)
        } finally {
            activeStream = null
            temporary.delete()
        }
    }

    private class GalleryResult(val saved: Boolean, val uri: String?, val error: String?)

    private fun galleryResult(file: File, mime: String): GalleryResult {
        if (Build.VERSION.SDK_INT < 29) {
            return GalleryResult(false, null, "本地文件已保留；这台旧系统请用分享导出或自行保存，本次没有写入系统相册。")
        }
        var item: Uri? = null
        try {
            val resolver = activity.contentResolver
            val actualMime = when {
                mime.equals("video/webm", ignoreCase = true) -> "video/webm"
                mime.equals("video/quicktime", ignoreCase = true) -> "video/quicktime"
                else -> "video/mp4"
            }
            val values = ContentValues().apply {
                put(MediaStore.Video.Media.DISPLAY_NAME, file.name)
                put(MediaStore.Video.Media.MIME_TYPE, actualMime)
                put(MediaStore.Video.Media.RELATIVE_PATH, "Movies/Moss")
                put(MediaStore.Video.Media.IS_PENDING, 1)
            }
            val target = resolver.insert(
                MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY), values,
            ) ?: throw DownloadError("GALLERY", "系统媒体库无法建立文件。")
            item = target
            resolver.openOutputStream(target)?.use { output ->
                file.inputStream().use { input -> input.copyTo(output) }
            } ?: throw DownloadError("GALLERY", "系统媒体库不允许写入这个视频。")
            values.clear()
            values.put(MediaStore.Video.Media.IS_PENDING, 0)
            if (resolver.update(target, values, null, null) <= 0) {
                throw DownloadError("GALLERY", "视频文件已复制，但系统未完成媒体库提交。")
            }
            return GalleryResult(true, target.toString(), null)
        } catch (e: Exception) {
            item?.let { target ->
                try { activity.contentResolver.delete(target, null, null) } catch (_: Exception) {}
            }
            return GalleryResult(false, null, "文件已保留在 Moss 私有目录；系统相册未保存：${humanMessage(e)}")
        }
    }

    private fun finishDownload(
        file: File,
        source: String,
        actual: String,
        size: Long,
        hash: String,
        saved: GalleryResult,
    ): Map<String, Any?> {
        val row = linkedMapOf<String, Any?>(
            "id" to file.name,
            "name" to file.name,
            "path" to file.canonicalFile.absolutePath,
            "sourceUrl" to source,
            "actualUrl" to actual,
            "bytes" to size,
            "sha256" to hash,
            "createdAtMs" to file.lastModified(),
            "gallerySaved" to saved.saved,
            "galleryUri" to if (saved.saved) saved.uri else null,
            "galleryError" to if (saved.saved) null else saved.error,
        )
        return mapOf("ok" to true, "video" to row)
    }

    private fun listFiles(): List<Map<String, Any?>> {
        val directory = mediaDir()
        val files = directory.listFiles() ?: return emptyList()
        val rows = mutableListOf<Map<String, Any?>>()
        for (file in files.sortedByDescending { it.lastModified() }) {
            try {
                if (!file.isFile || file.extension.lowercase(Locale.ROOT) !in setOf("mp4", "webm")) continue
                requireInside(file.canonicalFile, directory)
                if (file.length() <= 0L || !hasVideoMagic(readPrefix(file))) continue
                rows.add(linkedMapOf(
                    "id" to file.name,
                    "name" to file.name,
                    "path" to file.canonicalFile.absolutePath,
                    "bytes" to file.length(),
                    "createdAtMs" to file.lastModified(),
                ))
            } catch (_: Exception) {
                // An unreadable or suspicious entry is not advertised as a completed video.
            }
        }
        return rows
    }

    private fun readPrefix(stream: InputStream): ByteArray {
        val buffer = ByteArray(16)
        var offset = 0
        while (offset < buffer.size) {
            val count = stream.read(buffer, offset, buffer.size - offset)
            if (count < 0) break
            if (count == 0) continue
            offset += count
        }
        return if (offset > 0) buffer.copyOf(offset) else ByteArray(0)
    }

    private fun readPrefix(file: File): ByteArray {
        file.inputStream().use { input -> return readPrefix(input) }
    }

    private fun requireInside(file: File, root: File) {
        val canonical = file.canonicalFile
        if (canonical.parentFile?.canonicalFile != root.canonicalFile) {
            throw DownloadError("STORAGE", "下载路径不安全，已拒绝访问。")
        }
    }

    private fun safeOwnedFile(raw: String): File {
        val input = File(raw)
        if (!input.isAbsolute) throw DownloadError("INVALID_LOCAL_PATH", "只接受 Moss 返回的绝对本地文件路径。")
        val root = mediaDir()
        val file = input.canonicalFile
        requireInside(file, root)
        if (!file.exists() || !file.isFile || !file.canRead() || file.length() <= 0L ||
            file.name.endsWith(".part", ignoreCase = true) || file.name.equals("index.json", ignoreCase = true) ||
            file.extension.lowercase(Locale.ROOT) !in setOf("mp4", "webm") || !hasVideoMagic(readPrefix(file))) {
            throw DownloadError("MISSING_LOCALFILE", "Moss 中的这份本地视频不存在、未写完或类型校验失败。")
        }
        return file
    }

    private fun openUrlIntent(raw: String): Intent {
        val uri = assertSafeUrl(raw)
        return Intent(Intent.ACTION_VIEW, Uri.parse(uri.toString())).apply {
            addCategory(Intent.CATEGORY_BROWSABLE)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
    }

    private fun shareIntent(path: String): Intent {
        val file = safeOwnedFile(path)
        val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.moss_downloads", file)
        val send = Intent(Intent.ACTION_SEND).apply {
            type = if (isWebm(readPrefix(file))) "video/webm" else "video/mp4"
            putExtra(Intent.EXTRA_STREAM, uri)
            clipData = ClipData.newRawUri("Moss video", uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        return Intent.createChooser(send, "分享这份本地视频").apply {
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
    }

    private fun saveOwnedToGallery(path: String): Map<String, Any?> {
        val file = safeOwnedFile(path)
        val saved = galleryResult(file, if (isWebm(readPrefix(file))) "video/webm" else "video/mp4")
        return mapOf(
            "gallerySaved" to saved.saved,
            "galleryUri" to if (saved.saved) saved.uri else null,
            "error" to if (saved.saved) null else saved.error,
        )
    }

    private fun emitProgress(ticket: String, done: Long, total: Long, stage: String) {
        if (ticket.isEmpty()) return
        activity.runOnUiThread {
            channel?.invokeMethod(
                "downloadProgress",
                mapOf("ticket" to ticket, "done" to done, "total" to total, "stage" to stage),
            )
        }
    }

    private fun MessageDigest.toHex(): String = digest().joinToString("") { "%02x".format(it) }
}

private class DownloadError(val code: String, message: String) : IOException(message)
