import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moss/settings/uninstall_cleanup.dart' as cu;
import 'package:moss/settings/uninstall_cleanup_io.dart' as native;
import 'package:moss/settings/uninstall_cleanup_web.dart' as web;
import 'package:moss/ui/theme.dart';
import 'package:moss/ui/uninstall_cleanup_page.dart';

void main() {
  late Directory sandbox;

  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('moss_cleanup_sandbox_');
  });

  tearDown(() async {
    if (await sandbox.exists()) await sandbox.delete(recursive: true);
  });

  Directory root(String name) => Directory(_join(sandbox.path, name));

  native.NativeUninstallCleanupProcess process({
    Map<String, Directory>? overrides,
    native.ModelCleanupTestDirectoryProvider? provider,
    native.ModelCleanupEntityTypeReader? typeReader,
    native.ModelCleanupDirectoryLister? directoryLister,
    native.ModelCleanupFileLengthReader? lengthReader,
    native.ModelCleanupDirectoryDeleter? directoryDeleter,
    native.ModelCleanupIdleProbe? idleProbe,
  }) {
    return native.NativeUninstallCleanupProcess.forTesting(
      directoryProvider:
          provider ?? (kind) async => overrides?[kind.name] ?? root(kind.name),
      typeReader: typeReader ?? _realType,
      directoryLister: directoryLister ?? _realList,
      lengthReader: lengthReader ?? _realLength,
      directoryDeleter: directoryDeleter ?? _realDelete,
      idleProbe: idleProbe,
    );
  }

  test('真实沙箱删除包含嵌套未知文件和 3MB .part，外部敏感文件原样保留', () async {
    final qwen = root('llm_qwen_06');
    final upscale = root('upscale');
    final kokoro = root('tts_kokoro');
    await _write(qwen, 'config.json', utf8.encode('{"fixture":true}'));
    await _write(
      qwen,
      'llm.mnn.weight',
      List<int>.generate(512, (index) => index % 251),
    );
    await _write(
      qwen,
      'llm.mnn.weight.part',
      List<int>.filled(3 * 1000 * 1000, 7),
    );
    await _write(
      qwen,
      'bitstreams/helper/archive.bin',
      List<int>.filled(19, 3),
    );
    await _write(qwen, 'LICENSE', utf8.encode('test license'));
    await _write(
      upscale,
      'nested/realesr-general-x4v3.onnx.part',
      List<int>.filled(29, 4),
    );
    await _write(kokoro, 'model.onnx', List<int>.filled(17, 8));
    await _write(kokoro, 'voices/helper.bin', List<int>.filled(23, 5));

    final history = File(_join(sandbox.path, '#storedhistory.json'));
    final settings = File(_join(sandbox.path, 'setting.yaml'));
    final lookalike = root('llm_qwen_06-evil');
    await history.writeAsString('do not touch');
    await settings.writeAsString('provider: untouched');
    await _write(
      Directory(_join(sandbox.path, 'llm_qwen_06-evil')),
      'personal.bin',
      <int>[1, 2, 3],
    );
    final historyTime = await history.lastModified();
    final settingsTime = await settings.lastModified();

    final modelProcess = process();
    final inventory = await modelProcess.inspect();
    final selected = _confirmed(inventory, <String>{
      'llm_qwen_06',
      'upscale',
      'tts_kokoro',
    });
    final expectedFiles = inventory.entries
        .where((entry) => selected.containsKey(entry.kind.name))
        .fold<int>(0, (sum, entry) => sum + entry.fileCount);
    final expectedBytes = inventory.entries
        .where((entry) => selected.containsKey(entry.kind.name))
        .fold<int>(0, (sum, entry) => sum + entry.bytes);
    expect(
      _entry(inventory, 'llm_qwen_06').bytes,
      greaterThanOrEqualTo(3 * 1000 * 1000),
    );
    expect(
      _entry(
        inventory,
        'llm_qwen_06',
      ).filePaths.any((path) => path.endsWith('.part')),
      isTrue,
    );

    final report = await modelProcess.cleanup(
      confirmedDirectories: selected,
      confirmOwnedModels: true,
      confirmDirectoriesExact: true,
    );
    expect(report.completelyRemoved, isTrue);
    expect(report.deletedFileCount, expectedFiles);
    expect(report.deletedBytes, expectedBytes);
    expect(report.remainingPaths, isEmpty);
    for (final kind in <String>{'llm_qwen_06', 'upscale', 'tts_kokoro'}) {
      expect(await root(kind).exists(), isFalse, reason: kind);
    }
    expect(await history.readAsString(), 'do not touch');
    expect(await settings.readAsString(), 'provider: untouched');
    expect(await history.lastModified(), historyTime);
    expect(await settings.lastModified(), settingsTime);
    expect(await lookalike.exists(), isTrue);
    expect(
      await File(_join(lookalike.path, 'personal.bin')).readAsBytes(),
      <int>[1, 2, 3],
    );
  });

  test('缺失目录和空目录不创建、不伪造成功，空选择幂等且不删除', () async {
    await root('tts_kokoro').create(recursive: true);
    final modelProcess = process();
    final inventory = await modelProcess.inspect();
    expect(inventory.selectableEntries, isEmpty);
    expect(
      _entry(inventory, 'llm_qwen_06').state,
      cu.ModelCleanupEntryState.absent,
    );
    expect(
      _entry(inventory, 'tts_kokoro').state,
      cu.ModelCleanupEntryState.empty,
    );
    expect(await root('llm_qwen_06').exists(), isFalse);
    expect(await root('asr_dolphin').exists(), isFalse);

    final report = await modelProcess.cleanup(
      confirmedDirectories: const <String, String>{},
      confirmOwnedModels: true,
      confirmDirectoriesExact: true,
    );
    expect(report.completelyRemoved, isFalse);
    expect(report.attempted, isFalse);
    expect(report.remainingPaths, isEmpty);
    expect(await root('tts_kokoro').exists(), isTrue);
  });

  test('未确认所有权或精确路径时抛 StateError，任意 kind 也在任何 I/O 前拒绝', () async {
    await _write(root('llm_qwen_06'), 'config.json', <int>[1]);
    final modelProcess = process();
    final path = root('llm_qwen_06').absolute.path;
    expect(
      () => modelProcess.cleanup(
        confirmedDirectories: <String, String>{'llm_qwen_06': path},
        confirmOwnedModels: false,
        confirmDirectoriesExact: true,
      ),
      throwsStateError,
    );
    expect(
      () => modelProcess.cleanup(
        confirmedDirectories: <String, String>{'llm_qwen_06': path},
        confirmOwnedModels: true,
        confirmDirectoriesExact: false,
      ),
      throwsStateError,
    );
    expect(
      () => modelProcess.cleanup(
        confirmedDirectories: <String, String>{'../../shared': path},
        confirmOwnedModels: true,
        confirmDirectoriesExact: true,
      ),
      throwsArgumentError,
    );
    expect(
      await File(_join(root('llm_qwen_06').path, 'config.json')).exists(),
      isTrue,
    );
  });

  test('同名但不同的新目录不能用过期路径确认，两个目录都不动', () async {
    final first = Directory(_join(_join(sandbox.path, 'first'), 'llm_qwen_06'));
    final second = Directory(
      _join(_join(sandbox.path, 'second'), 'llm_qwen_06'),
    );
    await _write(first, 'config.json', <int>[1, 1]);
    await _write(second, 'config.json', <int>[2, 2]);
    var useSecond = false;
    final modelProcess = process(
      provider: (kind) async {
        if (kind.name == 'llm_qwen_06') return useSecond ? second : first;
        return root(kind.name);
      },
    );
    final inventory = await modelProcess.inspect();
    final selected = _confirmed(inventory, <String>{'llm_qwen_06'});
    useSecond = true;
    final report = await modelProcess.cleanup(
      confirmedDirectories: selected,
      confirmOwnedModels: true,
      confirmDirectoriesExact: true,
    );
    expect(report.completelyRemoved, isFalse);
    expect(report.attempted, isFalse);
    expect(report.entries.single.problems.join('\n'), contains('与确认时不同'));
    expect(await File(_join(first.path, 'config.json')).exists(), isTrue);
    expect(await File(_join(second.path, 'config.json')).exists(), isTrue);
  });

  test('允许后缀的 lookalike 目录不是模型根，拒绝且不删除其中的文件', () async {
    final evil = root('llm_qwen_06-evil');
    await _write(evil, 'personal.bin', <int>[9]);
    final modelProcess = process(
      overrides: <String, Directory>{'llm_qwen_06': evil},
    );
    final inventory = await modelProcess.inspect();
    final entry = _entry(inventory, 'llm_qwen_06');
    expect(entry.state, cu.ModelCleanupEntryState.blocked);
    expect(entry.problems.join('\n'), contains('精确等于'));
    final report = await modelProcess.cleanup(
      confirmedDirectories: <String, String>{'llm_qwen_06': evil.absolute.path},
      confirmOwnedModels: true,
      confirmDirectoriesExact: true,
    );
    expect(report.attempted, isFalse);
    expect(await File(_join(evil.path, 'personal.bin')).exists(), isTrue);
  });

  test('带 .. 的嵌套根、根路径与普通文件路径都被阻断', () async {
    final traversal = Directory(
      '${_join(sandbox.path, 'nested/llm_qwen_06')}${Platform.pathSeparator}'
      '..${Platform.pathSeparator}llm_qwen_06',
    );
    await _write(
      Directory(_join(sandbox.path, 'nested/llm_qwen_06')),
      'config.json',
      <int>[1],
    );
    final traversalInventory = await process(
      overrides: <String, Directory>{'llm_qwen_06': traversal},
    ).inspect();
    expect(
      _entry(traversalInventory, 'llm_qwen_06').problems.join('\n'),
      contains('..'),
    );
    expect(
      await File(
        _join(_join(sandbox.path, 'nested/llm_qwen_06'), 'config.json'),
      ).exists(),
      isTrue,
    );
    expect(
      native.modelCleanupPathProblem('/', _kind('llm_qwen_06'), windows: false),
      isNotNull,
    );

    final fileRoot = root('tts_kokoro');
    await File(fileRoot.path).writeAsBytes(<int>[1, 2, 3]);
    final fileProcess = process(
      overrides: <String, Directory>{'tts_kokoro': fileRoot},
    );
    final fileInventory = await fileProcess.inspect();
    expect(
      _entry(fileInventory, 'tts_kokoro').problems.join('\n'),
      contains('不是目录'),
    );
    final report = await fileProcess.cleanup(
      confirmedDirectories: <String, String>{
        'tts_kokoro': fileRoot.absolute.path,
      },
      confirmOwnedModels: true,
      confirmDirectoriesExact: true,
    );
    expect(report.attempted, isFalse);
    expect(await File(fileRoot.path).exists(), isTrue);
  });

  test('伪造枚举越界不会被 startsWith 漏过，兄弟文件不被触碰', () async {
    final allowed = root('llm_qwen_06');
    final evil = root('llm_qwen_06-evil');
    await _write(allowed, 'config.json', <int>[1]);
    await _write(evil, 'personal.bin', <int>[8]);
    final modelProcess = process(
      directoryLister: (directory) async* {
        yield File(_join(evil.path, 'personal.bin'));
      },
    );
    final inventory = await modelProcess.inspect();
    expect(
      _entry(inventory, 'llm_qwen_06').problems.join('\n'),
      contains('越出'),
    );
    final report = await modelProcess.cleanup(
      confirmedDirectories: <String, String>{
        'llm_qwen_06': allowed.absolute.path,
      },
      confirmOwnedModels: true,
      confirmDirectoriesExact: true,
    );
    expect(report.attempted, isFalse);
    expect(await File(_join(evil.path, 'personal.bin')).exists(), isTrue);
  });

  test('嵌套链接通过类型缝稳定模拟，任何平台都阻断且不跟随', () async {
    final allowed = root('asr_dolphin');
    await _write(allowed, 'nested/model.int8.onnx', List<int>.filled(11, 1));
    final nested = File(
      _join(_join(allowed.path, 'nested'), 'model.int8.onnx'),
    ).absolute.path;
    final modelProcess = process(
      typeReader: (path) async {
        if (path == nested) return FileSystemEntityType.link;
        return _realType(path);
      },
    );
    final inventory = await modelProcess.inspect();
    expect(
      _entry(inventory, 'asr_dolphin').problems.join('\n'),
      contains('链接'),
    );
    final report = await modelProcess.cleanup(
      confirmedDirectories: <String, String>{
        'asr_dolphin': allowed.absolute.path,
      },
      confirmOwnedModels: true,
      confirmDirectoriesExact: true,
    );
    expect(report.attempted, isFalse);
    expect(await File(nested).exists(), isTrue);
  });

  test('检查后根目录变成链接时，清理前阻断而不是删除目标', () async {
    final allowed = root('upscale');
    await _write(allowed, 'realesr.onnx', <int>[2, 4, 6]);
    var linked = false;
    var deletes = 0;
    final modelProcess = process(
      typeReader: (path) async {
        if (path == allowed.absolute.path && linked) {
          return FileSystemEntityType.link;
        }
        return _realType(path);
      },
      directoryDeleter: (directory) async => deletes++,
    );
    final selected = _confirmed(await modelProcess.inspect(), <String>{
      'upscale',
    });
    linked = true;
    final report = await modelProcess.cleanup(
      confirmedDirectories: selected,
      confirmOwnedModels: true,
      confirmDirectoriesExact: true,
    );
    expect(report.attempted, isFalse);
    expect(report.completelyRemoved, isFalse);
    expect(deletes, 0);
    expect(await File(_join(allowed.path, 'realesr.onnx')).exists(), isTrue);
  });

  test('删除后根变链接时不逐文件追踪，不把旧文件算作已核实移除', () async {
    final allowed = root('upscale');
    await _write(allowed, 'realesr.onnx', <int>[2, 4, 6]);
    var linked = false;
    final linkedTypeChecks = <String>[];
    final modelProcess = process(
      typeReader: (path) async {
        if (linked) linkedTypeChecks.add(path);
        if (path == allowed.absolute.path && linked) {
          return FileSystemEntityType.link;
        }
        return _realType(path);
      },
      directoryDeleter: (directory) async {
        linked = true;
      },
    );
    final selected = _confirmed(await modelProcess.inspect(), <String>{
      'upscale',
    });
    final report = await modelProcess.cleanup(
      confirmedDirectories: selected,
      confirmOwnedModels: true,
      confirmDirectoriesExact: true,
    );
    expect(report.completelyRemoved, isFalse);
    expect(report.deletedFileCount, 0);
    expect(linkedTypeChecks, <String>[allowed.absolute.path]);
    expect(report.entries.single.problems.join('\n'), contains('未沿其路径核查'));
    expect(await File(_join(allowed.path, 'realesr.onnx')).exists(), isTrue);
  });

  test('删除器无操作但没有抛错，复核仍报告残留并拒绝完成', () async {
    final allowed = root('upscale');
    final modelFile = File(_join(allowed.path, 'realesr.onnx'));
    await _write(allowed, 'realesr.onnx', <int>[2, 4, 6]);
    var deletes = 0;
    final modelProcess = process(
      directoryDeleter: (directory) async => deletes++,
    );
    final selected = _confirmed(await modelProcess.inspect(), <String>{
      'upscale',
    });
    final report = await modelProcess.cleanup(
      confirmedDirectories: selected,
      confirmOwnedModels: true,
      confirmDirectoriesExact: true,
    );
    expect(deletes, 1);
    expect(report.attempted, isTrue);
    expect(report.completelyRemoved, isFalse);
    expect(report.entries.single.fullyRemoved, isFalse);
    expect(report.remainingPaths, contains(modelFile.absolute.path));
    expect(report.entries.single.problems.join('\n'), contains('仍存在'));
    expect(await modelFile.exists(), isTrue);
  });

  test('单目录半途失败会列出已消失与保留路径，另一所选目录仍可独立完成', () async {
    final qwen = root('llm_qwen_06');
    final upscale = root('upscale');
    await _write(qwen, 'a.bin', <int>[1, 2]);
    await _write(qwen, 'b.bin', <int>[3, 4, 5]);
    await _write(upscale, 'c.bin', <int>[6, 7]);
    final modelProcess = process(
      directoryDeleter: (directory) async {
        if (directory.path == qwen.absolute.path) {
          await File(_join(qwen.path, 'a.bin')).delete();
          throw const FileSystemException('synthetic partial delete');
        }
        await directory.delete(recursive: true);
      },
    );
    final selected = _confirmed(await modelProcess.inspect(), <String>{
      'llm_qwen_06',
      'upscale',
    });
    final report = await modelProcess.cleanup(
      confirmedDirectories: selected,
      confirmOwnedModels: true,
      confirmDirectoriesExact: true,
    );
    expect(report.completelyRemoved, isFalse);
    expect(report.deletedFileCount, 2);
    expect(report.deletedBytes, 4);
    final qwenResult = report.entries.singleWhere(
      (entry) => entry.kind.name == 'llm_qwen_06',
    );
    final upscaleResult = report.entries.singleWhere(
      (entry) => entry.kind.name == 'upscale',
    );
    expect(qwenResult.deletedFileCount, 1);
    expect(qwenResult.fullyRemoved, isFalse);
    expect(qwenResult.remainingPaths, contains(_join(qwen.path, 'b.bin')));
    expect(upscaleResult.fullyRemoved, isTrue);
    expect(await File(_join(qwen.path, 'b.bin')).exists(), isTrue);
    expect(await upscale.exists(), isFalse);
  });

  test('已知模型任务忙碌时阻止全部删除，原因进入报告', () async {
    await _write(root('tts_kokoro'), 'model.onnx', <int>[1]);
    var deletes = 0;
    final modelProcess = process(
      idleProbe: () async => false,
      directoryDeleter: (directory) async => deletes++,
    );
    final selected = _confirmed(await modelProcess.inspect(), <String>{
      'tts_kokoro',
    });
    final report = await modelProcess.cleanup(
      confirmedDirectories: selected,
      confirmOwnedModels: true,
      confirmDirectoriesExact: true,
    );
    expect(report.attempted, isFalse);
    expect(report.problems.join('\n'), contains('仍在进行'));
    expect(deletes, 0);
    expect(
      await File(_join(root('tts_kokoro').path, 'model.onnx')).exists(),
      isTrue,
    );
  });

  test('跨平台路径形状按语义检查，不靠本机分隔符误判', () {
    expect(
      native.modelCleanupPathProblem(
        '/data/user/tmp/qwenLlm/llm_qwen_06',
        _kind('llm_qwen_06'),
        windows: false,
      ),
      isNull,
    );
    expect(
      native.modelCleanupPathProblem(
        r'C:\a\b\tts_kokoro',
        _kind('tts_kokoro'),
        windows: true,
      ),
      isNull,
    );
    expect(
      native.modelCleanupPathProblem(
        '/tmp/demo/llm_qwen_06-evil',
        _kind('llm_qwen_06'),
        windows: false,
      ),
      isNotNull,
    );
    expect(
      native.modelCleanupPathProblem(
        '/tmp/demo/llm_qwen_06/../llm_qwen_06',
        _kind('llm_qwen_06'),
        windows: false,
      ),
      isNotNull,
    );
    expect(
      native.modelCleanupPathProblem(
        'relative/llm_qwen_06',
        _kind('llm_qwen_06'),
        windows: false,
      ),
      isNotNull,
    );
    expect(
      native.modelCleanupPathProblem(
        '/llm_qwen_06',
        _kind('llm_qwen_06'),
        windows: false,
      ),
      isNotNull,
    );
  });

  test('非 Android 生产入口明确不支持，测试工厂仍覆盖原生沙箱', () async {
    final production = native.NativeUninstallCleanupProcess.production();
    expect(production.supported, Platform.isAndroid);
    if (Platform.isAndroid) return; // 真实测试永不接触应用模型目录。
    expect((await production.inspect()).supported, isFalse);
    final report = await production.cleanup(
      confirmedDirectories: const <String, String>{},
      confirmOwnedModels: true,
      confirmDirectoriesExact: true,
    );
    expect(report.supported, isFalse);
    expect(report.completelyRemoved, isFalse);
  });

  test('Web stub 明确不支持，确认后也不返回完成', () async {
    final modelProcess = web.createUninstallCleanupProcess();
    expect(modelProcess.supported, isFalse);
    expect((await modelProcess.inspect()).supported, isFalse);
    final report = await modelProcess.cleanup(
      confirmedDirectories: const <String, String>{
        'llm_qwen_06': '/not/a/native/path',
      },
      confirmOwnedModels: true,
      confirmDirectoriesExact: true,
    );
    expect(report.supported, isFalse);
    expect(report.completelyRemoved, isFalse);
    expect(report.attempted, isFalse);
    expect(report.problems.join('\n'), contains('Web'));
  });

  testWidgets('页面打开与保留确认都不清理，确认后展示真实成功报告', (tester) async {
    final fake = _FakeCleanupProcess();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: ModelCleanupPage(process: fake),
      ),
    );
    await tester.pump();
    expect(fake.inspectCalls, 1);
    expect(fake.cleanupCalls, 0);
    expect(find.text('旧版 MNN 文字模型残留（仅清理）'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('model-cleanup-delete')));
    await tester.pump();
    expect(find.text('确认清理这些模型？'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(fake.path),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('model-cleanup-keep')));
    await tester.pump();
    expect(fake.cleanupCalls, 0);

    await tester.tap(find.byKey(const ValueKey('model-cleanup-delete')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('model-cleanup-confirm')));
    await tester.pump();
    await tester.pump();
    expect(fake.cleanupCalls, 1);
    expect(fake.lastConfirmed, <String, String>{'llm_qwen_06': fake.path});
    expect(find.textContaining('所选模型目录已全部移除'), findsOneWidget);
    expect(find.byKey(const ValueKey('model-cleanup-report')), findsOneWidget);
    expect(find.textContaining('没有发现可清理的模型文件'), findsOneWidget);
  });

  testWidgets('部分失败报告显示原因和保留路径，不出现完成字样', (tester) async {
    final fake = _FakeCleanupProcess(succeed: false);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: ModelCleanupPage(process: fake),
      ),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('model-cleanup-delete')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('model-cleanup-confirm')));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('清理未完成'), findsOneWidget);
    expect(
      find.textContaining('synthetic verification failure'),
      findsOneWidget,
    );
    expect(find.textContaining('保留路径：'), findsOneWidget);
    expect(find.textContaining('所选模型目录已全部移除'), findsNothing);
  });
}

