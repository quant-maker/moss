import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../settings/model_dirs_io.dart';
import 'local_llm_models.dart';

Future<LocalLlmInspection> inspectLocalLlmModel({
  LocalLlmModelSpec model = qwen3_06BMnn,
  String? directoryPath,
  LocalLlmDirectoryProvider? directoryProvider,
}) async {
  _validateModelSpec(model);
  final Directory directory = await _resolveDirectory(
    model,
    directoryPath,
    directoryProvider,
  );
  return _inspectDirectory(directory, model);
}

Future<LocalLlmInspection> ensureLocalLlmModel({
  LocalLlmModelSpec model = qwen3_06BMnn,
  String? directoryPath,
  LocalLlmDirectoryProvider? directoryProvider,
  LocalLlmFileDownloader? downloader,
  LocalLlmProgressCallback? onProgress,
  bool includeHfMirror = true,
}) async {
  _validateModelSpec(model);
  final LocalLlmFileDownloader fetch = downloader ?? _httpDownload;
  final Directory directory = await _resolveDirectory(
    model,
    directoryPath,
    directoryProvider,
  );
  LocalLlmInspection inspection = await _inspectDirectory(directory, model);
  final int totalBytes = model.knownPackageBytes;
  onProgress?.call(
    LocalLlmPreparationProgress(
      stage: LocalLlmPreparationStage.started,
      completedBytes: 0,
      totalBytes: totalBytes,
    ),
  );

  int verifiedBytes = _verifiedKnownBytes(inspection);
  if (inspection.ready) {
    onProgress?.call(
      LocalLlmPreparationProgress(
        stage: LocalLlmPreparationStage.finished,
        completedBytes: verifiedBytes,
        totalBytes: totalBytes,
      ),
    );
    return inspection;
  }

  final List<String> warnings = <String>[];
  for (final LocalLlmModelFileSpec file in model.files) {
    inspection = await _inspectDirectory(directory, model, warnings: warnings);
    final LocalLlmFileInspection current = inspection.files.singleWhere(
      (LocalLlmFileInspection item) => item.name == file.name,
    );
    if (current.complete) continue;

    final File target = File(_filePath(directory, file.name));
    final File part = File('${target.path}.part');
    final List<LocalLlmDownloadAttempt> attempts = <LocalLlmDownloadAttempt>[];
    bool downloaded = false;

    for (final Uri uri in localLlmSourceUris(
      file.name,
      includeHfMirror: includeHfMirror,
    )) {
      try {
        if (await part.exists()) await part.delete();
        final LocalLlmDownloadRequest request = LocalLlmDownloadRequest(
          fileName: file.name,
          uri: uri,
          partPath: part.path,
          expectedBytes: file.expectedBytes,
        );
        await fetch(request, (int receivedBytes, int? contentLength) {
          onProgress?.call(
            LocalLlmPreparationProgress(
              stage: LocalLlmPreparationStage.downloading,
              completedBytes: verifiedBytes + receivedBytes,
              totalBytes: totalBytes,
              fileName: file.name,
              fileReceivedBytes: receivedBytes,
              source: uri,
            ),
          );
        });

        final LocalLlmFileInspection downloadedFile = await _inspectFile(
          part,
          file,
          partBytes: 0,
        );
        if (!downloadedFile.complete) {
          throw LocalLlmPreparationException(
            downloadedFile.problem ?? '${file.name} 下载结果不完整',
          );
        }
        if (await target.exists()) await target.delete();
        await part.rename(target.path);
        downloaded = true;
        verifiedBytes += downloadedFile.actualBytes;
        onProgress?.call(
          LocalLlmPreparationProgress(
            stage: LocalLlmPreparationStage.fileReady,
            completedBytes: verifiedBytes,
            totalBytes: totalBytes,
            fileName: file.name,
            fileReceivedBytes: downloadedFile.actualBytes,
            source: uri,
          ),
        );
        break;
      } catch (error) {
        attempts.add(
          LocalLlmDownloadAttempt(
            fileName: file.name,
            uri: uri,
            error: _briefError(error),
          ),
        );
        if (await part.exists()) {
          try {
            await part.delete();
          } catch (_) {
            // 保留原始异常；inspect 会明确报告残余 .part 而不是把它当完整文件。
          }
        }
      }
    }

    if (!downloaded) {
      final LocalLlmDownloadException failure = LocalLlmDownloadException(
        file.name,
        List<LocalLlmDownloadAttempt>.unmodifiable(attempts),
      );
      if (file.required) throw failure;
      warnings.add('可选文件 ${failure.toString()}');
    }
  }

  final LocalLlmInspection result = await _inspectDirectory(
    directory,
    model,
    warnings: warnings,
  );
  if (!result.ready) {
    throw LocalLlmPreparationException('模型文件仍不完整：${result.problems.join('；')}');
  }
  onProgress?.call(
    LocalLlmPreparationProgress(
      stage: LocalLlmPreparationStage.finished,
      completedBytes: verifiedBytes,
      totalBytes: totalBytes,
    ),
  );
  return result;
}

