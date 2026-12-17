/// 网页没有手机桌面图标；只保留页面里的真实未读提示，不伪造角标。
Future<Map<String, dynamic>> setLauncherBadge(int count) async =>
    <String, dynamic>{'ok': false, 'detail': '网页没有手机桌面角标'};
