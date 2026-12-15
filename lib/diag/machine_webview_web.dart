import 'machine_probe.dart';

/// 浏览器里没有 WebView 插件，作品页走 iframe，不在这一页测。
Future<ProbeItem> probeWebView() async =>
    const ProbeItem('WebView', false, '浏览器里没有 WebView（作品走 iframe）');
