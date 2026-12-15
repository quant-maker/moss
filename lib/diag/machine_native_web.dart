/// Web 上没有本机 native 库，体检单只报"浏览器里没有这一项"。
library;

Future<({bool ok, String detail})> tryOpenLib(String name) async =>
    (ok: false, detail: '浏览器里没有本机库（$name）');

Future<({bool ok, String detail})> modelFileState(
  String sub,
  String fileName,
) async =>
    (ok: false, detail: '浏览器里没有可写目录（$sub/$fileName）');
