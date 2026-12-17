/// 本地 MNN 文字模型的目录检查与按需准备。
///
/// 这一层只回答“文件是否完整、还缺什么、怎样补齐”。`ready` 不代表已经
/// 验证过 Android MNN 原生库，更不代表已经做过一次真实推理。
library;

import 'local_llm_models_web.dart'
    if (dart.library.io) 'local_llm_models_io.dart'
    as platform;

/// Android 原生层识别模型时使用的类型。
const String kLocalLlmNativeType = 'mnn';

/// 当前唯一支持的模型：纯文本输入、纯文本输出，不是多模态模型。
const LocalLlmModelSpec qwen3_06BMnn = LocalLlmModelSpec(
  id: 'taobao-mnn/Qwen3-0.6B-MNN',
  modelScopeId: 'MNN/Qwen3-0.6B-MNN',
  directoryName: 'llm_qwen_06',
  displayName: 'Qwen3 0.6B · MNN',
  quantization: 'HQQ 4-bit / QAT',
  inputModality: 'text',
  outputModality: 'text',
  files: <LocalLlmModelFileSpec>[
    // 小配置与许可证放前面，权重固定最后，下载顺序不依赖文件系统枚举。
    LocalLlmModelFileSpec(
      name: 'config.json',
      expectedBytes: 457,
      jsonObject: true,
    ),
    LocalLlmModelFileSpec(
      name: 'llm_config.json',
      expectedBytes: 4865,
      jsonObject: true,
    ),
    LocalLlmModelFileSpec(name: 'LICENSE', expectedBytes: 11343),
    // 当前官方清单没有这一份；若某条线路提供则保留，404 不阻止就绪。
    LocalLlmModelFileSpec(name: 'LICENSE.txt', required: false),
    LocalLlmModelFileSpec(name: 'llm.mnn', expectedBytes: 1285272),
    LocalLlmModelFileSpec(
      name: 'llm.mnn.json',
      expectedBytes: 3083058,
      required: false,
      jsonObject: true,
    ),
    LocalLlmModelFileSpec(name: 'tokenizer.mtok', expectedBytes: 4111426),
    LocalLlmModelFileSpec(name: 'llm.mnn.weight', expectedBytes: 413503970),
  ],
);

/// 后续增加 Pocket 等模型时扩展目录；不要给当前模型添加图像能力。
const List<LocalLlmModelSpec> kLocalLlmModels = <LocalLlmModelSpec>[
  qwen3_06BMnn,
];

class LocalLlmModelSpec {
  const LocalLlmModelSpec({
    required this.id,
    required this.modelScopeId,
    required this.directoryName,
    required this.displayName,
    required this.quantization,
    required this.inputModality,
    required this.outputModality,
    required this.files,
  });

  final String id;
  final String modelScopeId;
  final String directoryName;
  final String displayName;
  final String quantization;
  final String inputModality;
  final String outputModality;
  final List<LocalLlmModelFileSpec> files;

  String get nativeType => kLocalLlmNativeType;
  String get nativePlatform => 'android';

  int get requiredBytes => files
      .where((LocalLlmModelFileSpec file) => file.required)
      .fold<int>(
        0,
        (int sum, LocalLlmModelFileSpec file) =>
            sum + (file.expectedBytes ?? 0),
      );

  int get knownPackageBytes => files.fold<int>(
    0,
    (int sum, LocalLlmModelFileSpec file) => sum + (file.expectedBytes ?? 0),
  );
}

class LocalLlmModelFileSpec {
  const LocalLlmModelFileSpec({
    required this.name,
    this.expectedBytes,
    this.required = true,
    this.jsonObject = false,
  });

  /// 只能是当前模型官方清单中的单层文件名，不能带路径。
  final String name;

  /// null 只用于官方当前没有发布尺寸的 OPTIONAL_LICENSE.txt。
  final int? expectedBytes;

  /// 许可证也纳入必需文件；仅 LICENSE.txt 与 llm.mnn.json 可缺。
  final bool required;

  /// JSON 必须解出 `Map<String, dynamic>`，数组、标量、坏 JSON 都不算完整。
  final bool jsonObject;
}

