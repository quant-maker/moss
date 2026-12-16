/// 系统自带的语音引擎（不占空间、不用下载）。
///
/// 主人 12-16：「系统语音引擎搜出来是一些 APP，能用系统语音最好，不占空间」。
/// 他手机上的 flutter_tts 拿到空语言列表——但那不代表没有引擎：
/// ColorOS 这类 ROM 常常装了引擎却没设默认，flutter_tts 内部初始化失败就什么都不报。
/// 走自己的通道（`moss/tts`，`SystemTts.kt`）按包名显式初始化，能用就用。
library;

export 'system_tts_web.dart' if (dart.library.io) 'system_tts_io.dart';
