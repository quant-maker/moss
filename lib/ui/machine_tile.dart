import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;

import '../diag/machine_channels_web.dart'
    if (dart.library.io) '../diag/machine_channels_io.dart';
import '../diag/machine_probe.dart';
import '../diag/model_fix_web.dart'
    if (dart.library.io) '../diag/model_fix_io.dart';
import '../diag/machine_webview_web.dart'
    if (dart.library.io) '../diag/machine_webview_io.dart';
import '../settings/store_health.dart';
import '../voice/local_asr_web.dart'
    if (dart.library.io) '../voice/local_asr_io.dart';
import '../ui/tokens.dart';

/// 「这台机器能干什么」：点一下，把十几项真测一遍。
///
/// 主人 12-15 的原话：「作品打不开、语音无法用、打电话没反应，小模型都没工作」。
/// 三块一起坏，说明问题不在功能本身，在这台机器少了某样东西（WebView、native 库、
/// 权限、模型）。这一页就是把"少了哪样"直接问出来，省掉一轮轮猜。
class MachineTile extends StatefulWidget {
  const MachineTile({super.key});

  @override
  State<MachineTile> createState() => _MachineTileState();
}

class _MachineTileState extends State<MachineTile> {
  bool _busy = false;
  String? _error;
  Map<String, Object?> _factsRaw = <String, Object?>{};
  List<String> _facts = const <String>[];
  List<ProbeItem> _items = const <ProbeItem>[];
  List<String> _storage = const <String>[];

  /// 正在下哪个模型（`null` 表示没在下）。
  String? _downloading;
  double _progress = 0;

  Future<void> _run() async {
    setState(() {
      _busy = true;
      _error = null;
      _facts = const <String>[];
      _items = const <ProbeItem>[];
      _storage = const <String>[];
    });
    try {
      final Map<String, Object?> facts = await machineFacts();
      final List<String> rawFacts = factLines(facts);
      final List<ProbeItem> items = <ProbeItem>[...await probeChannels()];

      // native 库：语音、超分、本机模型全靠它们。
      for (final ({String label, String lib}) l
          in const <({String label, String lib})>[
            (label: 'TinyASR 识别库', lib: 'libtinyasr.so'),
            (label: '语音库（sherpa）', lib: 'libsherpa-onnx-c-api.so'),
            (label: 'onnx 运行时', lib: 'libonnxruntime.so'),
          ]) {
        final ({bool ok, String detail}) r = await tryOpenLib(l.lib);
        items.add(ProbeItem(l.label, r.ok, r.detail));
      }

      // 超分（Java 侧 ORT）在系统那边用 System.loadLibrary 探。
      // 这里不再 dlopen 那个 jni shim：同一进程里先 dlopen 了
      // libonnxruntime.so（本地作用域），再 dlopen 依赖它的 shim 会报
      // "cannot locate symbol OrtGetApiBase"——那是探法自己造出来的假故障。
      final Object? ort = facts['onnx4j'];
      if (ort != null) {
        final String detail = '$ort';
        items.add(ProbeItem('超分运行时（onnx4j）', detail == '能加载', detail));
      }

      final Object? camera = facts['can_take_photo'];
      if (camera != null) {
        items.add(
          ProbeItem('系统相机与拍照入口', camera == true, '${facts['系统相机'] ?? '查不到'}'),
        );
      }

      final Object? replyAccess = facts['chat_reply_access'];
      if (replyAccess != null) {
        items.add(
          ProbeItem(
            '聊天通知读取',
            replyAccess == true,
            '${facts['聊天通知读取'] ?? '还没授权'}',
          ),
        );
      }

      // 0.82 起 App 内没有文字推理 DSO；语音与超分运行时仍单独检测。

      items.add(await probeWebView());
      if (modelFixSupported) {
        final asr = await LocalAsrImpl.create();
        final ready = await asr.ready;
        items.add(
          ProbeItem(
            '离线识别·TinyASR',
            ready,
            ready ? '中文模型与人声检测文件完整' : '未下载或模型文件不完整',
            fix: 'asr_tinyasr',
          ),
        );
      }
      // 原生库检查合格，不等于模型已生成。模型文件及权限各自检查。
      for (final ({String label, String sub, String file, String fix}) m
          in const <({String label, String sub, String file, String fix})>[
            (
              label: '离线识别·SenseVoice',
              sub: 'asr_sensevoice',
              file: 'model.int8.onnx',
              fix: 'asr_sensevoice',
            ),
            (
              label: '离线朗读·Kokoro',
              sub: 'tts_kokoro',
              file: 'model.onnx',
              fix: 'tts_kokoro',
            ),
            (
              label: '超分模型',
              sub: 'upscale',
              file: 'realesr-general-x4v3.onnx',
              fix: 'upscale',
            ),
          ]) {
        final ({bool ok, String detail}) r = await modelFileState(
          m.sub,
          m.file,
        );
        items.add(ProbeItem(m.label, r.ok, r.detail, fix: m.fix));
      }

      final List<String> storage = await localStoreHealth();
      if (!mounted) return;
      setState(() {
        _factsRaw = facts;
        _facts = rawFacts;
        _items = items;
        _storage = storage;
        _busy = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _busy = false;
      });
    }
  }