/// 地址只由这份静态清单生成，调用者不能传入任意 URL 或镜像前缀。
List<Uri> localLlmSourceUris(String fileName, {bool includeHfMirror = true}) {
  _checkedOfficialFileName(fileName);
  final String encodedName = Uri.encodeComponent(fileName);
  return List<Uri>.unmodifiable(<Uri>[
    Uri.parse(
      'https://modelscope.cn/models/${qwen3_06BMnn.modelScopeId}/resolve/master/$encodedName',
    ),
    Uri.parse(
      'https://huggingface.co/${qwen3_06BMnn.id}/resolve/main/$encodedName',
    ),
    if (includeHfMirror)
      // 只是最后一条可选备用；它的可用性不作保证。
      Uri.parse(
        'https://hf-mirror.com/${qwen3_06BMnn.id}/resolve/main/$encodedName',
      ),
  ]);
}

/// 默认下载器落地前再检查一次，避免注入或未来改动制造任意外链。
Uri validateLocalLlmSourceUri(Uri uri) {
  if (uri.scheme != 'https') {
    throw ArgumentError.value(uri, 'uri', '本地模型只接受固定的 https 地址');
  }
  for (final LocalLlmModelFileSpec file in qwen3_06BMnn.files) {
    if (localLlmSourceUris(file.name).contains(uri)) return uri;
  }
  throw ArgumentError.value(uri, 'uri', '不是 Qwen3-0.6B-MNN 官方静态文件地址');
}

String _checkedOfficialFileName(String fileName) {
  final bool known = qwen3_06BMnn.files.any(
    (LocalLlmModelFileSpec file) => file.name == fileName,
  );
  if (!known ||
      fileName.contains('/') ||
      fileName.contains('\\') ||
      fileName == '..') {
    throw ArgumentError.value(fileName, 'fileName', '不是该模型允许的单层文件名');
  }
  return fileName;
}

/// 可供父级传入的目录注入缝；默认实现使用 modelDir('llm_qwen_06')。
typedef LocalLlmDirectoryProvider = Future<String> Function();

typedef LocalLlmDownloadBytesProgress =
    void Function(int receivedBytes, int? contentLength);

class LocalLlmDownloadRequest {
  const LocalLlmDownloadRequest({
    required this.fileName,
    required this.uri,
    required this.partPath,
    required this.expectedBytes,
  });

  final String fileName;
  final Uri uri;

  /// 下载器只能写这个 .part 路径；检查通过后才由准备层改名。
  final String partPath;
  final int? expectedBytes;
}

typedef LocalLlmFileDownloader =
    Future<void> Function(
      LocalLlmDownloadRequest request,
      LocalLlmDownloadBytesProgress? onBytes,
    );

enum LocalLlmPreparationStage { started, downloading, fileReady, finished }

class LocalLlmPreparationProgress {
  const LocalLlmPreparationProgress({
    required this.stage,
    required this.completedBytes,
    required this.totalBytes,
    this.fileName,
    this.fileReceivedBytes = 0,
    this.source,
  });

  final LocalLlmPreparationStage stage;
  final int completedBytes;
  final int totalBytes;
  final String? fileName;
  final int fileReceivedBytes;
  final Uri? source;

  double get fraction {
    if (stage == LocalLlmPreparationStage.started) return 0;
    if (stage == LocalLlmPreparationStage.finished) return 1;
    if (totalBytes <= 0) return 0;
    return (completedBytes / totalBytes).clamp(0.0, 1.0);
  }
}

typedef LocalLlmProgressCallback =
    void Function(LocalLlmPreparationProgress progress);

enum LocalLlmFileState { missing, wrongSize, invalidJson, unreadable, ready }

class LocalLlmFileInspection {
  const LocalLlmFileInspection({
    required this.name,
    required this.path,
    required this.required,
    required this.expectedBytes,
    required this.actualBytes,
    required this.state,
    required this.partBytes,
    this.problem,
  });

  final String name;
  final String path;
  final bool required;
  final int? expectedBytes;
  final int actualBytes;
  final LocalLlmFileState state;
  final int partBytes;
  final String? problem;

  bool get complete => state == LocalLlmFileState.ready;
  bool get exists => state != LocalLlmFileState.missing;
  bool get hasPartialDownload => partBytes > 0;
  String get actualSizeLabel => formatLocalLlmMegabytes(actualBytes);
}

