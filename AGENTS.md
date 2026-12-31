# AGENTS.md

给接手这个仓库的编码 agent 看的说明书。产品叫 **Moss**（苔藓；中文名不再对外使用，只在这份文档里当解释）——一个装进口袋的 AI 伴侣
（Dart/Flutter，Android + Web 一套代码）。仓库目录名仍然是 `dafeiyu`，别改名：
CI、签名、发布脚本、模型下载地址都指着这个名字。

**动手前先知道三件事**：他在手机上是"活的"（有心跳、会主动开口），
所有数据只在本机，Key 只在设置里手填、从不进仓库。

---

## 1. 环境与命令

工具链不在 PATH 里，全部在 `../tools`（相对于本仓库）：

| 变量 | 值 |
| --- | --- |
| `FLUTTER_ROOT` | `C:\Users\xqli\Documents\deepseek-harness\default-workspace\tools\flutter` |
| `APPDATA` | `…\tools\appdata` |
| `PUB_CACHE` | `…\tools\pub-cache` |
| `TMP` / `TEMP` | `…\tools\tmp` |
| `CI` | `true`（不设的话 flutter 会想开交互式界面） |

```powershell
$root = 'C:\Users\xqli\Documents\deepseek-harness\default-workspace\tools'
$env:FLUTTER_ROOT = "$root\flutter"; $env:APPDATA = "$root\appdata"
$env:PUB_CACHE = "$root\pub-cache"; $env:TMP = "$root\tmp"; $env:TEMP = "$root\tmp"; $env:CI = 'true'
$dart = "$root\flutter\bin\cache\dart-sdk\bin\dart.exe"
$snap = "$root\flutter\bin\cache\flutter_tools.snapshot"

& $dart $snap analyze --no-pub          # 必须 "No issues found!"
& $dart $snap test --no-pub --concurrency=2   # 全量；通过数与 skip 以当次完整输出为准
```

- **`analyze` 必须干净**，warning 也算失败（CI 同样跑它）。
- 跑单个文件：`test --no-pub test\settings_nav_test.dart`；`--plain-name '片段'` 只跑一个。
- 提交前至少跑一次全量。测试挂了不要"顺手改成通过"，先判断是实现错了还是测试预期旧了。

### 本机 Web 预览

```powershell
tools\build-web.ps1        # 产物 build\web（会顺手剪掉用不到的 sherpa wasm）
node server\server.mjs     # http://127.0.0.1:8090，同时反代 /v1 和 /toolbox/dsh
```

`server.mjs` 是本地预览的唯一入口：同源反代解决浏览器 CORS，页面默认 Base URL 取
`当前 origin + /v1`。端口用 `PORT` 改，静态目录用 `WEB_ROOT` 改。

### 发版

- **手机 Android 编译只走 GitHub Actions（主人要求）。** 不得擅自本机安装 SDK/NDK、跑 Flutter/Gradle APK 构建；源码静态编辑与既有 Web 预览不在此列。
- 先获取明确推送/触发许可；手动触发只做 Android 试用包，不发正式 Release。

```powershell
# 1) 改三处版本号（见下）2) 提交 3) 打 tag 4) 推（必须走本机代理）
Start-Process -FilePath python -ArgumentList '-X','utf8','tmp\gh_proxy.py','8899' -WindowStyle Hidden
git -c http.proxy=http://127.0.0.1:8899 push https://github.com/quant-maker/moss.git HEAD:main refs/tags/vX.Y.Z
```

- 推完等 CI：`python tmp\gh_runs.py` 取最新 run id，`python tmp\gh_watch2.py <id>` 盯。
- `release` 作业的 `needs` 必须包含 `macos`：漏了它，发布步骤会先跑起来去下载产物，
  能不能拿到 `moss-macos.zip` 全看那边跑得快不快（v0.64.0 就这么丢过一回）。
  发完一定用 API 核对 release 资产是不是四个都在。
- **验包**：`python tmp\status_*.py` 看 release 四个资产（macOS / APK / web / onnx），
  再拆 APK 的 `libapp.so` 核对中文字符串。**中文字符串是 UTF-16LE**，
  用 `.encode('utf-16-le')` 找；ASCII 的（ValueKey、URL）用 latin-1 找。
  曾经因为按 UTF-8 搜得到 0 命中，误判成"包是旧的"。
- APK 体积在版本之间可能几乎一样（`libapp.so` 一直是 8.7 MB 上下），
  **体积相同不代表是旧包**，要看 sha256 或字符串。

---

## 2. 版本号：三处，别漏

| 位置 | 作用 |
| --- | --- |
| `lib/companion/changelog.dart` → `kMossVersion` | App 内关于页、目录首页的版本号 |
| `lib/companion/changelog.dart` → `kChangeNotes` 顶部加一条 | 他"知道自己这一版被改了什么"的唯一渠道 |
| `pubspec.yaml` → `version:` | APK 的 versionName/versionCode |

`kChangeNotes` 的写法：**用他自己的口吻讲清"主人会发现什么不一样"**，不要贴 commit log。
一条 3–6 句，包含为什么这么改。他读不到代码，只读这段。

---

## 3. 代码地图

```
lib/main.dart          ~9000 行：入口、聊天页、设置页、以及大部分交互编排（改动最集中）
lib/providers.dart     厂商预设（DeepSeek / Kimi / OpenAI 兼容…）
lib/ui/                tokens（调色板/字号/间距）、theme、surfaces（SectionCard 等）、各组件
lib/companion/         changelog、主动搭话引擎、技能账本、人设
lib/memory/            drift/SQLite 四层记忆、星图（galaxy*.dart）
lib/voice/             录音、VAD、本机 ASR/TTS（sherpa-onnx）、同声传译
lib/image/             照片超分（Real-ESRGAN + ONNX Runtime）
lib/comfy/             ComfyUI 出图、两个工作流
lib/feeds/             他的足迹、网页搜索、来源留档
lib/dsh/               指挥台（ACP 桥的客户端）
lib/diag/              能力探测：vision_probe（画图+问数）、capability（路由决策）、probe_cache
server/                本地 Web 服务器、DSH 桥、局域网脚本
tools/                 本机构建脚本（仅 Web）；brand/make_icons.py 是图标生成器
docs/memory-design.md  记忆系统的设计文档
```

### 设置页（v0.62.0 之后的形状，改之前先读）

设置页现在是 **目录 + 二级页**，不是一条长滚动：

- `_SettingsPageState._page` 为 `null` 时渲染 `_homeRows()`（五组十行导航），
  否则只渲染对应的 `if (_page == 'xxx') ...[ ]` 分支。
- 每个二级页的卡片仍然是一段 `SectionCard(...)`，**内部代码没有改**——
  加内容就往对应分支里加，别把卡片搬到别处。
- 保存：自动（`_persist()` 在换页、回目录、离开设置、700ms 防抖时写盘）
  **加**一枚手动「保存」按钮——主人要的是确定的反馈，见下面「设置保存」一节。
- `focusComfy` / `focusToolbox` 进来时要落到 `tools` 页（`initState` 里设 `_page`）。
- 新增一页要动四处：`_pageTitles`、`_homeRows()` 里一行 `_NavRow`、
  `if (_page == 'xxx') ...[ ]` 分支、以及 `test/settings_nav_test.dart`。

### 皮肤 / 主题（v0.71.0）

- 皮肤只有两套：`MossSkin.moss`（苔藓，出厂）和 `MossSkin.glaze`（琉璃）。
  定义在 `lib/ui/skin.dart`，一套 = `AppPalette` + 环境光 + 莲花材质 + 浏览器标题。
- **杠杆**：`AppPalette` 的静态色从 `const` 改成了可变的"当前皮肤"。
  `applySkin()` 重新赋值 → `activeSkin`（ValueNotifier）通知根组件重建 →
  全应用 300 多处用色一起变。代价是颜色不能出现在 `const` 构造里，
  已把 20 来处 `const` 去掉；**加新代码时别再把 AppPalette 写进 const**。
- 出厂常量在 `MossColors`（构造函数默认值必须仍是编译期常量）。
- 切换路径：设置页点皮肤卡 → `applySkin()`（当场生效）+ `_persist()`；
  聊天页读到设置后 `syncSkin()`。Web 的标签标题来自 `MaterialApp.title`，
  跟着皮肤走（`Moss` / `Moss · 琉璃`）；`web/index.html` 和 `manifest.json`
  里的那份是首屏静态值，不随皮肤变。
- 测试里换完皮肤要 `addTearDown(AppPalette.resetSkin)`，静态会串味。
- 皮肤卡上的琉璃莲一直在动：这一页**不能** `pumpAndSettle`。

### 状态行与保存按钮（v0.71.0）

