import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moss/device/local_llm_models.dart';
import 'package:moss/device/local_llm_models_web.dart' as web;

void main() {
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('moss_local_llm_test_');
  });

  tearDown(() async {
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test('官方清单固定文本模型、真实尺寸和静态线路顺序', () {
    expect(kLocalLlmModels, hasLength(1));
    expect(qwen3_06BMnn.id, 'taobao-mnn/Qwen3-0.6B-MNN');
    expect(qwen3_06BMnn.modelScopeId, 'MNN/Qwen3-0.6B-MNN');
    expect(qwen3_06BMnn.directoryName, 'llm_qwen_06');
    expect(qwen3_06BMnn.nativeType, 'mnn');
    expect(qwen3_06BMnn.nativePlatform, 'android');
    expect(qwen3_06BMnn.inputModality, 'text');
    expect(qwen3_06BMnn.outputModality, 'text');
    expect(qwen3_06BMnn.quantization, contains('HQQ 4-bit'));
    expect(_officialSpec('llm.mnn.weight').expectedBytes, 413503970);
    expect(_officialSpec('llm.mnn').expectedBytes, 1285272);
    expect(_officialSpec('tokenizer.mtok').expectedBytes, 4111426);
    expect(_officialSpec('config.json').expectedBytes, 457);
    expect(_officialSpec('llm_config.json').expectedBytes, 4865);
    expect(_officialSpec('LICENSE').required, isTrue);
    expect(_officialSpec('LICENSE').expectedBytes, 11343);
    expect(_officialSpec('llm.mnn.json').required, isFalse);
    expect(_officialSpec('LICENSE.txt').required, isFalse);
    expect(formatLocalLlmMegabytes(413503970), '413.5 MB');

    final List<Uri> uris = localLlmSourceUris('config.json');
    expect(uris.map((Uri uri) => uri.toString()), <String>[
      'https://modelscope.cn/models/MNN/Qwen3-0.6B-MNN/resolve/master/config.json',
      'https://huggingface.co/taobao-mnn/Qwen3-0.6B-MNN/resolve/main/config.json',
      'https://hf-mirror.com/taobao-mnn/Qwen3-0.6B-MNN/resolve/main/config.json',
    ]);
    expect(
      localLlmSourceUris('config.json', includeHfMirror: false),
      hasLength(2),
    );
    expect(validateLocalLlmSourceUri(uris.first), uris.first);
    expect(
      () => validateLocalLlmSourceUri(
        Uri.parse('ftp://modelscope.cn/config.json'),
      ),
      throwsArgumentError,
    );
    expect(
      () => validateLocalLlmSourceUri(
        Uri.parse('http://modelscope.cn/config.json'),
      ),
      throwsArgumentError,
    );
    expect(
      () => validateLocalLlmSourceUri(
        Uri.parse('https://example.com/config.json'),
      ),
      throwsArgumentError,
    );
    expect(() => localLlmSourceUris('../config.json'), throwsArgumentError);
    expect(() => localLlmSourceUris('nested/config.json'), throwsArgumentError);
  });

  test('初始目录明确缺失，.part 不冒充文件，config 是绝对路径', () async {
    final _Fixture fixture = _Fixture();
    final String root = temp.absolute.path;
    final LocalLlmInspection initial = await LocalLlmModels.inspect(
      model: fixture.model,
      directoryProvider: () async => root,
    );

    expect(initial.supported, isTrue);
    expect(initial.ready, isFalse);
    expect(initial.nativeType, 'mnn');
    expect(initial.supportsImages, isFalse);
    expect(initial.modelDir, root);
    expect(initial.configPath, _path(root, 'config.json'));
    expect(initial.configPath, isNot(contains('llm_config.json')));
    expect(initial.nativeConfigPath, isNull);
    expect(initial.androidNativeModel, isNull);
    expect(
      initial.missingRequired,
      containsAll(<String>[
        'config.json',
        'llm_config.json',
        'LICENSE',
        'llm.mnn',
        'tokenizer.mtok',
        'llm.mnn.weight',
      ]),
    );
    expect(initial.missingRequired, isNot(contains('LICENSE.txt')));
    expect(initial.problems.join('\n'), contains('缺少 config.json'));

    final File part = File('${_path(root, 'config.json')}.part');
    await part.writeAsBytes(<int>[1, 2, 3, 4]);
    final LocalLlmInspection withPart = await LocalLlmModels.inspect(
      model: fixture.model,
      directoryPath: root,
    );
    final LocalLlmFileInspection config = _file(withPart, 'config.json');
    expect(config.state, LocalLlmFileState.missing);
    expect(config.partBytes, 4);
    expect(config.complete, isFalse);
    expect(withPart.ready, isFalse);
    expect(withPart.problems.join('\n'), contains('config.json.part'));
    expect(withPart.problems.join('\n'), contains('不计入完整文件'));
  });

  test('首次 ensure 按稳定顺序逐文件落盘，回调有 start/fileReady/end', () async {
    final _Fixture fixture = _Fixture();
    final List<LocalLlmDownloadRequest> requests = <LocalLlmDownloadRequest>[];
    final List<LocalLlmPreparationProgress> progress =
        <LocalLlmPreparationProgress>[];
    final List<String> readyEvents = <String>[];

    final LocalLlmInspection result = await LocalLlmModels.ensure(
      model: fixture.model,
      directoryPath: temp.path,
      downloader:
          (
            LocalLlmDownloadRequest request,
            LocalLlmDownloadBytesProgress? onBytes,
          ) async {
            requests.add(request);
            final String name = request.fileName;
            expect(request.uri.host, 'modelscope.cn');
            expect(request.uri.scheme, 'https');
            expect(request.partPath, endsWith('$name.part'));
            expect(request.expectedBytes, fixture.payloads[name]!.length);
            expect(File(request.partPath).existsSync(), isFalse);

            await _serveFixture(fixture, request, onBytes);
            final LocalLlmInspection during = await LocalLlmModels.inspect(
              model: fixture.model,
              directoryPath: temp.path,
            );
            expect(_file(during, name).complete, isFalse);
            expect(
              _file(during, name).partBytes,
              fixture.payloads[name]!.length,
            );
          },
      onProgress: (LocalLlmPreparationProgress event) {
        progress.add(event);
        if (event.stage == LocalLlmPreparationStage.fileReady) {
          final String name = event.fileName!;
          expect(File(_path(temp.path, name)).existsSync(), isTrue);
          expect(File('${_path(temp.path, name)}.part').existsSync(), isFalse);
          readyEvents.add(name);
        }
      },
    );

    final List<String> stableOrder = fixture.model.files
        .map((LocalLlmModelFileSpec file) => file.name)
        .toList();
    expect(stableOrder.last, 'llm.mnn.weight');
    expect(
      requests.map((LocalLlmDownloadRequest request) => request.fileName),
      stableOrder,
    );
    expect(readyEvents, stableOrder);
    expect(progress.first.stage, LocalLlmPreparationStage.started);
    expect(progress.first.fraction, 0);
    expect(progress.last.stage, LocalLlmPreparationStage.finished);
    expect(progress.last.fraction, 1);
    expect(result.ready, isTrue);
    expect(
      result.files.every((LocalLlmFileInspection file) => file.complete),
      isTrue,
    );
    expect(
      result.presentSizeLabel,
      formatLocalLlmMegabytes(fixture.model.knownPackageBytes),
    );
    expect(result.nativeConfigPath, _path(temp.absolute.path, 'config.json'));
    expect(result.androidNativeModel, <String, String>{
      'type': 'mnn',
      'modelDir': temp.absolute.path,
      'config': _path(temp.absolute.path, 'config.json'),
    });
  });

  test('同尺寸且 JSON 合法时整套已就绪，ensure 不重新下载', () async {
    final _Fixture fixture = _Fixture();
    await _writeAll(temp, fixture);
    int calls = 0;
    final List<LocalLlmPreparationProgress> events =
        <LocalLlmPreparationProgress>[];

    final LocalLlmInspection result = await LocalLlmModels.ensure(
      model: fixture.model,
      directoryPath: temp.path,
      downloader:
          (
            LocalLlmDownloadRequest request,
            LocalLlmDownloadBytesProgress? onBytes,
          ) async {
            calls++;
            throw StateError('ready 模型不应访问下载器');
          },
      onProgress: events.add,
    );

    expect(calls, 0);
    expect(result.ready, isTrue);
    expect(
      events.map((LocalLlmPreparationProgress event) => event.stage),
      <LocalLlmPreparationStage>[
        LocalLlmPreparationStage.started,
        LocalLlmPreparationStage.finished,
      ],
    );
  });

  test('同尺寸 JSON 数组仍无效，只重下 config.json 后恢复 ready', () async {
    final _Fixture fixture = _Fixture(configJson: '{}');
    await _writeAll(temp, fixture);
    // 与 {} 同为 2 bytes：仅看尺寸会误判，数组也不满足顶层 object map。
    await File(_path(temp.path, 'config.json')).writeAsString('[]');
    final LocalLlmInspection before = await LocalLlmModels.inspect(
      model: fixture.model,
      directoryPath: temp.path,
    );
    expect(_file(before, 'config.json').state, LocalLlmFileState.invalidJson);
    expect(before.ready, isFalse);

    final List<String> downloaded = <String>[];
    final LocalLlmInspection after = await LocalLlmModels.ensure(
      model: fixture.model,
      directoryPath: temp.path,
      downloader:
          (
            LocalLlmDownloadRequest request,
            LocalLlmDownloadBytesProgress? onBytes,
          ) async {
            downloaded.add(request.fileName);
            await _serveFixture(fixture, request, onBytes);
          },
    );

    expect(downloaded, <String>['config.json']);
    expect(after.ready, isTrue);
    expect(await File(after.configPath!).readAsString(), '{}');
  });

  test('旧目录 half-file 与残缺 .part 信息明确，已完整文件跳过', () async {
    final _Fixture fixture = _Fixture();
    await _writeAll(temp, fixture);
    await File(
      _path(temp.path, 'llm.mnn.weight'),
    ).writeAsBytes(fixture.payloads['llm.mnn.weight']!.sublist(0, 17));
    final File tokenizer = File(_path(temp.path, 'tokenizer.mtok'));
    await tokenizer.delete();
    await File('${tokenizer.path}.part').writeAsBytes(<int>[9, 9, 9]);

    final LocalLlmInspection before = await LocalLlmModels.inspect(
      model: fixture.model,
      directoryPath: temp.path,
    );
    expect(_file(before, 'llm.mnn.weight').state, LocalLlmFileState.wrongSize);
    expect(_file(before, 'llm.mnn.weight').problem, contains('17/512 bytes'));
    expect(_file(before, 'tokenizer.mtok').state, LocalLlmFileState.missing);
    expect(_file(before, 'tokenizer.mtok').partBytes, 3);
    expect(before.ready, isFalse);
    expect(before.problems.join('\n'), contains('tokenizer.mtok.part'));

    final List<String> downloaded = <String>[];
    final LocalLlmInspection result = await LocalLlmModels.ensure(
      model: fixture.model,
      directoryPath: temp.path,
      downloader:
          (
            LocalLlmDownloadRequest request,
            LocalLlmDownloadBytesProgress? onBytes,
          ) async {
            downloaded.add(request.fileName);
            await _serveFixture(fixture, request, onBytes);
          },
    );

    expect(downloaded, <String>['tokenizer.mtok', 'llm.mnn.weight']);
    expect(result.ready, isTrue);
    expect(File('${tokenizer.path}.part').existsSync(), isFalse);
  });

  test('权重传输中断会列全已试 host，不 ready 且清掉 .part', () async {
    final _Fixture fixture = _Fixture();
    await _writeAll(temp, fixture, skip: <String>{'llm.mnn.weight'});
    final List<Uri> attempted = <Uri>[];
    final List<LocalLlmPreparationProgress> progress =
        <LocalLlmPreparationProgress>[];
    Object? failure;

    try {
      await LocalLlmModels.ensure(
        model: fixture.model,
        directoryPath: temp.path,
        downloader:
            (
              LocalLlmDownloadRequest request,
              LocalLlmDownloadBytesProgress? onBytes,
            ) async {
              attempted.add(request.uri);
              final List<int> half = fixture.payloads[request.fileName]!
                  .sublist(0, 19);
              await File(request.partPath).writeAsBytes(half);
              onBytes?.call(
                half.length,
                fixture.payloads[request.fileName]!.length,
              );
              throw const SocketException('fake connection lost');
            },
        onProgress: progress.add,
      );
    } catch (error) {
      failure = error;
    }

    expect(failure, isA<LocalLlmDownloadException>());
    final LocalLlmDownloadException error =
        failure! as LocalLlmDownloadException;
    expect(error.fileName, 'llm.mnn.weight');
    expect(attempted.map((Uri uri) => uri.host), <String>[
      'modelscope.cn',
      'huggingface.co',
      'hf-mirror.com',
    ]);
    expect(error.attempts, hasLength(3));
    expect(error.toString(), contains('modelscope.cn'));
    expect(error.toString(), contains('huggingface.co'));
    expect(error.toString(), contains('hf-mirror.com'));
    expect(error.toString(), contains('fake connection lost'));
    final LocalLlmInspection after = await LocalLlmModels.inspect(
      model: fixture.model,
      directoryPath: temp.path,
    );
    expect(after.ready, isFalse);
    expect(_file(after, 'llm.mnn.weight').state, LocalLlmFileState.missing);
    expect(_file(after, 'llm.mnn.weight').partBytes, 0);
    expect(progress.last.stage, isNot(LocalLlmPreparationStage.finished));
  });

  test('每条线路返回 wrong-size 都不替换正式文件，也不发完成回调', () async {
    final _Fixture fixture = _Fixture();
    await _writeAll(temp, fixture, skip: <String>{'llm.mnn.weight'});
    final List<LocalLlmPreparationProgress> progress =
        <LocalLlmPreparationProgress>[];
    Object? failure;

    try {
      await LocalLlmModels.ensure(
        model: fixture.model,
        directoryPath: temp.path,
        downloader:
            (
              LocalLlmDownloadRequest request,
              LocalLlmDownloadBytesProgress? onBytes,
            ) async {
              final List<int> wrong = fixture.payloads[request.fileName]!
                  .sublist(0, 511);
              await File(request.partPath).writeAsBytes(wrong);
              onBytes?.call(wrong.length, wrong.length);
            },
        onProgress: progress.add,
      );
    } catch (error) {
      failure = error;
    }

    expect(failure, isA<LocalLlmDownloadException>());
    final LocalLlmDownloadException error =
        failure! as LocalLlmDownloadException;
    expect(
      error.attempts.map((LocalLlmDownloadAttempt attempt) => attempt.host),
      <String>['modelscope.cn', 'huggingface.co', 'hf-mirror.com'],
    );
    expect(
      error.attempts.every(
        (LocalLlmDownloadAttempt attempt) =>
            attempt.error.contains('wrong-size'),
      ),
      isTrue,
    );
    final LocalLlmInspection after = await LocalLlmModels.inspect(
      model: fixture.model,
      directoryPath: temp.path,
    );
    expect(after.ready, isFalse);
    expect(File(after.configPath!).existsSync(), isTrue);
    expect(File(_path(temp.path, 'llm.mnn.weight')).existsSync(), isFalse);
    expect(
      File('${_path(temp.path, 'llm.mnn.weight')}.part').existsSync(),
      isFalse,
    );
    expect(
      progress.map((LocalLlmPreparationProgress event) => event.stage),
      isNot(contains(LocalLlmPreparationStage.finished)),
    );
  });

  test('可选文件所有线路 404 只产生 warning，不阻断必需文件就绪', () async {
    final _Fixture fixture = _Fixture();
    final LocalLlmInspection result = await LocalLlmModels.ensure(
      model: fixture.model,
      directoryPath: temp.path,
      downloader:
          (
            LocalLlmDownloadRequest request,
            LocalLlmDownloadBytesProgress? onBytes,
          ) async {
            if (!qwen3_06BMnn.files
                .singleWhere(
                  (LocalLlmModelFileSpec file) => file.name == request.fileName,
                )
                .required) {
              throw const HttpException('HTTP 404');
            }
            await _serveFixture(fixture, request, onBytes);
          },
    );

    expect(result.ready, isTrue);
    expect(_file(result, 'LICENSE.txt').state, LocalLlmFileState.missing);
    expect(_file(result, 'llm.mnn.json').state, LocalLlmFileState.missing);
    expect(result.warnings, hasLength(2));
    expect(result.warnings.join('\n'), contains('modelscope.cn'));
    expect(result.warnings.join('\n'), contains('huggingface.co'));
    expect(result.warnings.join('\n'), contains('hf-mirror.com'));
    expect(result.androidNativeModel, isNotNull);
  });

  test('Web API 明确不支持的真实原因，且绝不会调用下载器', () async {
    final LocalLlmInspection inspection = await web.inspectLocalLlmModel();
    expect(inspection.supported, isFalse);
    expect(inspection.ready, isFalse);
    expect(inspection.modelDir, isNull);
    expect(inspection.configPath, isNull);
    expect(inspection.supportReason, contains('Web'));
    expect(inspection.supportReason, contains('MNN'));
    expect(inspection.supportReason, contains('未实现'));

    bool called = false;
    await expectLater(
      web.ensureLocalLlmModel(
        directoryPath: temp.path,
        downloader:
            (
              LocalLlmDownloadRequest request,
              LocalLlmDownloadBytesProgress? onBytes,
            ) async {
              called = true;
            },
      ),
      throwsA(
        isA<LocalLlmModelUnsupportedException>().having(
          (LocalLlmModelUnsupportedException error) => error.reason,
          'reason',
          allOf(contains('Web'), contains('MNN'), contains('不能')),
        ),
      ),
    );
    expect(called, isFalse);
  });
}

class _Fixture {
  _Fixture({String configJson = '{"config":"qwen3"}'}) {
    payloads = <String, List<int>>{
      'config.json': utf8.encode(configJson),
      'llm_config.json': utf8.encode('{"model_type":"qwen3"}'),
      'LICENSE': utf8.encode('Apache License 2.0 test fixture'),
      'LICENSE.txt': utf8.encode('optional license fixture'),
      'llm.mnn': List<int>.generate(64, (int index) => index),
      'llm.mnn.json': utf8.encode('{"graph":true}'),
      'tokenizer.mtok': List<int>.filled(128, 7),
      // 明确使用 512B 假权重，测试绝不下载官方约 0.4GB 权重。
      'llm.mnn.weight': List<int>.generate(512, (int index) => index % 251),
    };
    model = LocalLlmModelSpec(
      id: qwen3_06BMnn.id,
      modelScopeId: qwen3_06BMnn.modelScopeId,
      directoryName: qwen3_06BMnn.directoryName,
      displayName: qwen3_06BMnn.displayName,
      quantization: qwen3_06BMnn.quantization,
      inputModality: 'text',
      outputModality: 'text',
      files: <LocalLlmModelFileSpec>[
        for (final LocalLlmModelFileSpec file in qwen3_06BMnn.files)
          LocalLlmModelFileSpec(
            name: file.name,
            expectedBytes: payloads[file.name]!.length,
            required: file.required,
            jsonObject: file.jsonObject,
          ),
      ],
    );
  }

  late final Map<String, List<int>> payloads;
  late final LocalLlmModelSpec model;
}

Future<void> _serveFixture(
  _Fixture fixture,
  LocalLlmDownloadRequest request,
  LocalLlmDownloadBytesProgress? onBytes,
) async {
  final List<int> bytes = fixture.payloads[request.fileName]!;
  onBytes?.call(0, bytes.length);
  await File(request.partPath).writeAsBytes(bytes, flush: true);
  onBytes?.call(bytes.length, bytes.length);
}

Future<void> _writeAll(
  Directory directory,
  _Fixture fixture, {
  Set<String> skip = const <String>{},
}) async {
  for (final MapEntry<String, List<int>> entry in fixture.payloads.entries) {
    if (skip.contains(entry.key)) continue;
    await File(_path(directory.path, entry.key)).writeAsBytes(entry.value);
  }
}

LocalLlmModelFileSpec _officialSpec(String name) => qwen3_06BMnn.files
    .singleWhere((LocalLlmModelFileSpec file) => file.name == name);

LocalLlmFileInspection _file(LocalLlmInspection inspection, String name) =>
    inspection.files.singleWhere(
      (LocalLlmFileInspection file) => file.name == name,
    );

String _path(String directory, String name) =>
    '${Directory(directory).absolute.path}${Platform.pathSeparator}$name';
