/// 浏览器里没有系统语音引擎（走浏览器的 speechSynthesis，不在这一套里）。
library;

class SystemTtsEngine {
  const SystemTtsEngine({required this.package, required this.name});

  final String package;
  final String name;
}

Future<List<SystemTtsEngine>> listSystemTtsEngines() async =>
    const <SystemTtsEngine>[];

Future<String> probeSystemTts(String? package) async => '浏览器里没有系统语音引擎';

Future<void> speakSystemTts({
  String? package,
  required String text,
  double rate = 0.52,
  double pitch = 1.05,
}) async {
  throw UnsupportedError('浏览器里没有系统语音引擎');
}