Future<Directory> _resolveDirectory(
  LocalLlmModelSpec model,
  String? directoryPath,
  LocalLlmDirectoryProvider? directoryProvider,
) async {
  if (directoryPath != null && directoryProvider != null) {
    throw ArgumentError('directoryPath 与 directoryProvider 只能传一个');
  }
  final LocalLlmDirectoryProvider provider =
      directoryProvider ??
      () async => (await modelDir(model.directoryName)).path;
  final String raw = directoryPath ?? await provider();
  if (raw.trim().isEmpty) throw ArgumentError('模型目录不能为空');
  final Directory directory = Directory(raw).absolute;
  await directory.create(recursive: true);
  return directory;
}

Future<LocalLlmInspection> _inspectDirectory(
  Directory directory,
  LocalLlmModelSpec model, {
  List<String> warnings = const <String>[],
}) async {
  final List<LocalLlmFileInspection> files = <LocalLlmFileInspection>[];
  final List<String> problems = <String>[];
  for (final LocalLlmModelFileSpec spec in model.files) {
    final File target = File(_filePath(directory, spec.name));
    final File part = File('${target.path}.part');
    int partBytes = 0;
    try {
      if (await part.exists()) partBytes = await part.length();
    } catch (_) {
      // 主文件状态仍会如实列出；无法读取的 .part 绝不算完整文件。
    }
    final LocalLlmFileInspection file = await _inspectFile(
      target,
      spec,
      partBytes: partBytes,
    );
    files.add(file);
    if (spec.required && !file.complete) {
      final String partial = partBytes > 0
          ? '；另有未完成下载 ${spec.name}.part（$partBytes bytes），不计入完整文件'
          : '';
      problems.add('${file.problem ?? '${spec.name} 不可用'}$partial');
    }
  }
  final bool ready = files.every(
    (LocalLlmFileInspection file) => !file.required || file.complete,
  );
  return LocalLlmInspection(
    model: model,
    supported: true,
    supportReason: '这里只验证文件；Android MNN 原生库与真实推理由接入方另行验证。',
    modelDir: directory.path,
    configPath: _filePath(directory, 'config.json'),
    files: List<LocalLlmFileInspection>.unmodifiable(files),
    ready: ready,
    problems: List<String>.unmodifiable(problems),
    warnings: List<String>.unmodifiable(warnings),
  );
}

