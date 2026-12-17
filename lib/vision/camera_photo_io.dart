import 'package:image_picker/image_picker.dart';

/// 测试的相机替身。默认 null = 真的系统相机。
Future<XFile?> Function()? cameraPhotoForTesting;

/// 后置镜头、由主人按快门；不把“调用成功”当成“拿到了照片”。
Future<XFile?> takeCameraPhoto() {
  final hook = cameraPhotoForTesting;
  if (hook != null) return hook();
  return ImagePicker().pickImage(
    source: ImageSource.camera,
    preferredCameraDevice: CameraDevice.rear,
    maxWidth: 1280,
    imageQuality: 82,
  );
}