class LocalLlmInspection {
  const LocalLlmInspection({
    required this.model,
    required this.supported,
    required this.supportReason,
    required this.modelDir,
    required this.configPath,
    required this.files,
    required this.ready,
    required this.problems,
    required this.warnings,
  });

  factory LocalLlmInspection.unsupported(String reason) {
    return LocalLlmInspection(
      model: qwen3_06BMnn,
      supported: false,
      supportReason: reason,
      modelDir: null,
      configPath: null,
      files: const <LocalLlmFileInspection>[],
      ready: false,
      problems: <String>[reason],
      warnings: const <String>[],
    );
  }

  final LocalLlmModelSpec model;
  final bool supported;
  final String supportReason;

  /// IO 上始终是绝对路径；Web 不支持时为 null。
  final String? modelDir;

  /// config.json 的绝对路径，不是 llm_config.json；只有 ready 才可交给原生层。
  final String? configPath;
  final List<LocalLlmFileInspection> files;
  final bool ready;
  final List<String> problems;

  /// 可选文件没取到等非阻断信息。
  final List<String> warnings;

  String get nativeType => kLocalLlmNativeType;
  String? get nativeConfigPath => ready && supported ? configPath : null;
  bool get supportsImages => model.inputModality != 'text';
  int get presentBytes => files.fold<int>(
    0,
    (int sum, LocalLlmFileInspection file) => sum + file.actualBytes,
  );
  String get presentSizeLabel => formatLocalLlmMegabytes(presentBytes);
  String get requiredSizeLabel => formatLocalLlmMegabytes(model.requiredBytes);

  List<String> get missingRequired => <String>[
    for (final LocalLlmFileInspection file in files)
      if (file.required && file.state == LocalLlmFileState.missing) file.name,
  ];

  /// 父级接 MNN 时只读取这个非空结果；这里仍不宣称原生库或推理已验证。
  Map<String, String>? get androidNativeModel {
    final String? dir = modelDir;
    final String? config = nativeConfigPath;
    if (!supported || !ready || dir == null || config == null) return null;
    return <String, String>{
      'type': nativeType,
      'modelDir': dir,
      'config': config,
    };
  }
}

class LocalLlmDownloadAttempt {
  const LocalLlmDownloadAttempt({
    required this.fileName,
    required this.uri,
    required this.error,
  });

  final String fileName;
  final Uri uri;
  final String error;
  String get host => uri.host;

  @override
  String toString() => '$host：$error';
}

class LocalLlmDownloadException implements Exception {
  const LocalLlmDownloadException(this.fileName, this.attempts);

  final String fileName;
  final List<LocalLlmDownloadAttempt> attempts;

  @override
  String toString() =>
      '$fileName 下载失败（已尝试 ${attempts.map((LocalLlmDownloadAttempt a) => a.host).join(' → ')}）：'
      '${attempts.join('；')}';
}

class LocalLlmPreparationException implements Exception {
  const LocalLlmPreparationException(this.message);
  final String message;
  @override
  String toString() => message;
}

class LocalLlmModelUnsupportedException implements Exception {
  const LocalLlmModelUnsupportedException(this.reason);
  final String reason;
  @override
  String toString() => reason;
}

String formatLocalLlmMegabytes(int bytes) =>
    '${(bytes / 1000000).toStringAsFixed(1)} MB';

/// 父级统一入口。条件导入方向是默认 Web，仅在 dart.library.io 下进入 IO。
abstract final class LocalLlmModels {
  static Future<LocalLlmInspection> inspect({
    LocalLlmModelSpec model = qwen3_06BMnn,
    String? directoryPath,
    LocalLlmDirectoryProvider? directoryProvider,
  }) {
    return platform.inspectLocalLlmModel(
      model: model,
      directoryPath: directoryPath,
      directoryProvider: directoryProvider,
    );
  }

  static Future<LocalLlmInspection> ensure({
    LocalLlmModelSpec model = qwen3_06BMnn,
    String? directoryPath,
    LocalLlmDirectoryProvider? directoryProvider,
    LocalLlmFileDownloader? downloader,
    LocalLlmProgressCallback? onProgress,
    bool includeHfMirror = true,
  }) {
    return platform.ensureLocalLlmModel(
      model: model,
      directoryPath: directoryPath,
      directoryProvider: directoryProvider,
      downloader: downloader,
      onProgress: onProgress,
      includeHfMirror: includeHfMirror,
    );
  }
}
