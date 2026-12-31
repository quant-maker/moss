/// Direct bindings to the vendored TinyASR C API v10. Only used in the ASR
/// worker isolate; native model and stream pointers never cross an isolate.
library;

import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'asr_audio.dart';

typedef _LoadC =
    Pointer<Void> Function(Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>, Size);
typedef _LoadD =
    Pointer<Void> Function(Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>, int);
typedef _NewC =
    Pointer<Void> Function(
      Pointer<Void>,
      Pointer<Utf8>,
      Uint32,
      Pointer<Utf8>,
      Size,
    );
typedef _NewD =
    Pointer<Void> Function(
      Pointer<Void>,
      Pointer<Utf8>,
      int,
      Pointer<Utf8>,
      int,
    );
typedef _FreeC = Void Function(Pointer<Void>);
typedef _FreeD = void Function(Pointer<Void>);
typedef _PushC = Void Function(Pointer<Void>, Pointer<Float>, Size);
typedef _PushD = void Function(Pointer<Void>, Pointer<Float>, int);

class TinyAsrNative {
  TinyAsrNative(String directory, {DynamicLibrary? runtime}) {
    final library =
        runtime ??
        DynamicLibrary.open(
          Platform.isWindows
              ? 'tinyasr.dll'
              : Platform.isMacOS
              ? '${File(Platform.resolvedExecutable).parent.parent.path}/Frameworks/libtinyasr.dylib'
              : Platform.isIOS
              ? 'libtinyasr.dylib'
              : 'libtinyasr.so',
        );
    final version = library.lookupFunction<Uint32 Function(), int Function()>(
      'tinyasr_version',
    )();
    if (version != 10) throw StateError('TinyASR API 版本不匹配：$version，需要 10');
    final load = library.lookupFunction<_LoadC, _LoadD>('tinyasr_load_file');
    _free = library.lookupFunction<_FreeC, _FreeD>('tinyasr_free');
    _newFile = library.lookupFunction<_NewC, _NewD>('tinyasr_file_new');
    _push = library.lookupFunction<_PushC, _PushD>('tinyasr_file_push');
    _finish = library.lookupFunction<_FreeC, _FreeD>('tinyasr_file_finish');
    _freeFile = library.lookupFunction<_FreeC, _FreeD>('tinyasr_file_free');
    _next = library
        .lookupFunction<
          Pointer<Utf8> Function(Pointer<Void>),
          Pointer<Utf8> Function(Pointer<Void>)
        >('tinyasr_file_next');
    final model = '$directory/zh.tzf'.toNativeUtf8();
    final vad = '$directory/silero_vad.onnx'.toNativeUtf8();
    final error = calloc<Uint8>(1024).cast<Utf8>();
    try {
      _model = load(model, vad, error, 1024);
      if (_model == nullptr) {
        throw StateError('TinyASR 加载失败：${error.toDartString()}');
      }
    } finally {
      calloc.free(model);
      calloc.free(vad);
      calloc.free(error);
    }
    // Two threads, deliberately no target-specific CPU flags: the APK must also
    // run on ARM64 devices without the newest dot-product/i8mm instructions.
    library.lookupFunction<
      Void Function(Pointer<Void>, Uint32),
      void Function(Pointer<Void>, int)
    >('tinyasr_set_threads')(_model, 2);
  }

  Pointer<Void> _model = nullptr;
  late final _FreeD _free;
  late final _NewD _newFile;
  late final _PushD _push;
  late final _FreeD _finish;
  late final _FreeD _freeFile;
  late final Pointer<Utf8> Function(Pointer<Void>) _next;

  String transcribe(Float32List samples) {
    if (_model == nullptr) throw StateError('TinyASR 已释放');
    final language = 'zh'.toNativeUtf8();
    final error = calloc<Uint8>(1024).cast<Utf8>();
    Pointer<Void> file = nullptr;
    // Bound native audio allocation. The WAV itself is already bounded by the
    // recording UI; this buffer never grows with a long file.
    final buffer = calloc<Float>(16000);
    final pieces = <String>[];
    void drain() {
      while (true) {
        final value = _next(file);
        if (value == nullptr) break;
        pieces.add(value.toDartString()); // copy before the next native call
      }
    }

    try {
      file = _newFile(_model, language, 4, error, 1024);
      if (file == nullptr) {
        throw StateError('TinyASR 无法识别：${error.toDartString()}');
      }
      for (var at = 0; at < samples.length; at += 16000) {
        final end = (at + 16000).clamp(0, samples.length);
        final chunk = Float32List.sublistView(samples, at, end);
        buffer.asTypedList(chunk.length).setAll(0, chunk);
        _push(file, buffer, chunk.length);
        drain();
      }
      _finish(file);
      drain();
      return tinyAsrWordsText(pieces);
    } finally {
      if (file != nullptr) _freeFile(file);
      calloc.free(buffer);
      calloc.free(language);
      calloc.free(error);
    }
  }

  void dispose() {
    if (_model != nullptr) _free(_model);
    _model = nullptr;
  }
}
