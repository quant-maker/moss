/// 他要看眼前的东西：一句用途、一次明确同意、一张真实照片。
///
/// 「调用摄像头」不等于偷偷打开：系统拍照界面由主人掌控快门。
/// Agent 只能提出用途，真正打开要等主人点「打开相机」。
library;

import 'package:flutter/material.dart';

import '../ui/tokens.dart';

/// 相机实际结果，而不仅是“我请求过”。
enum CameraCaptureResult { captured, cancelled, failed }

/// 他为什么想看。模型的话不能长到把确认框变成一页说明。
String cameraPurpose(String raw) {
  final String text = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (text.isEmpty) return '看看你现在面前的东西';
  return text.length <= 80 ? text : '${text.substring(0, 80)}…';
}

/// 最后这条回复怎么认错返回、拿不到图、没有相机或不识字。
String friendlyCameraError(Object error) {
  final String code = error.toString().toLowerCase();
  if (code.contains('camera_access_denied') || code.contains('permission') ||
      code.contains('denied')) {
    return '相机权限没有允许。想拍的话，到系统设置里允许 Moss 使用相机，再试一次；'
        '也可以先从相册选一张照片。';
  }
  if (code.contains('no_available_camera') || code.contains('not_available') ||
      code.contains('unsupported')) {
    return '没找到能拍照的系统相机；可以先从相册选一张。';
  }
  if (code.contains('missingplugin')) {
    return '相机的插件通道没挂上，暂时没看成；相册也走这条通道，需要先看体检单里有没有挂不上。';
  }
  return '相机没打开，或者照片没读出来。还没看成，可以重拍，也可以换相册里的照片。';
}

/// 一次性确认。弹系统相机之前必须经过这里的「打开相机」。
class CameraConsentDialog extends StatelessWidget {
  const CameraConsentDialog({required this.purpose, super.key});

  final String purpose;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const ValueKey<String>('camera-consent'),
      icon: const Icon(Icons.photo_camera_outlined),
      title: const Text('让我看一眼你那边？'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text('我想看看：$purpose', key: const ValueKey<String>('camera-purpose')),
          const SizedBox(height: AppSpacing.m),
          Text(
            '接下来打开系统相机，由你对准、自己按快门，只拍这一张。'
            '照片会按设置交给看图模型识别；不会读取整个相册、录音或在后台拍摄。',
            style: AppType.caption.copyWith(color: AppPalette.text2),
          ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          key: const ValueKey<String>('camera-cancel'),
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('这次不看'),
        ),
        FilledButton.icon(
          key: const ValueKey<String>('camera-confirm'),
          onPressed: () => Navigator.of(context).pop(true),
          icon: const Icon(Icons.photo_camera_outlined, size: 18),
          label: const Text('打开相机'),
        ),
      ],
    );
  }
}
