import 'dart:async';

import 'package:webview_flutter/webview_flutter.dart';

import 'machine_probe.dart';

/// 真建一个 WebView 去加载 about:blank。
///
/// 「他的作品」全靠这个；机器上要是没有 WebView（或者被系统禁用），
/// 作品一个都打不开，而界面以前只会白屏或转圈。
Future<ProbeItem> probeWebView() async {
  final Completer<String> done = Completer<String>();
  try {
    final WebViewController c = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageFinished: (String url) {
            if (!done.isCompleted) done.complete('能加载页面');
          },
          onWebResourceError: (WebResourceError e) {
            if (!done.isCompleted) done.complete('页面报错：${e.description}');
          },
        ),
      );
    await c.loadHtmlString('<!doctype html><html><body>ok</body></html>');
    final String result = await done.future.timeout(
      const Duration(seconds: 8),
      onTimeout: () => '建起来了但页面没回音（8 秒）',
    );
    return ProbeItem('WebView', result == '能加载页面', result);
  } catch (e) {
    final String s = '$e';
    return ProbeItem(
      'WebView',
      false,
      '起不来：${s.length > 160 ? '${s.substring(0, 160)}…' : s}',
    );
  }
}