  /// 体检单里直接补下载：缺哪个点哪个，不用再去别处找入口。
  Future<void> _download(String kind, String label) async {
    if (_downloading != null) return;
    setState(() {
      _downloading = kind;
      _progress = 0;
    });
    try {
      await downloadModel(
        kind,
        onProgress: (double p) {
          if (mounted) setState(() => _progress = p);
        },
      );
      if (!mounted) return;
      setState(() => _downloading = null);
      await _run();
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text('$label 下好了，再体检一次就是 ✓')));
    } catch (e) {
      if (!mounted) return;
      setState(() => _downloading = null);
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text('$label 没下成：$e')));
    }
  }

  String get _report => <String>[
    '=== 这台机器能干什么 ===',
    ..._facts,
    '',
    ..._items.map((ProbeItem i) => i.line),
    '',
    '=== 存在哪 ===',
    ..._storage,
  ].join('\n');

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          '作品、语音、电话用的是这台机器的 WebView、native 库、麦克风和离线模型。'
          '点一下全测一遍，哪样不行会直接写出来。',
          style: AppType.caption.copyWith(color: AppPalette.text3),
        ),
        const SizedBox(height: 12),
        Row(
          children: <Widget>[
            FilledButton.icon(
              key: const ValueKey('machine-run'),
              onPressed: _busy ? null : _run,
              icon: _busy
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.health_and_safety_outlined, size: 16),
              label: Text(_busy ? '正在测…' : '开始体检'),
            ),
            const SizedBox(width: 8),
            if (_items.isNotEmpty)
              TextButton(
                key: const ValueKey('machine-copy'),
                onPressed: () async {
                  final ScaffoldMessengerState? messenger =
                      ScaffoldMessenger.maybeOf(context);
                  await Clipboard.setData(ClipboardData(text: _report));
                  messenger?.showSnackBar(
                    const SnackBar(content: Text('体检单复制好了，贴给我就行')),
                  );
                },
                child: const Text('复制'),
              ),
          ],
        ),
        if (_error != null) ...<Widget>[
          const SizedBox(height: 10),
          Text(
            '体检没跑完：$_error',
            style: AppType.caption.copyWith(color: AppPalette.danger),
          ),
        ],
        if (_facts.isNotEmpty) ...<Widget>[
          const SizedBox(height: 14),
          for (final String f in _facts)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                f,
                style: AppType.caption.copyWith(color: AppPalette.text2),
              ),
            ),
          if (isLargePage(_factsRaw)) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              '注意：这台机器用的是 16 KB 内存页。老 SDK 编出来的 native 库'
              '在这种机器上会加载失败——语音、超分、本机模型都会不工作。',
              style: AppType.caption.copyWith(color: AppPalette.warm),
            ),
          ],
        ],
        if (_items.isNotEmpty) ...<Widget>[
          const SizedBox(height: 14),
          for (final ProbeItem i in _items)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Expanded(
                    child: Text(
                      i.line,
                      style: AppType.caption.copyWith(
                        color: i.ok ? AppPalette.text2 : AppPalette.danger,
                      ),
                    ),
                  ),
                  if (!i.ok && i.fix != null && modelFixSupported)
                    _downloading == i.fix
                        ? Padding(
                            padding: const EdgeInsets.only(left: 10),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                SizedBox(
                                  width: 12,
                                  height: 12,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    value: _progress == 0 ? null : _progress,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  '${(_progress * 100).round()}%',
                                  style: AppType.caption.copyWith(
                                    color: AppPalette.text3,
                                  ),
                                ),
                              ],
                            ),
                          )
                        : TextButton(
                            key: ValueKey<String>('machine-fix-${i.fix}'),
                            onPressed: _downloading == null
                                ? () => _download(i.fix!, i.name)
                                : null,
                            child: const Text('下载'),
                          ),
                ],
              ),
            ),
        ],
      ],
    );
  }
}
