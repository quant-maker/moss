/// 浏览器上没有离线引擎：体检单不显示下载按钮。
library;

const bool modelFixSupported = false;

Future<void> downloadModel(
  String kind, {
  void Function(double progress)? onProgress,
}) async {
  throw UnsupportedError('浏览器里不能下载离线模型（$kind）');
}
