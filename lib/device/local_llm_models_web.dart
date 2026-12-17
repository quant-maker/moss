import 'local_llm_models.dart';

const String _webUnsupportedReason =
    '当前是 Web：没有可供这一层使用的 Android 私有模型目录，也未实现 Web MNN 原生推理；'
    '因此不能检查、准备或宣称本地 MNN 文字回复可用。';

Future<LocalLlmInspection> inspectLocalLlmModel({
  LocalLlmModelSpec model = qwen3_06BMnn,
  String? directoryPath,
  LocalLlmDirectoryProvider? directoryProvider,
}) async {
  return LocalLlmInspection.unsupported(_webUnsupportedReason);
}

Future<LocalLlmInspection> ensureLocalLlmModel({
  LocalLlmModelSpec model = qwen3_06BMnn,
  String? directoryPath,
  LocalLlmDirectoryProvider? directoryProvider,
  LocalLlmFileDownloader? downloader,
  LocalLlmProgressCallback? onProgress,
  bool includeHfMirror = true,
}) async {
  throw const LocalLlmModelUnsupportedException(_webUnsupportedReason);
}