Future<LocalLlmFileInspection> _inspectFile(
  File file,
  LocalLlmModelFileSpec spec, {
  required int partBytes,
}) async {
  Future<LocalLlmFileInspection> result(
    LocalLlmFileState state,
    int actualBytes,
    String? problem,
  ) async {
    return LocalLlmFileInspection(
      name: spec.name,
      path: file.path,
      required: spec.required,
      expectedBytes: spec.expectedBytes,
      actualBytes: actualBytes,
      state: state,
      partBytes: partBytes,
      problem: problem,
    );
  }

  try {
    if (!await file.exists()) {
      return result(LocalLlmFileState.missing, 0, '缺少 ${spec.name}');
    }
    final int actualBytes = await file.length();
    final int? expectedBytes = spec.expectedBytes;
    if (actualBytes == 0 && expectedBytes == null) {
      return result(
        LocalLlmFileState.wrongSize,
        actualBytes,
        '${spec.name} 是空文件',
      );
    }
    if (expectedBytes != null && actualBytes != expectedBytes) {
      return result(
        LocalLlmFileState.wrongSize,
        actualBytes,
        '${spec.name} 大小不对（wrong-size：$actualBytes/$expectedBytes bytes）',
      );
    }
    if (spec.jsonObject) {
      try {
        final Object? decoded = jsonDecode(await file.readAsString());
        if (decoded is! Map<String, dynamic>) {
          return result(
            LocalLlmFileState.invalidJson,
            actualBytes,
            '${spec.name} 不是 JSON object（顶层必须是 map）',
          );
        }
      } catch (error) {
        return result(
          LocalLlmFileState.invalidJson,
          actualBytes,
          '${spec.name} JSON 无法解析：${_briefError(error)}',
        );
      }
    }
    return result(LocalLlmFileState.ready, actualBytes, null);
  } catch (error) {
    return result(
      LocalLlmFileState.unreadable,
      0,
      '${spec.name} 无法读取：${_briefError(error)}',
    );
  }
}

String _filePath(Directory directory, String fileName) =>
    '${directory.path}${Platform.pathSeparator}$fileName';

int _verifiedKnownBytes(LocalLlmInspection inspection) =>
    inspection.files.fold<int>(
      0,
      (int sum, LocalLlmFileInspection file) =>
          sum + (file.complete ? file.actualBytes : 0),
    );

void _validateModelSpec(LocalLlmModelSpec model) {
  if (model.id != qwen3_06BMnn.id) {
    throw ArgumentError.value(model.id, 'model', '目前只支持 Qwen3-0.6B-MNN 纯文本模型');
  }
  final Set<String> names = <String>{};
  for (final LocalLlmModelFileSpec file in model.files) {
    _checkedFileNameForBackend(file.name);
    if (!names.add(file.name)) {
      throw ArgumentError.value(file.name, 'model.files', '文件名重复');
    }
    if ((file.expectedBytes ?? 1) <= 0) {
      throw ArgumentError.value(file.expectedBytes, 'model.files', '文件尺寸必须为正数');
    }
  }
  if (!names.contains('config.json')) {
    throw ArgumentError('模型清单必须包含 config.json');
  }
}

void _checkedFileNameForBackend(String fileName) {
  // 走公开策略生成一个 URI，统一复用 static-URL / 路径逃逸防线。
  validateLocalLlmSourceUri(localLlmSourceUris(fileName).first);
}

Future<void> _httpDownload(
  LocalLlmDownloadRequest request,
  LocalLlmDownloadBytesProgress? onBytes,
) async {
  validateLocalLlmSourceUri(request.uri);
  final File part = File(request.partPath);
  await part.parent.create(recursive: true);
  if (await part.exists()) await part.delete();

  final http.Client client = http.Client();
  IOSink? sink;
  try {
    final http.StreamedResponse response = await client
        .send(http.Request('GET', request.uri))
        .timeout(const Duration(seconds: 40));
    if (response.statusCode != 200 && response.statusCode != 206) {
      throw HttpException('HTTP ${response.statusCode}', uri: request.uri);
    }
    int received = 0;
    sink = part.openWrite();
    await for (final List<int> chunk in response.stream) {
      sink.add(chunk);
      received += chunk.length;
      onBytes?.call(received, response.contentLength);
    }
    await sink.flush();
    await sink.close();
    sink = null;
    if (received == 0) throw const HttpException('收到 0 字节');
    final int? expected = request.expectedBytes;
    if (expected != null && received != expected) {
      throw HttpException('wrong-size：$received/$expected bytes');
    }
    onBytes?.call(received, response.contentLength);
  } catch (_) {
    if (sink != null) {
      try {
        await sink.close();
      } catch (_) {}
    }
    if (await part.exists()) {
      try {
        await part.delete();
      } catch (_) {}
    }
    rethrow;
  } finally {
    client.close();
  }
}

String _briefError(Object error) {
  final String text = error.toString().replaceFirst('Exception: ', '');
  return text.length > 180 ? '${text.substring(0, 180)}…' : text;
}
