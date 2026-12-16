/// 这台机器到底能干什么——一项一项真测，不是查配置。
///
/// 为什么要有：主人手机上「作品打不开、语音不能用、打电话没反应」，
/// 三块一起坏，我先后猜过存储、WebView、模型没下载，全是猜。
/// 这张单子一次把这些全测出来：机型/安卓版本/页面大小/ABI、
/// 每个插件通道、每个 native 库、录音权限、TTS 引擎、WebView、模型文件在不在。
/// 以后同类问题先让他截图这张单子，别再一样一样试。
library;

import 'dart:async';

import 'package:flutter/services.dart';

export 'machine_native_web.dart' if (dart.library.io) 'machine_native_io.dart';

/// 一项体检结果。
class ProbeItem {
  const ProbeItem(this.name, this.ok, this.detail, {this.fix});

  final String name;
  final bool ok;
  final String detail;

  /// 这一项不行的时候能不能当场修：值是模型种类（`asr_dolphin` / `tts_kokoro` …）。
  /// 体检单只负责"说出来"，能顺手修掉的就不让主人自己去找入口。
  final String? fix;

  String get line => '${ok ? '✓' : '✗'} $name：$detail';
}

const MethodChannel _diag = MethodChannel('moss/diag');

/// 让安卓那边把机型、系统版本、ABI、页面大小、WebView 提供者读出来。
///
/// 读不到的项（比如系统没给）就写"读不到"，不让整页失败。
Future<Map<String, Object?>> machineFacts() async {
  try {
    final Object? raw = await _diag
        .invokeMethod<Object?>('machine')
        .timeout(const Duration(seconds: 6));
    if (raw is Map) {
      return <String, Object?>{
        for (final MapEntry<Object?, Object?> e in raw.entries)
          '${e.key}': e.value,
      };
    }
    return <String, Object?>{'错误': '系统返回了看不懂的东西（$raw）'};
  } catch (e) {
    return <String, Object?>{'错误': '$e'};
  }
}

/// 把系统那边的事实排成给人看的几行。
List<String> factLines(Map<String, Object?> facts) {
  if (facts.isEmpty) return const <String>['读不到这台机器的信息'];
  final List<String> out = <String>[];
  void put(String key, String label) {
    final Object? v = facts[key];
    if (v == null || '$v'.trim().isEmpty) return;
    out.add('$label：$v');
  }

  put('机型', '机型');
  put('系统', '系统');
  put('ABI', 'ABI');
  put('页面大小', '内存页面大小');
  put('WebView', 'WebView');
  put('录音权限', '录音权限');
  put('朗读引擎', '系统里的朗读引擎');
  // 插件那几行原样抄过来：它们是"通道全不通"最直接的证据。
  for (final MapEntry<String, Object?> e in facts.entries) {
    if (e.key.startsWith('插件') && e.value != null) out.add('${e.value}');
  }

  final Object? err = facts['错误'];
  if (err != null) out.add('系统查询失败：$err');
  return out;
}

/// 页面大小如果是 16 KB，老 SDK 编出来的 .so 会在安卓 15+ 上**加载失败**，
/// 表现就是语音、超分、本机模型全都不工作。
bool isLargePage(Map<String, Object?> facts) {
  final Object? v = facts['页面大小'];
  if (v == null) return false;
  final int? bytes = int.tryParse(
    RegExp(r'\d+').firstMatch('$v')?.group(0) ?? '',
  );
  return bytes != null && bytes >= 16384;
}