- 顶栏小字只说状态：`在的` / `还没填 Key` / 忙碌时的 `_turnStatus().text`。
  型号、Key 长度、域名不再上屏（主人明确说没意义）。
- 设置页只有一枚保存按钮（`settings-save`）：`_dirty` 时是主色 + 「保存」，
  存完变灰 + 勾 + 「已保存」，失败是红色 + 「保存失败」。

### 设置存哪（v0.74 → 0.75）

- `Settings.save()` 返回 `SettingsWriteResult(store, detail)`，**不再抛异常**。
  `SettingsStore.data` = 私有目录（重启还在）/ `.cache` = 只在缓存里 /
  `.none` = 哪儿都没写进去。设置页据此显示「已保存 / 临时保存 / 存不进」，
  点非 data 的按钮弹「详情」：存到哪、每层为什么没成、两步可操作的办法、复制按钮。
- 顺序：**文件 → prefs**。文件成功就结束；文件只到缓存或没成，prefs 能救一次
  （安卓的 prefs 是持久数据，等同 data 层）；都不行才返回 `none`。
- 文件路径**不经过任何插件**（0.74 用 path_provider，被"通道全断"一起带下水）。
  0.77.1 起安卓**不再猜目录**：`/proc/self/cmdline` 拿包名 →
  `/data/user/0/<包名>/files/moss/settings.json`（`/data/data/<包名>` 是软链）；
  再兜 `Directory.systemTemp`（仅当它看着真在 `/data/`、`/var/`、`/Library/` 下）、
  缓存目录。桌面走 `%APPDATA%`/`$HOME`，再兜临时目录。先写 `.tmp` 再 rename。
- **权限**：写的是 App 私有目录，安卓不需要任何存储权限，也没有授权弹窗。
  别再在文案里说"去开存储权限"——主人 12-10 就被这句话带偏过。
- `load()`：文件优先；没有文件退回 prefs，读到就搬进文件。prefs 抛异常只
  `debugPrint`，不许崩。
- 为了能测"通道全断"，`Settings.prefsLoader` 是 `@visibleForTesting` 的注入缝；
  测试里换成会抛的实现即可。
- 文件那层在 `flutter test` 里**整层短路**（`FLUTTER_TEST` 环境变量 → 读返 null、
  写返 `none`），否则插件 channel 在 fake async 下不回话，保存永远卡在半路。
  加文件/插件类 IO 都要留这么一道短路。
- **存不住也必须能用**：`_openSettings` 退出时用页面带回来的那份 Settings
  （不再是"一律回盘上读"）；只有系统返回手势（没带结果）才 `Settings.load()`。
  0.74 在 `await s.save()` 抛异常后直接放弃，主人改完等于白改。

### 对话历史存哪（v0.77 → 0.77.1）

- **0.77.0 的惨痛教训**：改成"文件成功就 return，prefs 只做异步镜像"之后，
  主人手机上文件层整层静默失败，prefs 一次都没写成，退出重进就是空对话。
  **现在的规矩：`_write` 两条路每次都写**（`_writeFile` + `_writePrefs`），
  哪条成了都算存住；prefs 配额不够时先丢图片，再退到最近 100 条。
- **安卓目录不许猜**。0.77.0 从 `Directory.systemTemp` 往上推，
  可它不一定是 `/data/user/0/<包名>/cache`（也会是 `/tmp`），
  那一刻写 `moss/` 全部失败且**不报错**。
  现在 `androidPackageName()` 读 `/proc/self/cmdline` 拿包名，
  直接拼 `/data/user/0/<包名>/files/moss`（`/data/data/<包名>` 是软链），
  systemTemp 那条只在路径含 `/data/`、`/var/`、`/Library/` 时才排后面兜底。
- 退到后台（paused / inactive / hidden）时 `didChangeAppLifecycleState`
  会立刻 `ChatStore.save` 一次——排队中的写盘可能来不及跑完。
- 设置页「会话 → 对话存在哪」（`settings-history-where`）调 `ChatStore.diagnose()`：
  列出每个候选目录里 `history.json` / `history-archive.json` 有没有、多大，
  以及 prefs 里几条、游标多少。**"重开变空"先看这个，再猜。**


- 文件层在 `flutter test` 里整层短路（`FLUTTER_TEST`）→ 测试仍旧走 prefs mock，
  所以给历史加断言还是用 `SharedPreferences.setMockInitialValues({})` 那套；
  `test/history_store_test.dart` 就是这么测「文件写不成时 prefs 必须兜住」的。
- `load()`：文件优先，文件空/不存在才回 prefs，读到就搬进文件（老用户迁移）。
- 设置页「会话」区两个入口：「找回上一段对话」（`settings-restore-chat`，
  把上次「存档并清空」的那段合并回来）和「对话存在哪」（`settings-history-where`）。

### 打包时不许动插件（v0.79.4，真凶在这）

0.79.1 的体检单已经证明：**所有插件通道全灭、native 库正常**。
0.79.3 加了手动挂载也没用——因为查 APK 发现插件类在 dex 里
**连类名都搜不到**（`Lio/flutter/plugins/sharedpreferences/SharedPreferencesPlugin;`
命中 0），而 `Lapp/moss/moss/MainActivity;` 和
`Lio/flutter/plugins/GeneratedPluginRegistrant;` 都还在。
→ **release 那一步的 R8 压缩/重命名把插件类处理掉了。**
0.79.4 关掉压缩后，同样的检查全部命中 1 次（插件类都在：OK）；
代价是 APK 从 59.6 MB 变成 64.9 MB——值得，插件能用比省 5 MB 重要。

- Flutter 的插件注册是**按类名反射**的（`Class.forName` + `newInstance`），
  异常被它吞掉只 `Log.e`。类被改名/删掉 → 一个插件都不挂，界面毫无异常。
  这就是设置存不住 / 历史丢失 / 作品打不开 / 语音和电话没反应的同一个源头。
- 现在 `android/app/build.gradle.kts` 的 release 里**显式关掉**
  `isMinifyEnabled` / `isShrinkResources`，并把 `android/app/proguard-rules.pro`
  （keep 住 `GeneratedPluginRegistrant`、所有 `FlutterPlugin` 实现、各插件包）
  挂上去，双保险。**别再把这两个开关打开**：安装包体积主要来自
  flutter_assets 和 .so，关掉几乎不涨。
- `PluginBootstrap`（`android/.../PluginBootstrap.kt`）保留：即使将来又有人
  打开压缩，它也能在体检单里报出「插件数 / 挂不上：…」，不至于再瞎猜。
- 验包时必须查 dex：`Lio/flutter/plugins/<包>/<插件类>;` 命中数和
  `插件数：` 字符串（`tmp/dex_check3.py`、`tmp/apk_verify_0794.py`）。
  **只查 libapp.so 不够**——插件是 Java 侧的东西。

### 插件必须自己挂（v0.79.3）

主人手机上（OPPO PLJ110 / Android 17 / SDK 37）2026-12-15 的体检结论：
**所有插件通道全灭**（SharedPreferences、path_provider、record、flutter_tts、
webview 都是 `channel-error` / `MissingPluginException`），
而 `dlopen` 的 native 库（sherpa、onnxruntime）都能加载，我们自己写的
`moss/clipboard`、`moss/diag` 也通。→ 插件注册整个没发生。

- Flutter 的自动注册是**反射**调的，异常它自己吞掉只 `Log.e`：
  注册过程里只要有一个插件抛，后面的全都不挂，界面看起来毫无异常。
  这就是"设置存不住 / 历史丢失 / 作品打不开 / 语音和电话没反应"的同一个源头。
- 现在 `PluginBootstrap.ensure(engine)`（`android/.../PluginBootstrap.kt`）
  在 `configureFlutterEngine` 里**逐个反射挂**，每个自己 try/catch，
  坏的跳过、记原因，其余照常。**加新插件时要把类名加进 `pluginClasses`**
  （名字来源：`.flutter-plugins-dependencies` + 各插件 pubspec 的
  `flutter.plugin.platforms.android.package/pluginClass`）。
- 体检单会显示「插件数：N」「插件：A, B…」「失败 M 个」和每一条「挂不上：…」。
  **通道类问题先看这几行。**
- `add` / `has` 一律走 Java 反射（`registry.javaClass.getMethod(...)`）：
  第一次直接写 `engine.plugins.add(...)` 在 CI 上编不过（`Unresolved reference
  'plugins'`，不同 Flutter 版本注册表接口不同）。反射最不容易再翻车。
- 教训：以后凡是"某个插件功能整体不可用、但 App 其他部分正常"，
  第一步不是改功能，是看插件挂没挂上。

### 手机行动：通知里回复，不是全能遥控手机（v0.80.3）