String _join(String parent, String child) =>
    '$parent${Platform.pathSeparator}$child';

Future<void> _write(Directory root, String relative, List<int> bytes) async {
  final parts = relative.split('/');
  var current = root.path;
  for (final part in parts.take(parts.length - 1)) {
    current = _join(current, part);
  }
  await Directory(current).create(recursive: true);
  await File(_join(current, parts.last)).writeAsBytes(bytes, flush: true);
}

cu.ModelCleanupEntry _entry(cu.ModelCleanupInventory inventory, String kind) =>
    inventory.entries.singleWhere((entry) => entry.kind.name == kind);

cu.ModelCleanupKind _kind(String name) => cu.modelCleanupKind(name)!;

Map<String, String> _confirmed(
  cu.ModelCleanupInventory inventory,
  Set<String> kinds,
) {
  return <String, String>{
    for (final entry in inventory.entries)
      if (kinds.contains(entry.kind.name) && entry.selectable)
        entry.kind.name: entry.path!,
  };
}

Future<FileSystemEntityType> _realType(String path) =>
    FileSystemEntity.type(path, followLinks: false);

Stream<FileSystemEntity> _realList(Directory directory) =>
    directory.list(recursive: true, followLinks: false);

Future<int> _realLength(File file) => file.length();

Future<void> _realDelete(Directory directory) async {
  await directory.delete(recursive: true);
}

