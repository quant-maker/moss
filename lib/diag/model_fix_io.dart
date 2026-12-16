/// 体检单里「没下载」的那几行，当场就能下。
///
/// 为什么放在这里而不是 main.dart：体检单是独立组件（`lib/ui/machine_tile.dart`），
/// 不该为了一个下载按钮把整个聊天页的状态拽进来。io/web 两套实现，
/// 浏览器上没有离线引擎，按钮就不出现。
library;

import '../image/upscaler_io.dart';
import '../voice/local_asr_io.dart';
import '../voice/local_tts_io.dart';
import '../voice/tts_engine.dart' show kTtsModelKokoro;

/// 手机上能下；浏览器上不能。
const bool modelFixSupported = true;

/// 按种类把模型下下来（`asr_dolphin` / `asr_sensevoice` / `tts_kokoro` / `upscale`）。
Future<void> downloadModel(
  String kind, {
  void Function(double progress)? onProgress,
}) async {
  switch (kind) {
    case 'asr_dolphin':
      final asr = await LocalAsrImpl.create(kind: 'dolphin');
      await asr.download(onProgress: onProgress);
    case 'asr_sensevoice':
      final asr = await LocalAsrImpl.create(kind: 'sensevoice');
      await asr.download(onProgress: onProgress);
    case 'tts_kokoro':
      final tts = await LocalTtsImpl.create(model: kTtsModelKokoro);
      await tts.download(onProgress: onProgress);
    case 'upscale':
      await UpscaleModel.download(onProgress: onProgress);
    default:
      throw StateError('不认识的模型：$kind');
  }
}
