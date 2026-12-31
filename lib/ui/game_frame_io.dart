/// 安卓/桌面上渲染游戏页面：WebView。
///
/// 两种来源：
/// · [html]：他写的一段 HTML，直接塞进去
/// · [url]：内置的整目录游戏，走 loadFlutterAsset，让相对路径能找到自己的
///   js/css/字体（先落盘再加载，Android 不允许 WebView 直接读别的目录）
library;

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../companion/generated_game_document.dart';
import '../companion/shot_bridge.dart';

class GameFrame extends StatefulWidget {
  const GameFrame({super.key, this.html = '', this.url});

  final String html;

  /// 内置整目录游戏的入口 asset（例如 assets/games/fable/games/x/index.html）。
  final String? url;

  @override
  State<GameFrame> createState() => _GameFrameState();
}

class _GameFrameState extends State<GameFrame> {
  /// WebView 不一定建得起来（插件没注册、系统 WebView 被禁用/卸载都可能）。
  /// 以前这里是 `late final` 直接在 build 里炸，主人看到的就是"打不开"。
  WebViewController? _controller;
  String? _error;

  @override
  void initState() {
    super.initState();
    try {
      _controller = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setBackgroundColor(const Color(0xFF0B1114))
        ..setNavigationDelegate(
          NavigationDelegate(
            onNavigationRequest: (request) =>
                widget.url != null || request.url == 'about:blank'
                ? NavigationDecision.navigate
                : NavigationDecision.prevent,
            onWebResourceError: (WebResourceError e) {
              if (!mounted) return;
              setState(() => _error = '${e.description}（${e.errorCode}）');
            },
          ),
        );
      _load();
      // 截图：直接调页面里注入的 __mossShot()，拿回来是 dataURL 字符串。
      ShotBridge.registerShooter(() async {
        try {
          final Object r = await _controller!.runJavaScriptReturningResult(
            'window.__mossShot ? __mossShot() : ""',
          );
          ShotBridge.deliver(r.toString());
        } catch (_) {
          ShotBridge.fail();
        }
      });
    } catch (e) {
      _error = '这台机器上的 WebView 起不来：$e';
    }
  }

  @override
  void didUpdateWidget(GameFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.html != widget.html || oldWidget.url != widget.url) _load();
  }

  void _load() {
    final WebViewController? c = _controller;
    if (c == null) return;
    final String? asset = widget.url;
    if (asset != null && asset.isNotEmpty) {
      c.loadFlutterAsset(asset);
      return;
    }
    c.loadHtmlString(generatedGameDocument(widget.html));
  }

  @override
  Widget build(BuildContext context) {
    final WebViewController? c = _controller;
    final String? error = _error;
    if (c == null ||
        (error != null && widget.url == null && widget.html.isEmpty)) {
      return _GameFrameError(reason: error ?? '不知道怎么打开这个页面', asset: widget.url);
    }
    return Stack(
      children: <Widget>[
        WebViewWidget(controller: c),
        if (error != null)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Container(
              color: const Color(0xCC0B1114),
              padding: const EdgeInsets.all(10),
              child: Text(
                '页面报错：$error',
                style: const TextStyle(
                  color: Color(0xFFE8F1EE),
                  fontSize: 12,
                  height: 1.5,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// WebView 彻底起不来时给的一句人话，别让人对着一片黑。
class _GameFrameError extends StatelessWidget {
  const _GameFrameError({required this.reason, this.asset});

  final String reason;
  final String? asset;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFF0B1114),
      padding: const EdgeInsets.all(24),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Text(
              '打不开这个页面',
              style: TextStyle(
                color: Color(0xFFE8F1EE),
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              reason,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Color(0xFF9DB3AC),
                fontSize: 12,
                height: 1.6,
              ),
            ),
            if (asset != null) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                asset!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Color(0xFF6E837D), fontSize: 10),
              ),
            ],
            const SizedBox(height: 14),
            const Text(
              '机器上要是没有 WebView（或被系统禁用了），安卓可以在应用商店装一次 '
              '"Android System WebView"；装不了就把这句念给我，我换条路。',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Color(0xFF9DB3AC),
                fontSize: 12,
                height: 1.6,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
