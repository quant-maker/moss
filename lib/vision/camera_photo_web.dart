import 'package:image_picker/image_picker.dart';

/// 和 io 保持同一个测试接口，真实相机只会在手机上打开。
Future<XFile?> Function()? cameraPhotoForTesting;

/// Web 浏览器的摄像头授权和 image_picker 各实现不同。
/// Agent 不假定它一定能打开，更不能拿一个文件选择器假装看到了摄像头。
Future<XFile?> takeCameraPhoto() {
  final hook = cameraPhotoForTesting;
  if (hook != null) return hook();
  throw UnsupportedError('当前网页没有可用的系统相机接管');
}