class _FakeCleanupProcess implements cu.UninstallCleanupProcess {
  _FakeCleanupProcess({this.succeed = true});

  final bool succeed;
  final String path = r'C:\sandbox\llm_qwen_06';
  int inspectCalls = 0;
  int cleanupCalls = 0;
  bool cleaned = false;
  Map<String, String>? lastConfirmed;

  cu.ModelCleanupKind get kind => _kind('llm_qwen_06');

  @override
  bool get supported => true;

  @override
  String get supportReason => 'test seam';

  @override
  Future<cu.ModelCleanupInventory> inspect() async {
    inspectCalls++;
    return cu.ModelCleanupInventory(
      supported: true,
      supportReason: supportReason,
      entries: <cu.ModelCleanupEntry>[
        cu.ModelCleanupEntry(
          kind: kind,
          path: path,
          state: cleaned
              ? cu.ModelCleanupEntryState.absent
              : cu.ModelCleanupEntryState.present,
          fileCount: cleaned ? 0 : 2,
          bytes: cleaned ? 0 : 300,
          filePaths: cleaned
              ? const <String>[]
              : <String>[
                  r'C:\sandbox\llm_qwen_06\a.part',
                  r'C:\sandbox\llm_qwen_06\b.bin',
                ],
        ),
      ],
    );
  }

  @override
  Future<cu.ModelCleanupReport> cleanup({
    required Map<String, String> confirmedDirectories,
    required bool confirmOwnedModels,
    required bool confirmDirectoriesExact,
  }) async {
    cleanupCalls++;
    lastConfirmed = confirmedDirectories;
    if (!confirmOwnedModels || !confirmDirectoriesExact) {
      throw StateError('not confirmed');
    }
    cleaned = true;
    return cu.ModelCleanupReport(
      supported: true,
      supportReason: supportReason,
      completelyRemoved: succeed,
      entries: <cu.ModelCleanupResultEntry>[
        cu.ModelCleanupResultEntry(
          kind: kind,
          path: path,
          attempted: true,
          fullyRemoved: succeed,
          deletedFileCount: 2,
          deletedBytes: 300,
          remainingPaths: succeed ? const <String>[] : <String>[path],
          problems: succeed
              ? const <String>[]
              : const <String>['synthetic verification failure'],
        ),
      ],
    );
  }
}