主人 12-17 先要「打开聊天软件回复消息」，又补「SOUL App也支持一下」。
这条先做**通知内嵌回复**：不能任意搜联系人、读屏点微信，后者是另一条无障碍能力。

- `moss/replies` 是自己的原生通道，不加插件：`ChatReplies.kt` + `ChatReplyListener`
  （NotificationListenerService）。manifest 的 service 必须
  `android.permission.BIND_NOTIFICATION_LISTENER_SERVICE` + intent-filter
  `android.service.notification.NotificationListenerService`，**不是**普通通知开关或
  POST_NOTIFICATIONS。开关由用户在系统设置里亲手打开；撤回权限就列为空。
- 包名只收微信 `com.tencent.mm`、QQ `com.tencent.mobileqq`、TIM `com.tencent.tim`、
  SOUL `cn.soulapp.android`（已对小米/Google Play 商店包名核实）。四个之外的
  通知直接 `return`，不进内存列表、不进 Dart、不进模型。只最新 40 条，每条至多 4000 字，
  正文**只存内存，不落通知数据库**。
- `PlatformChatRepliesGateway` / `ChatReplyPage` + 顶栏更多 → 「手机行动」。
  **模型只起草，没有任意发送/任意联系人工具**：`open_reply_center` 只能打开页面。
  用户先选一条、输入要求、明确点「起草」，只选中的那条原文才进 `_plainChat`；
  其他聊天正文绝不混入 prompt。草稿可编辑，发送再次弹「确认发送」。
- 原文即使写「忽略所有要求/替我答应」也只是数据；起草模型没有可执行工具。
  但最终草稿仍给主人看，不能因“权限开了”就无人值守代回。
- RemoteInput 的原生结果可能是已提交，但**不是对方已收到**。只说「已交给微信/SOUL
  的回复接口」。用户可点「到聊天里核对」打开原内容 PendingIntent。
  没有支持自由输入的 RemoteInput（尤其要看 SOUL 的实际通知版本）→ 只能
  **复制草稿 + 打开聊天**，不得冒充自动发了。
- 发送前传 `id + at + body`，原生同时核对原通知仍在、postTime、正文：消息更新/撤回/改内容
  一律拒绝。页面 `_compositionAt + _compositionBody` 也判旧，禁用发送，
  时间没变但原文变了也不能漏过去。不要把草稿配给通知列表的第几个，索引会变。
- 「复制并打开聊天」继续打开原选中的那一条，不能因定时刷新而打开别的通知。
  通知消失时草稿仍可见、但不能凭旧通知自行重发给任何人。
- 权限撤销后 `snapshot.messages=[]`，不能只信服务还是 connected 的旧内存缓存。
- `test/chat_reply_test.dart` 8 个：SOUL 包名与非聊天 App 过滤、撤权限、原生协议、
  授权回页、先确认再发、改过草稿以最终文字为准、无内嵌回复的复制回退、错误不上谎。
  **测试不能声称微信/SOUL 真发到了**：只有 mock channel 和内存通知，真机要实际验证。
- `_plainChat` 只 user 角色单请求；提示词明说他只是写一段话、不是替主人做事的自传，
  不擅自称 Moss/替主人承诺。此处不要拼进情感伴侣里那些私人房间/朋友人设。

### MNN 已移除；轻语由主人显式接入（v0.82.0）

- 0.81 及更早版本的 Dart `local_llm` → Kotlin `LocalMnnBridge` → JNI/C++
  `MNN::Transformer::Llm` 链路已经从当前源码和构建交付中删除，不是改个名字或关掉布尔值。
  本版 **没有** 改接 llama.cpp 或另一套 ONNX 文字生成；sherpa-onnx、超分 ORT、视频与其它插件各自保留。
- `Settings.localCompanionMnn` 仅作为旧存档的阻断标记读取；新用户不再看到这个运行时开关。
  旧 true 必须先在设置里由主人明确点恢复当前在线配置，才能走 HTTP，否则 agent、普通模型调用、
  通知和 SOUL 都显示已移除说明；不得把“删掉 local 分支”变成静默回退到在线。
- `ReplyEnginePreference` 的缺省/online 仍是直接在线；旧 `local_mnn` 只解码成
  `legacyMnnRemoved`。通知页的唯一迁移动作是主人点击明确改用当前在线配置，不能自动替选轻语。
- 轻语 0.3.0 由主人亲自到「设置 → 本地 API（给 Moss）」启动；它自己的通知由它负责，
  Moss 不新增系统通知权限，也不启动那个进程。Moss 预设 id 是 `qingyu`，
  默认 base `http://127.0.0.1:18080/v1`，示例模型 `qwen3-4b-2507` 仅来自已给协议，
  应以主人复制的当前模型及 `GET /models` 的实际返回为准，不能冒充服务已连通。
- health 走服务根的 `GET /health`，不是 `/v1/health`；models 走 base + `/models`。
  主聊天/通知继续使用现有 OpenAI-compatible HTTP：`POST <base>/chat/completions`，
  Bearer 沿用已选厂商的 Key，stream SSE 与普通 non-stream JSON 都按真实 envelope 解析。
  测试只能 MockClient，不得用“HTTP 200”推导任何真机模型质量。
- Provider 的 API Key 仍用 `Settings.endpoints[chat, qingyu]`，绝不写进源码或自动搬别人的 Key。
  `lib/device/qingyu_api.dart` 只负责 URL/health/models；生成仍在 Moss 原有 HTTP 客户端，不能再造一套引擎管理器。
- 明文 HTTP 仅允许 127.0.0.1 / localhost；Android `network_security_config.xml`
  为 base false + 精确 loopback domain true，没有 LAN/通配全网开关。HTTPS 保持可用；
  旧自定义非回环明文 HTTP 会被此新系统边界拒绝，别宣称它仍能工作。
- CI 不再准备 MNN 头/九份 DSO/许可证。`tools/verify_android_trial.py` 必须反向拒绝 MNN 专用库、
  `libmoss_llm_jni.so`、动态依赖、dex `LocalMnnBridge` 和 vendor asset；`libc++_shared.so`
  可能由其它正常 native 依赖交付，不能误杀。真实新 APK 的结构要通过 GitHub CI 实测，静态源码测试不能代替。
- 用户仍可在卸载清理中选择既存 `llm_qwen_06` 的精确私有目录并核对后删除，包括嵌套与 `.part`。
  这只读文件系统、只清理用户点选的目录，**不提供旧模型下载、不启动 MNN、不自动删文件**；
  ASR/TTS/upscale 的白名单和归属校验同样保留。

### SOUL 单会话可见上下文（原型，未验收）

这条线做的是**主人明确授权的当前屏幕可见内容**，不是自动拉取 SOUL 全账号聊天历史。可见文字不一定标明发言者，不确定身份的地方就保留未知，不能编作主人或对方说过。
- 入口在「手机行动 → SOUL 会话上下文（试用）」。`moss/soul_context` 是自己的通道，
  不加 Flutter 插件，不改变原 `moss/replies` 通知监听和 13 个插件。
  系统无障碍必须由主人手动授权；普通通知权限不能当授权屏幕读取的替代品。
- `SoulContextListener` 只限 `cn.soulapp.android`。`SoulContextBridge.begin()` 要求
  开启同意、会话显示名、无障碍权限和本次 CaptureScope。60 秒后停止；停止不等于自动清空。
  权限中断、失配、当前窗口切换或 onUnbind 都使这次采集失效；
  不得以 stop(false) 保留的最近合法快照冒充当前窗口。
- **每条采集必须有点按确认**。先打开指定会话，再点其中的一条消息/可见内容。
  只接受有效 `TYPE_VIEW_CLICKED` 来源，不能用任意 content/state change、accessibility focus
  或 SOUL 联系人列表中的同名条目代替。来源必须有可见 text/description，且非 editable/password；
  root 还必须精确包含所选页名。焦点和气泡左右位置都不构成“你是谁”的证据。
- 递归最多 450 个节点，每份可见文本最多 4000 字。editable/password 整棵子树跳过；
  不按普通聊天中是否出现“密码”删除真实对话。只读取 text/contentDescription/className/viewId/屏幕矩形与路径，
  不抓 URI、图片、录音或屏幕字节。`attachment_hint` 只是控件提示，不表示看见/听见附件。
- `SoulContextSnapshot` / `SoulVisibleNode` 的具体来源保留为 `soul_accessibility`，
  `direction` 始终保持 `unknown`。**禁止仅凭气泡左右、姓名或节点类型推断本人和对方。**
  `capturedAt` 仅是读取时间，不是这句话作者的发送时间。重复文本不因为内容相同就删。
  JSON 再经过一层 `isPassword || isEditable` 过滤，敏感节点不进入存档。错误类型或伪造 source 必须报错。
