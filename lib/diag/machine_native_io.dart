import 'dart:ffi';
import 'dart:io';

import '../settings/model_dirs_io.dart';

/// 试着真的打开一个 native 库。
///
/// 只 `File.exists` 是没用的：库在包里、但设备是 16 KB 页面、
/// 或者 ABI 不对的时候，文件存在、`dlopen` 照样失败。
/// 系统 WebView 那条路和插件通道不在这——这里只管我们自己带的 .so。
Future<({bool ok, String detail})> tryOpenLib(String name) async {
  try {
    DynamicLibrary.open(name);
    return (ok: true, detail: '能加载');
  } catch (e) {
    return (ok: false, detail: '加载失败：${_short(e)}');
  }
}

String _short(Object e) {
  final String s = '$e';
  return s.length > 160 ? '${s.substring(0, 160)}…' : s;
}

/// 模型文件在不在、多大。列表和实际路径对得上才算「下好了」。
Future<({bool ok, String detail})> modelFileState(
  String sub,
  String fileName,
) async {
  try {
    final Directory dir = await modelDir(sub);
    final File f = File('${dir.path}${Platform.pathSeparator}$fileName');
    if (!await f.exists()) return (ok: false, detail: '没下载（${f.path}）');
    final int bytes = await f.length();
    if (bytes < 1024) return (ok: false, detail: '文件太小（$bytes 字节）');
    return (ok: true, detail: '${(bytes / 1048576).toStringAsFixed(1)} MB');
  } catch (e) {
    return (ok: false, detail: '读不了目录：${_short(e)}');
  }
}
