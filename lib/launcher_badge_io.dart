import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const MethodChannel _channel = MethodChannel('moss/badge');

/// 安卓桌面角标是厂商接口，不是 Android 的通用 API。
///
/// 特别地，ColorOS 会读 content://com.android.badge/badge 的
/// setAppBadgeCount；没有这一步，桌面什么都不会显示。返回 detail 是为了
/// 能诚实告诉用户结果，不把"请求没有抛异常"说成"桌面已经显示了"。
Future<Map<String, dynamic>> setLauncherBadge(int count) async {
  try {
    final response = await _channel.invokeMapMethod<String, dynamic>(
      'set',
      <String, dynamic>{'count': count.clamp(0, 99)},
    );
    return response ?? <String, dynamic>{'ok': false, 'detail': '桌面没有回应'};
  } catch (e) {
    debugPrint('[moss] launcher badge: $e');
    return <String, dynamic>{'ok': false, 'detail': '桌面角标不可用'};
  }
}