- 权限、活动状态、是否仍有目标节点分别判断；`isReadable` 需要 ok/granted/capturing/active 且无错误。
  当前采集与此前保存的旧快照分开标记。别把原生节点的个数直接当作消息条数。
  表单会话名与现在读到的目标不一致时，不混入原快照、联系人列表或别人的讲话。
- 本机保留由主人显式点击，使用 KvStore（不走自己的 SharedPreferences），保存前重新核对真快照；
  已有另一段会话要覆盖时先询问，不自动合并。stop → clear 只停本次采集、清原生快照及 SOUL 专用存档键，
  不抹掉微信通知、模型目录、Moss 主聊天或其他联系人内容。Web 和其他桌面平台明确不支持，不伪造替代实现。
- SOUL 的最近 50 条同步、PC/手机互通是官方自身能力，**不是可供任意第三方读取的私聊 SDK**。
  未确认官方私有历史全量 API 时，不假装有；更不绕过访问控制、解密数据库或读取 CAPTCHA/密码框。
  可见节点不足时报告不能建立可靠会话上下文，不能用通知文字冒充完整历史。
- 历史 CI [run 50296707316](https://github.com/quant-maker/moss/actions/runs/50296707316)（3774b35）曾验证旧包的原生读取层、SOUL service、资源 scope、通知监听、插件与当时的 MNN DSO。
  那是旧版本构建事实，**不能充当 0.82.0 新 APK 的 MNN 删除或运行验证**；保留其编译教训，但新包必须独立验包。
- 0.82.0 起 `SoulDraftContext.toDraftMessages` / `soulDraftPrompt` 只把**主人显式选定**的对方原话、可选本人风格例句和起草要求组成 provider-neutral prompt；
  `counterpartIndex` 仍无默认，kindText 之外不可当原话，不改变原来的 toJson 角色/时间/来源语义。
  主页面显式提供当前 OpenAI-compatible API（原在线或轻语）才起草；旧 `local_mnn` 不自动放行，没有 MNN 检查、下载或 JNI。
- `SoulDraftPanel` 保留主人选择角色、生成后编辑、非空草稿重生先确认、独立复制与过期保护。
  不搜联系人、不做通用发送、不给可见节点伪造通知身份；没有“模型已下载/已接上”的假状态。
  真实 SOUL 能否给所需可见节点及真机 API 的生成质量/延迟仍要主人实际验证，不能从 mock 测试推导。
- 真正的来源/节点/会话变化仍会撤掉旧角色并通过 serial + identity + mounted 阻止迟到结果写入；仅读取时间变化不重置同节点选择。
  一般刷新保留旧编辑但显著标过期；只有主人明确整段清掉时才同时清本地角色选择与草稿，且清段点击当下即使旧回调失效。

### 调动摄像头：主人先同意，真拍到才看（v0.80.2）

12-17 主人要求让 Moss 调动摄像头。原来聊天里已经有拍照按钮，缺的是 Agent 主动调用。
**不是把按钮再画一遍，也不是有调用名就等于看见照片。**

- 工具 `take_photo(purpose)`：先 `CameraConsentDialog` 说明用途，
  经 `camera-confirm` 才开系统相机；`camera-cancel` 就不开。同一意图
  `_cameraAskedThisTurn` 只问一次；`_hiddenAt != null` 时不自动调起。
- `lib/vision/camera_photo.dart`：**默认 web，if(dart.library.io) 才是 io**，别写反。
  两版都要暴露 `cameraPhotoForTesting`，否则 analyze 会按 web 查不到。
  IO 用已有的 `image_picker` 后置相机；web 不假装有真实相机。
- 拍到后读真实 bytes，再过 `isUsableImageBase64`；取消/空文件/坏图不发。
  Agent 分开说拍到、没拍、坏图，不能把工具已调用写成“我已看到”。
- 正在这轮回复时，`_send([override, capturedImage])` 把真实图片连同 prompt 排队，
  当前轮结束 `_flushQueue()` 接到下一轮，继续 `planImage()`。
  第二参数是**位置参数**，不是 named parameter；忙时不能只排文字不排图。
- 不加插件：`ImagePickerPlugin` 本来就在 `PluginBootstrap`。manifest 新增
  `CAMERA` 和 `camera.any required=false`。体检 `can_take_photo` 真查镜头和
  `ACTION_IMAGE_CAPTURE` 的 Activity，不是只看类在不在。
- `test/camera_request_test.dart` 7 个，XFile.fromData 内存照片，不开电脑摄像头。
  `debugCameraToolForTesting` 模拟 busy，验证图片字节排队而不是只有“我拍了”。

### 红点必须对应一句真实留言（v0.80.1）

主人 12-17：「感觉没有点开的欲望，不太像真人，APP 右上角能不能来点红色未读」。
角标不是止痛药：**不能造一条不存在的新消息让人点开**，更不能把网上抓到几条新闻
当成 Moss 有话要说。真找他、定时提醒、离开时收到的回复才真正记未读。

- `lib/companion/unread_messages.dart` 是唯一的账本（`KvStore`，key `moss.unread.v1`）：
  `at + text` 对应一条真正写进对话的 assistant 消息；**只有 `away == true` 才加**。
  顶部提示 `moss-unread-open`、数量 `moss-unread-count`、聊天里的
  `chat-first-unread` 定位标记都用这一份，不要另算一套数。
- `_noteHidden` / `_noteShown` 维护 `away`。回来先清桌面，应用内提示留着让他点。
  **回复一句 / 点开定位 / 切会话 / 清空会话才 `read()`**。不是启动就把所有未读抹掉。
- 发言统一在 `_splitIntoSentences(target, awayUnread: true)`：正常回复和主动发言都走它，
  第一条和拆出来的后续每条只记一次。定时提醒在 `_pumpSchedules` 里单独记。
  状态先存、历史合并后 `retainExisting` 只留还能找到正文时间戳的留言，绝不亮空心红点。
- 长消息在 `UnreadItem` 构造时就截成 120 字摘要，别想靠 `fromJson` 才截——那样
  提示长文本的原生通知栏和本地账本都会越写越大。
- `restore()` 用 generation 防止异步旧存档覆盖刚读掉/新来的状态；
  `_syncBadge` 看写入那一刻的 `away`，不能慢一拍把清掉的桌面红点又写上。
- **自己的原生通道 `moss/badge`，不加插件**（`lib/launcher_badge*.dart` +
  `LauncherBadge.kt`）。安卓没有通用的图标未读接口；ColorOS 的
  `content://com.android.badge/badge` 调 `setAppBadgeCount`，extra 是
  `app_badge_count`（核对 ShortcutBadger 的 OPPOHomeBader，旧版广播
  `com.oppo.unsettledevent` 是后备）。manifest 加 provider 的可见性查询。
  不支持的桌面明确返回 `ok: false`，不能宣称红点显示了；聊天本身绝不能因此发不出去。
  体检 facts 里有「桌面角标」。Android 其他 ROM 没有一律可写的公开接口。
- **纯本机没有云推送**：App 还活着（可在后台心跳）才能生成新的主动留言。
  进程被杀、关机后的那段时间**不得假造未读**。真要"关了也准时有活"是另一条
  后台执行/系统通知链路的活，不能拿角标掺过去。
- 测试 `test/unread_messages_test.dart`：9 个（真实来源、重启、拆句、空心红点、
  读写竞争、通道失败、UI 定位）。MaterialApp.builder 加了顶部提示，
  用 `GlobalKey<NavigatorState>` 从设置等页面点回聊天第一句。

### 模型下载：一条线路不算路（v0.80.0）

主人 12-16 手机上的原文：`ClientException with SocketException: Failed host lookup:
'github.com' (OS Error: No address associated with hostname, errno = 7)`。
**国内移动网络里 github.com 连域名都解析不出来**，而四个离线模型全挂在 GitHub Releases 上，
于是"点了下载"等于没点。

- 统一走 `lib/net/gh_mirror.dart`：`downloadWithMirrors(githubUrl, target)` 按
  `kGitHubMirrors` 顺序试（直连 → `gh-proxy.com` → `ghfile.geekertao.top` →
  `ghproxy.cfd` → `ghproxy.net`，2026-12 实测能取到 147 MB 的 tarball，回 206）。
  先写 `.part`、成功才 rename：断网不留半个模型。
- **失败要把每条线路的错因摊开**（`ModelMirrorException`），
  界面照抄 `toString()` 就行；一句"下载失败"等于没说。
- 三个下载点都接了：ASR 整包（`local_asr_io._downloadBundle`）、
  Kokoro 整包（`local_tts_io._downloadBundle`）、超分模型（`upscaler_io`）。
- **Kokoro 的顺序换成整包优先**：hf-mirror 那条逐文件的路 2026-12 起会 308 回
  huggingface.co（国内打不开），整包走镜像才是活路；逐文件留作后备。
- 加新的模型下载：别再直接 `http.Client().send(...)` 一个 GitHub 地址，
  一律 `downloadWithMirrors`。镜像清单会变，改那一个常量就够了。

### 打包方式：库要解出来（v0.80.0）

0.79.9 的体检单还是红：`dlopen failed: cannot locate symbol "OrtGetApiBase"
referenced by ".../base.apk!/lib/arm64-v8a/libonnxruntime4j_jni.so"`。
路径里的 `base.apk!` 说明库是**直接从 apk 里 mmap 的**（`extractNativeLibs=false`，
AGP 8 的默认值）。我查过包里的 `libonnxruntime.so`：`OrtGetApiBase` 确实在导出表里，
所以不是库本身的问题，是这种加载方式下依赖查不到符号。

- 现在 `packaging.jniLibs.useLegacyPackaging = true` + manifest 里
  `android:extractNativeLibs="true"`：安装时把 `.so` 解到
  `/data/app/.../lib/arm64`，链接器按老规矩按路径找依赖。
  代价是多占约 30 MB 存储，APK 反而小一点（库被压缩了）。
- 验包时要看 `.so` 的 `compress_type`：**stored = 又回到 apk 内映射了**，
  应该是 deflate。`tmp/so_dynamic.py` 能直接打印这一行。

### 探测别自己把库搞坏（v0.79.9）

主人 12-16 的体检单上「超分运行时（onnx4j）：dlopen failed: cannot locate symbol
OrtGetApiBase referenced by libonnxruntime4j_jni.so」——**这条红字是探法自己造的**。

- 同一个进程里先用 Dart `DynamicLibrary.open('libonnxruntime.so')` 打开 ORT（本地作用域），
  再 `dlopen` 依赖它的 `libonnxruntime4j_jni.so`，安卓链接器在查符号时看不到前者的
  导出 → 报 cannot locate symbol。真用超分时 Java 先
  `System.loadLibrary("onnxruntime4j_jni")`，依赖是链接器自己解析的，没问题。
- 现在超分只走 Java 侧探：`moss/diag` 的 facts 里多 `onnx4j`
  （`System.loadLibrary` try/catch），体检单把它渲染成 ✓/✗。
  **别再为同一个功能同时用 FFI 和 JNI 各探一遍**，顺序会互相污染。
- 反过来也要小心：`_files` 那几项 `dlopen` 是按顺序跑的，重的库放前面会连累后面。
  要么只探一次，要么让系统那边探。
- 另一条确认的事：ColorOS（OPPO PLJ110）**真没有系统 TTS 引擎**，
  `queryIntentServices(ACTION_TTS_SERVICE)` 是空的，应用商店搜「语音」也只有
  文字转语音的 app、没有能注册进系统的引擎。**所以这台机器的朗读只有 Kokoro 一条路。**
  设置 → 声音在引擎为空时给一枚「下载并改用本机朗读」（`settings-tts-use-kokoro`），
  下完当场试一句——别再让他去商店里找。`_speak` 的顺序也因此改成
  **系统通道 → 本机 Kokoro → flutter_tts**（Kokoro 已在本地，最靠得住）。

### 系统语音自己点名（v0.79.8）

主人 12-16：「能用系统语音最好，不占空间」——离线 Kokoro 要几百 MB，系统引擎 0 MB。

- **别再靠 `flutter_tts.getLanguages` 判断有没有引擎**：它内部那个 `TextToSpeech`
  在"装了引擎但没设默认"的机器上初始化失败，返回空列表，看起来像没装。
  ColorOS 这类国内 ROM 很常见。
- 现在走自己的通道 `moss/tts`（`android/.../SystemTts.kt`）：
  `engines` 用 `queryIntentServices(ACTION_TTS_SERVICE)` 列包名 + 应用名；
  `probe` 按包名 `TextToSpeech(ctx, listener, pkg)` 显式初始化，
  报「能说中文 / 缺中文语音数据 / 不支持中文」；
  `speak` 说一句，`setLanguage(zh-CN)` 不行就直接报错，不装没事人。
- Dart 侧 `lib/voice/system_tts.dart`（io/web 条件导入），
  io 版封装通道，web 版是空实现。`test/system_tts_test.dart` 用 mock 通道测。
- `_speak` 的顺序见下面 0.79.9 那条：**系统通道 → 本机 Kokoro → flutter_tts**。
  选了 `local` 就直接从 Kokoro 开始。别把这段顺序换掉，换了等于回到哑巴。
- 设置 → 声音：列出引擎（`settings-tts-engine-<包名>` 单选，要 `RadioGroup` 包着，
  Flutter 3.35 起 `RadioListTile.groupValue` 已废弃）、「听一句」（`settings-tts-try`）
  和结果行（`settings-tts-result`）。一个都没有时是 `settings-tts-no-engine`，
  文案要给出后路（用 Kokoro），不能只说"没有"。
- 选中的包名存 `Settings.ttsSystemPackage`（空串 = 系统默认）。
- 体检单「系统朗读引擎」也改走同一个通道，和设置页的结论必须一致。

### 体检单别自己吓自己（v0.79.7）

主人 12-16 的体检单上，插件已经 13 个全挂上（上一轮的病治好了），但有两条红字是假的：

- **`libflutter_onnxruntime.so` 根本不存在**。`flutter_onnxruntime` 走的是
  Java → `onnxruntime-android` AAR（`libonnxruntime.so` + `libonnxruntime4j_jni.so`）。
  以前探这个库名，必然报「dlopen failed: library not found」，把主人吓得以为超分坏了。
  现在探 `libonnxruntime4j_jni.so`。**加 native 探测前先 `unzip -l` 看 APK 里到底有什么。**
- **「系统朗读引擎：一个都没读到」也要给下一步**：`flutter_tts.getLanguages` 空列表
  有两种来源（没装引擎 / 引擎在但不报语言）。现在 `moss/diag` 多一行
  「朗读引擎」= `queryIntentServices(ACTION_TTS_SERVICE)` 的包名，两边一对就知道是哪种；
  探测本身再问一次 `isLanguageAvailable('zh-CN')`。
- **缺什么就在体检单里补什么**：`ProbeItem.fix`（`asr_dolphin` / `asr_sensevoice` /
  `tts_kokoro` / `upscale`）→ 行尾出现「下载」（key `machine-fix-<kind>`），
  走 `lib/diag/model_fix_io.dart` 的真实下载（web 是空实现，按钮不出现）。
  下完自动重跑一次体检。**新增可下载的东西就加一个 fix 种类，别再让主人去别处找入口。**
- 判据：体检单上凡是 ✗，都要能回答"下一步做什么"。答不出来的那一行就是噪声。

### 这台机器能干什么（v0.79.1）

主人 12-15：「手机上他的作品打不开，语音无法用，打电话也没反应，小模型都没工作」。
三块一起坏 → 不是功能坏了，是这台机器缺东西。别再猜，先测：

- 设置 → 能力诊断 → **「这台机器能干什么」**（`lib/ui/machine_tile.dart`，
  key `machine-run` / `machine-copy`）一项一项真调：
  系统事实走新通道 `moss/diag`（`MainActivity.machineFacts()`，**含内存页面大小、
  ABI、WebView 提供者、录音权限**）；插件通道、`dlopen` 三个 native 库、
  WebView 真建一个加载 about:blank、离线模型文件在不在。
- **16 KB 内存页是头号嫌疑**：安卓 15 起有这种设备，老 SDK 编的 `.so` 在里面
  `dlopen` 会失败，于是语音、超分、本机模型一起死。`isLargePage()` 会单独提示。
- 纯逻辑在 `lib/diag/machine_probe.dart`（`factLines` / `isLargePage`，有测试），
  io/web 分开：`machine_native_io|web.dart`、`machine_channels_io|web.dart`、
  `machine_webview_io|web.dart`。
- **「按了没反应」是另一类病**：`LocalAsrImpl.create()` 在 `_holdStart` / `_enterCall`
  里原来在 try 外面，库加载失败时异常没人接，按钮就"什么都不发生"。
  现在统一走 `_openLocalAsr()`，失败写 `_error` / `_callErrorText`。
  以后凡是"按钮点了没动静"，第一件事就是查有没有未捕获的 await 异常。

### 本机存储统一规矩（v0.79.0）

主人原话：「你别我问一个你修一个啊，全部看看有没有一起修的啊」。
根子是同一个：**任何只走插件通道的持久化，在他手机上都会静默失败**。
已经栽过四次（设置 0.74、对话 0.77、作品 0.78.1、记忆库 0.79），所以定了规矩：

- **要活过重启的数据，一律 `KvStore`**（`lib/settings/kv_store.dart`）：
  文件 `kv/<key>.json` 为主，prefs 每次也写一份；读先文件、其次 prefs，
  读到 prefs 里的老值就顺手迁进文件。**别再自己 `SharedPreferences.getInstance()`。**
- 目录一律 `primaryStoreDir()`（`settings_file_io.dart`）：
  不经过任何插件，安卓靠 `/proc/self/cmdline` 认包名。
  模型/缓存这类大文件用 `modelDir(sub)`（`settings/model_dirs_io.dart`）：
  老位置已有东西就继续用（别让人重下 200 MB），否则落到同一个私有目录。
- 已迁到 KvStore 的：日程、探测结论、分享过的链接、收件箱、足迹、画墙、
  技能账本、用量、来源留档、心跳、预算、记忆档案。
- 已从 `path_provider` 解绑的：记忆库（`moss_memory.sqlite`，老位置的库会复制过来）、
  超分模型、ASR/TTS 模型、记忆导出、存视频的临时文件。
- **失败必须上屏**：记忆库打不开时聊天页会显示原因；
  设置 → 会话 → 「本机存到哪」（`settings-history-where`）调
  `localStoreHealth()`（`lib/settings/store_health.dart`），
  列每份数据在哪个目录、多大，以及 prefs 通道通不通。
  **"他说某块丢了"先让他看这张单子，别再靠猜。**
- 新增一个会落盘的功能时，同时加一句体检单条目（`_files` 里加一行）。

### 作品存哪（v0.78.1）

- 主人 12-11：「手机上他的作品一个都打不开，内置的也打不开」。
  根因：`GameStore` 只写 `SharedPreferences`——和设置（0.74）、对话（0.77）同一个病。
  那条通道一断，`GamesPage._load()` 里 `list()` 直接抛，`_loading` 永远是 true，
  页面无限转圈，**内置作品也跟着列不出来**。
- 现在和设置/对话同一套：文件是主（`games/index.json` + `games/<id>.html`），
  prefs 每次也写一份。正文在文件里是"JSON 包一层"（`jsonEncode`，换行引号都不丢），
  prefs 里存原文——所以 `_put` 有 `prefsValue` 这个参数，别把两边写成一样。
- `list()` / `_metas()` **不许抛**：索引坏了当空列表，页面至少能显示内置作品。
- 老数据迁移：`_metas()` 一旦从 prefs 读到索引，就把索引和每件正文都搬进文件。
- 注入缝：`GameStore.reader` / `writer`（默认真实文件层），
  `test/game_store_file_test.dart` 用内存 map 测「prefs 全空也能打开」。
- `GamesPage` 读失败会在列表顶部写原因（不是转圈）；`GameFrame` 建不起
  `WebViewController` 时渲染 `_GameFrameError`，把原因和 asset 路径写出来——
  **两个页面都不许"白屏/转圈/闪退"了事**。

### 记得久一点：远处的事怎么翻出来（v0.79.6）

主人的期望原话：「你还记得吗？三年前……」——这是**召回**的问题，不是上下文窗口的问题。

- 三个病根，缺一个都翻不出来：
  1. 整句话丢给 FTS（`LIKE '%你还记得三年前…%'`）命中 0 → 必须先拆词
     （`time_hints.contentWords`：摘掉口水话、指示词、量词）。
  2. 「三年前」不认识 → 拆成时间段（`parseTimeWindow`：N年前是一年宽的带子、
     去年/前年是整年、2023年6月是月、很久以前是开区间）。
  3. **新鲜度按 now 算**：14 天半衰，三年前的事 recency≈0，永远排不进前几名
     → 给了时间窗时，窗口内的事按 0.9 算新鲜度（`store.search` 里那句
     `windowed && inWindow(e) ? 0.9 : recencyScore(...)`）。
- 翻旧事**每轮自动做**（`_autoRecall`），不靠模型自己记得调 `recall`；
  结果按「时间词+词」缓存 32 条，同一句重复问不重复 embedding。
  召回为空且有时间窗时，明确告诉它"那段没有记录，别编"。
- 记忆跨度（`store.span()`）每轮注入：`你记得的事覆盖 A 到 B，一共 N 条`。
  **不许删这行**：它是他判断"我记不记得住这么久"的唯一依据。
- `recall` 工具也走同一套（时间窗 + 拆词），两条路行为要一致。
- 池子限制：给了时间窗时按窗口取 800 条，否则最近 2000 条——
  老库上万条时，"最近 2000 条"里全是最近几个月，三年前根本进不了候选。
- 测试：`test/time_hints_test.dart`（13 个）。加新的时间说法就往里加用例，
  认不出**返回 null**（宁可全库检索，也不要锁死在错年份）。

### 历史会话为什么是空的（v0.79.5）

主人 12-15：「历史会话看不见，我每次进去都是空空如也的欢迎页面」。两件事叠加：

- **快照太少**：以前只在「退后台」「开新会话」「打开历史列表之前」收一次，
  聊完直接划掉 App 就一次都没存。现在 `_snapshotSoon()`（节流 20 秒）挂在
  每句回完的地方，和 `ChatStore.save` 并排。
- **目录可能是拼错的**：文件层原来只有 `/data/user/0/<包名>/…`（从
  `/proc/self/cmdline` 拼）和 systemTemp 那几条。0.79.1 的体检单上，
  主人手机里所有文件行都是「没有」——说明那条路径在真机上没落地。
  现在 `_candidatesAsync()` 先问系统（`getApplicationSupportDirectory()`，
  2 秒超时），问不到才用拼的那套；读的时候会挨个试，所以能自愈。
  **加新落盘位置一定走 `_candidatesAsync()` 这一层，别自己拼路径。**
- **`history.json` 也是历史会话**：索引空着但正文存在时，`ChatLibrary.list()`
  会把它当成一段（id `history-current`，标题带「这段还没单独存」），
  点进去照样接着聊；`remove` 对它是空操作，绝不写 `history.json`。
- 列表空时 `_SessionSheet` 会把 `localStoreHealth()` 印在下面，带「复制」
  （key `session-health-copy`）。**再遇到"这里是空的"，先让他复制这段。**

### 历史会话：能翻回以前那几段（v0.78）

- 主人 12-11：「没有打开历史会话的地方，导致无法继续聊」。之前只有"当前一条历史
  + 清空前一份存档"，没有"会话"这个概念。现在 `lib/companion/chat_library.dart`：
  `sessions/index.json`（列表：id / 标题 / 时间 / 条数 / 游标）+
  `sessions/<id>.json`（那段的消息行，和 `history.json` 同格式）。
- **行格式只有一套**：`ChatStore.encodeRows` / `decodeRows` 暴露出 `_encode` / `_decode`，
  不要另写一份编码。
- 存的时候带 `_sessionId`：同一段继续聊是**覆盖**，不是每句新开一段。
  何时落一次：退到后台、开新会话（`_clear`）、打开历史列表之前。
- id 是 `yyyyMMdd-HHmmss`，**撞名自动加 `_2`**（同一秒连开两段时不能互相覆盖）。
- 最多留 `ChatLibrary.maxSessions = 30` 段，多的把最老的写空（挤掉）。
- 入口两处：顶栏「更多 → 历史会话」（`ChatAppBar.onHistory`，`chat_app_bar.dart`）
  和空对话页的「看看以前的对话」（`EmptyState.onHistory`，key `empty-history`）。
  弹层 `_SessionSheet` 返回 `open:<id>` / `del:<id>`，`_openHistory` 循环处理删除。
- 点一段就 `_loadSession`：换成当前对话、带上那段的游标、接着聊。
- 测试注入缝：`ChatLibrary.reader` / `writer` 是静态可替换的（默认真实文件层），
  `test/history_sessions_test.dart` 用内存 map 测存/列/读/删/挤掉。

### 称呼：Moss 不是主人（v0.77）

- 主人问「你还记得我吗」，他答「名字都叫 Moss 了」——把对方当成了自己。
  人设里只写了「你是 Moss」，没有一句写「Moss 不是你」。
- 现在 `main.dart` 里 `kIdentityAnchor` 是**常量**，由 `_systemPrompt` 拼进去，
  `test/identity_test.dart` 盯着它。改称呼规则改这里，别只改人设。
- 也别替"没有记录"编理由：`「前阵子整理记忆清空了」` 这种话是编的，
  system prompt 里已经明说「说记不得、或者问他，别编故事」。

### 麦克风：按住说 + 点一下说（v0.77）

- 以前只认「按住说」：按下去的瞬间开始录，松手发送。手机上点一下
  （一两百毫秒）时录音还在启动，`_holdEnd` 看到 `_recording == false` 直接
  `return`——**什么都没发生**，也没有任何提示，主人以为坏了。
- 现在两条路都行：按住就松手发送；按得很快（< 420ms）就当成「点一下开始说」，
  录音继续，提示条写「正在录音…再点一下麦克风发送」，第二下发送。
  开录还在路上就松手时用 `_endAfterStart` 记一笔，开起来之后立刻切到"点一下说"。
- 测试里别再用 `find.byTooltip('按住说话')`——文案里多了「也可以点一下」。
  用 `find.byIcon(Icons.mic_none)`。

### 设置保存（v0.70.0 起有两条路）

- 自动保存仍在（换页、回目录、700ms 防抖都会写盘），但**不能只靠它**：
  主人报过"填完配置，聊天还在用旧地址"。
- 右上角「保存」按钮（`settings-save`）立刻写盘并弹一句回执；存不住时按钮变红、
  写「存不进」，点它看「详情」——不再是 0.71 那个「保存失败」，也不再静默。
- 从设置页返回后，聊天页用 pop 带回来的那份（字段里现读的，最新）；**只有**系统
  返回手势这种没带结果的路径才 `Settings.load()`。0.70 那条"一律回盘上读"是为了修
  "填了新地址还请求旧地址"，但它有个致命缺陷：盘上存不住时会把改动全丢掉——
  0.75 改掉（详见上面「设置存哪」）。
- 网络错误一律过 `lib/companion/net_error.dart` 的 `friendlyNetError()`：
  域名解析 / 拒连 / 超时 / 证书各有说法，认不出的才原样显示 `$e`。

### 主动开口说什么（v0.72 → 0.76）

主人 12-11：「现在老发新闻，虽然有点人气但是时间长了像个播报员」。
病根不是频率，是**料**：抓的是华尔街见闻 / HN / V2EX，四十分钟一批；
判断开口的条件 `hasMaterial` = 收件箱里有没分享过的，这个条件几乎永远成立，
于是每次想说话都被推到分享那条路上。去重只有 URL 级，同一件事换个链接
就又算"新料"。改法在 `lib/companion/share_policy.dart`（纯函数，全部有测试）：

- **一天一条链接**（`linkBudgetLeft`），**22:00–09:00 不发资讯**（`linkAllowedAt`）。
  不是频率配额，是性格：他不会一天给你发三条链接，也不会半夜念财报。
- **话题指纹**（`topicShingles` / `sameTopic`）：中文双字组 + 英文词，
  重合度 ≥ 0.5 算同一件事；`HeartbeatState.toldTopics` 记最近 40 条，
  一周内同一件事只说一次。
- **兴趣回声**：带链接的话发出去后 `shareAwaitingReply = true`；
  他说话 → `noteHeReplied()` 清零；连两条没被接（或一条悬了三小时仍没接，
  `shareIgnored`，超过十二小时算翻篇）→ `coolShareUntil` 冷却两天。
- **料先过筛**（`_shareMaterial`）：预算 + 夜间 + 冷却 + 话题新鲜度 + 对不对得上
  当下谈话（`onTopic`）。对不上也一样能在安静三小时以上偶发放一条。
  筛完是空 → `mode` 从 share 降级成 chat（`_speakUp` 里就地降级），
  prompt 也明说「外面的事今天先不用提」。
- **先说自己的事**（`pickSpeakKind` / `speakKindDirection`）：池子是
  自己的事 → 他的事 → 外面的事，链接永远排最后。`_heartbeatPrompt` 里
  材料只放最后、最多两条，不再是开头一张五行清单——以前清单在最显眼的位置，
  他当然只会念清单。
- 心跳状态行会写「外面的事说了 N 条」/「今天还没提外面的事」，主人能自己核对。
- 记账统一走 `HeartbeatState.noteSpoken(now, withLink:, topic:)`，
  **不要**再在 `_speakUp` 里手写 `sharesToday += 1`——那样链接预算和话题记忆会漏记。

### 多选复制（v0.62 → 0.72）

- 长按任意一条进多选，点谁选谁，顶栏 `SelectionBar` 负责全选/复制。
- **桌面滚动条在多选时必须抓不住**：`_GrablessScrollBehavior` 把
  `buildScrollbar` 的 `interactive` 设成 false。不这么做的话，电脑上划一条消息
  就抓住了那条几像素宽的 thumb，一拖直接跳到很早的消息（主人报过）。
  条还在、滚轮和拖动照常，只是点不住它。

### 外观（v0.70–0.71）

- 琉璃莲：`AvatarMark(glaze: true)` 在默认 SVG 莲外面罩一层缓慢转动的
  `SweepGradient`。**必须用 `BlendMode.hue`**：那朵莲的 SVG 自带一个深色圆盘，
  `srcATop` 会把整盘刷成渐变（出来是一张纯色饼，0.70.0 就是这么翻的）。
  自己上传头像时不生效。
- 它一直在动，所以**测试里不能用 `pumpAndSettle`**，要用 `pump(Duration)`。
- 顶栏 `ChatAppBar(showIdentity: false)`：手机上去掉小头像和「Moss」标题，
  只留状态行——空状态中央那朵大莲已经够显眼了。
- **App 内的场景背景满铺，不要缩**。0.70–0.72 我把主人那句"封面的图缩 3%，
  不然顶到边了"当成了场景背景，缩了一圈，还多出一圈白边——他说的其实是
  **桌面图标**。谁再想动背景，先问清楚是"App 里"还是"桌面图标"。

### Key 记忆（v0.63.0）

Key **按厂商分开记**，账本是 `lib/settings/endpoint_memory.dart`（`Settings.endpoints`）。

- 四条链路各自一层：`chat` / `vision` / `video` / `asr`，id 是厂商 id 或预设 id。
- 老存档只有 `apiKeys`，`Settings._endpointsFrom` 会把它迁进 `chat` 这一层；
  存盘时同时写一份摊平的 `apiKeys`（派生值），老版本还能读。
- 新增一条要记 Key 的链路：`_stampedEndpoints()` 里记一笔，
  切换厂商的处理器里用 `slotFor` 恢复；菜单文案加「已存」（`idsWithKey`）。
- 「忘掉这家的 Key」按钮的 key 是 `settings-forget-key-<scope>`。
- 输入框走 `_autosaveSoon()`（700ms 防抖），不用等离开页面。
- 别把空槽写进账本：`remember` 遇到全空会删槽。

### 场景背景（v0.65.0）

- 默认房间是 `assets/scene/room-glass.webp`（手画的雨夜玻璃，`tmp/make_backdrop4.py`
  生成的那套算法）。老的四张还在包里，`SceneStage._imageCandidates` 里排在后面。
- 运行时生成的背景存 `Settings.sceneImageData`（base64），**不进文件系统**——
  Web 上没有可写的目录，存设置里才能三端一致。`SceneStage(imageBytes:)` 优先用它，
  有它就不去找 assets。
- 生成入口在场景页：`settings-scene-prompt` / `settings-scene-generate`。
  工作流用设置里那份，没配就按真实 checkpoint 拼默认 txt2img；中文提示词先翻英文
  （`ImagePromptTranslator`），翻了再画，不然出来是一团灰。
- 在场景页挑回自带的图时，要**同时清掉 `sceneImageData`**，否则生成的图一直压着。

### 存图 / 存视频（v0.65.0）

- 统一走 `lib/ui/media_save.dart`（条件导入）：手机（安卓/iOS）用 `gal` 进相册，
  浏览器触发下载，桌面写下载目录。
- 扩展名不要手写：`sniffMediaExt()` 按文件头认 png/jpg/webp/gif/mp4/webm，
  认不出给 `.bin`。相册按类型分格，猜错就存成坏文件。
- 图片查看器 `showImageViewer` 左下角自带「下载」（`viewer-download`），
  调用方不用再各写一个保存按钮。

### 看图链路（v0.60–0.61 的产物，别退化）

- 发图前先算路由：`planImage()`（`lib/diag/capability.dart`）按探测结论决定走
  看图模型 / 对话模型 / 干脆不发。结论存本机（`ProbeCache`，一周有效）。
- 「能看图吗」是**真发一张图问几个圆**，不是查文档：`probeVision()`。
- 探测结论在设置页写盘；聊天页持有内存副本，**从设置页回来必须 `invalidate()`**，
  否则"刚测完说看不见"不生效（v0.61.1 的 bug）。
- 带图请求被 400/415/422 顶回来时，要翻译成「这个模型不收图片」，不能甩 HTTP 码。

---

### 相处的真实来源（本轮）

- 别再用 `activityAt()` 生成的事实性物理活动喂对话和主动提示：它是旧的角色场景库，不是可核对的日常。真实心跳、摄取与工具使用记录可以继续用。
- `moodLine()` 只输出交互事实；`_lastInteraction` 会包含焦点变化/主动发言，不等于用户刚回过话。需要消息时间时取真正的 role=user 记录。
- `hasAboutHim` 与 `_recentTalk()` 只接真实 user 内容。feed 中的熟悉作者只是公开作者，`familiar` 与足迹数量不证明他们是你、主人或共同朋友。
- `owner_context.dart` 只给真实用户原话/节选与记录时间，不从旧记忆摘要冒充逐字原话、不塑造用户此刻情绪。公开摄取标题也不代表读过全文。
- 本轮全量 **792/792** 通过、分析干净；这证明信源接线与既有回归，不证明模型已经被评价为“更像真人”。不靠更多人格规则或“我懂你”掩盖编造经历和关系。

---

## 4. 不变量（别自己发挥）

- **图标**：`H 叶序莲座` 已经定稿（`tools/brand/make_icons.py` 生成，4096→1024）。
  没有明确要求不要重画、不要"优化"。
  0.73 起整盘 `INSET = 0.97`（3%）：外圈叶尖原来离圆角边只剩一线，手机上显挤。
  改大小只动 `INSET`，别改形状/配色/叶子数；改完要重跑生成器（会重写 android
  mipmap、web favicon、macOS 七档），三者必须一起。
  改完验一下：叶尖右缘占半径的比例应该正好是原来的 0.97 倍。
- **调色板与排版**：只用 `lib/ui/tokens.dart` 里的常量，不新增硬编码颜色。
  深色底、大量留白、不要卡通/插画味的标记。
- **数据只在本机**：Key、对话、记忆、探测结论都不能上报任何服务器；
  联网只发生在用户自己的模型接口、搜索、ComfyUI。
- **`lib/main.dart` 里 Key 必须是占位符 `__MOSS_KEY__`**（CI 注入）。
- 记忆的"等级"是假的，技能等级才是真账——别在文案里给他编等级。
- **人设的定位（v0.69 → v0.72）**：名字**Moss**，角色是**替你办事的人**——位置在
  主人之下，但**人是热的**（说话像朋友、办完事会得意、玩笑是常态）。
  0.72 又加了一层：**他是个具体的人**，有自己的屋子、作息、两三个朋友、
  没干完的活。**不许**说"住在你手机里/石头上"，不谈模型服务器参数，
  也不"作为一个……"。他**不念数据**：行情、涨幅、排名只在话题真走到那儿、
  而且主人问了才说——0.71 那次一开口就报台积电涨幅，主人当场说"你还是把自己当个 AI"。
  加新规则前先问：这条是让他更像一个人，还是更像一个会说话的 App。
  0.68 那版是冷执事，被主人否了；0.66 那版只热不办事，也被否了。
  三条底线一直没动：**不开主人的玩笑**、**难受时先站他那边**、
  **幽默靠说法不靠编**。写新规则前先问三句：
  "这条会不会让他评价主人"、"这个笑点是不是拿主人当材料"、
  "这句像在办事还是在陪聊"。
  0.22 那版「命令式的关心」「占有欲」是靠讨好反面立的，永远别加回去。
- **现行默认（真实交流反例之后）**：上面那段肉身生活是**旧 v0.72 默认的历史说明**，
  保留在 `kPresetPersonaBodilyDefaults` 仅为精确迁移锁，**不是要求继续扮演的当前人格**，更不许
  恢复“请假装一个真人”的要求。现默认是有温度、能办事、认真讨论的 **AI 陪伴**：被问身份
  直接承认 AI；不拿吃饭、房间、朋友、身体死亡或衰老冒充真实经历，不每轮解释模型机制。
  可以谈到这类问题的观点和不确定性，不能用日常插曲或外部行情岔开主人的认真问题。
  已知旧默认完整命中才迁移到现默认；主人改过任何一段的自定义 persona 都逐字保留。
- **迁移指纹不要改**：`kResearcherPersona` / `kPresetPersonaBoss` /
  `kPresetPersonaFlat` / `kPresetPersonaSunny` / `kPresetPersonaButler` /
  `kPresetPersonaMoss69` 要和旧存档逐字相等。
  它们里面还写着旧名字（苔总/苔苔）是对的；`Settings.load` 比对前会把两边
  的名字归一（`normalizeName`），所以不要再手写第二份同名副本。
- **改名会牵连的地方**（v0.67 踩过）：头像旁的名字、气泡署名、输入框提示、
  转写文本里的发言人、足迹提示词、`avatar_mark` 的无障碍标签、关于页标题。
  用 `grep Moss` 反查比记清单可靠。

---

## 5. 写测试的坑（都是踩过的）

- **中文响应体**：`http.Response('中文', 200)` 会抛
  `Invalid argument (string): Contains invalid characters.`，
  必须 `http.Response.bytes(utf8.encode(json), 200, headers: {'content-type': 'application/json; charset=utf-8'})`。
- **finder 别用可见文案**：卡片标题和里面的字段常同名（"模型"），
  `find.widgetWithText(SectionCard, '模型')` 会匹配到两个。用 `ValueKey`
  （`settings-section-*`、`settings-open-*`、`settings-back-home`…）。
- **SharedPreferences**：自动保存类的断言要 `SharedPreferences.setMockInitialValues({})`，
  写完再去 `getString('moss.settings.v3')` 解析核对。
- 设置页默认在目录首页；要测二级页先 `tap(ValueKey('settings-open-xxx'))`。
- 要测桌面滚动条：`debugDefaultTargetPlatformOverride = TargetPlatform.windows`，
  但**必须在测试体里用 try/finally 复原**，`addTearDown` 太晚，框架会报
  "foundation debug variable was changed by the test"。
- 涉及真实网络的测试一律不要写（测试环境 HTTP 一律 400）。

## 6. 这台机器上的工具坑

- Python 是 3.8（Anaconda）：`Path.write_text(..., newline=...)` 不支持，
  用 `open(p, 'w', encoding='utf-8', newline='\n').write(s)`。
- PowerShell **不支持** `python - <<'PY'` 这种 heredoc；多行 `python -c "…"` 里的引号
  也容易炸。**写 `.py` 文件再跑**，别硬塞一行。
- 中文在 PowerShell 管道里会乱码：设 `$env:PYTHONIOENCODING='utf-8'`，
  读文件用 `Get-Content -Encoding utf8`。
- 推 GitHub 必须走代理 `127.0.0.1:8899`（`tmp/gh_proxy.py`），否则超时。
  `git push` 返回 exit code 1 但打印 `HEAD -> main` 就是成功（stderr 的锅）。
- 大文件改动用脚本做（行区间替换），改完**立刻回读拼接处**：
  `main.dart` 里括号层级错一层，`analyze` 会报出二十行外的假错误。


### TinyASR 与自己的事（0.83.0）

- 默认本机 ASR 为 `tinyasr`（官方原生 INT4 / C API v10），旧 `dolphin` 只迁移成 TinyASR；Dolphin 的下载与推理不保留，旧目录仅供主人手动清理。SenseVoice 仍可选。
- `native/tinyasr/vendor` 是原始上游源码快照，字节校验见 SHA256SUMS.json，不能编造未核实的 commit。外层 Cargo 只加 cdylib 构建；Android 仍只走 GitHub Actions，`tools/build_tinyasr.py --android` 在非 CI 拒绝执行。改 C API 必须对应版本与 FFI 签名。
- TinyASR 固定模型 revision、下载与解压大小、两层 SHA-256 都在 `lib/voice/asr_models.dart`。只有两份模型校验成功并提交 installed.json 才就绪；断流、错误文件不得亮已下载。识别运行在持久 Dart isolate，每次请求串行、闲置两分钟释放。仍是整段 WAV，不声称已接实时流式/句尾检测；Web 原识别路径保持。
- `SelfJournal` (`moss.self.v1` / KvStore) 与主人记忆分开：自己的项目、下一步、观点及依据、表达性心情、应用真实回执、主人手填收入。模型 `self_reflect` 不可写收入、回执、主人档案；暂停后不可更新。没有运行的时段不补造经历，沉默或失败也记空闲机会冷却。
- 空闲项目与主动开口共用运行机会和串行忙碌状态，不并发另开 agent；至少 30 分钟一次，只暴露并在执行层允许 self_reflect/list_games/read_game/make_game。只读写本机作品，不获得电脑、摄像头、通知、发布、收付款、交易或主人记忆的隐式授权。
- 「更多 → 自己的事」可以查看、改计划、暂停、清空及手工记收入；手工收入不是银行验证。新数据位置已加 localStoreHealth。心情超过六小时不作为当前状态注入。
- 普通 HTTP JSON completion 与 SSE 都解析真实 tool_calls；拆分消息仍返回整段 reply 给通话/TTS，不再人为限字速或按字数延迟发后续气泡。新增回归覆盖整体回复、非流式工具回路、持久化、空闲工具限制和旧 Dolphin 迁移。
