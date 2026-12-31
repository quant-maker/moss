import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import 'asr_audio.dart';
import 'tiny_asr_native.dart';

/// One serialized worker for all local ASR requests. Models survive between
/// utterances; file reading and synchronous FFI decoding cannot block Flutter.
class AsrWorker {
  static Future<void> _queue = Future<void>.value();
  static _Worker? _active;
  static Timer? _idle;

  static Future<T> _serial<T>(Future<T> Function() action) {
    final result = _queue.then((_) => action());
    _queue = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  static Future<String?> transcribe(
    String kind,
    String directory,
    String wav,
  ) => _serial(() async {
    _idle?.cancel();
    final worker = _active ??= _Worker();
    try {
      final text = await worker.request(<String, String>{
        'kind': kind,
        'directory': directory,
        'wav': wav,
      });
      return text.isEmpty ? null : text;
    } catch (_) {
      worker.kill();
      if (identical(_active, worker)) _active = null;
      rethrow;
    } finally {
      _idle = Timer(const Duration(minutes: 2), () {
        unawaited(release());
      });
    }
  });

  static Future<void> release() => _serial(() async {
    _idle?.cancel();
    _idle = null;
    final worker = _active;
    _active = null;
    if (worker == null) return;
    try {
      await worker.request(const <String, String>{'kind': 'dispose'});
    } finally {
      worker.kill();
    }
  });
}

class _Worker {
  _Worker() {
    _events.listen((message) {
      if (message is SendPort) {
        if (!_port.isCompleted) _port.complete(message);
      } else if (message is Map) {
        final pending = _pending;
        _pending = null;
        if (message['error'] is String) {
          pending?.completeError(StateError(message['error'] as String));
        } else {
          pending?.complete(message['text'] as String);
        }
      } else {
        final error = StateError('本机识别进程已退出：${message ?? '没有返回结果'}');
        if (!_port.isCompleted) _port.completeError(error);
        _pending?.completeError(error);
        _pending = null;
      }
    });
    unawaited(
      Isolate.spawn(
        _runAsrWorker,
        _events.sendPort,
        onError: _events.sendPort,
        onExit: _events.sendPort,
      ).then(
        (isolate) {
          _isolate = isolate;
        },
        onError: (Object e, StackTrace s) {
          if (!_port.isCompleted) _port.completeError(e, s);
        },
      ),
    );
  }

  final ReceivePort _events = ReceivePort();
  final Completer<SendPort> _port = Completer<SendPort>();
  Isolate? _isolate;
  Completer<String>? _pending;

  Future<String> request(Map<String, String> message) async {
    final port = await _port.future;
    final pending = Completer<String>();
    _pending = pending;
    port.send(message);
    return pending.future;
  }

  void kill() {
    _isolate?.kill(priority: Isolate.immediate);
    _events.close();
  }
}

void _runAsrWorker(SendPort replies) {
  final requests = ReceivePort();
  TinyAsrNative? tiny;
  sherpa.OfflineRecognizer? sense;
  String? loaded;
  void unload() {
    tiny?.dispose();
    tiny = null;
    sense?.free();
    sense = null;
    loaded = null;
  }

  replies.send(requests.sendPort);
  requests.listen((dynamic raw) {
    final message = Map<String, String>.from(raw as Map);
    try {
      if (message['kind'] == 'dispose') {
        unload();
        replies.send(<String, String>{'text': ''});
        // The caller kills the acknowledged worker. Closing here could race
        // the onExit notification against the final reply.
        return;
      }
      final kind = message['kind']!;
      final directory = message['directory']!;
      final samples = decodeAsrWav(File(message['wav']!).readAsBytesSync());
      if (samples.isEmpty) {
        replies.send(<String, String>{'text': ''});
        return;
      }
      if (loaded != '$kind:$directory') {
        unload();
        if (kind == 'tinyasr') {
          tiny = TinyAsrNative(directory);
        } else if (kind == 'sensevoice') {
          sherpa.initBindings();
          sense = sherpa.OfflineRecognizer(
            sherpa.OfflineRecognizerConfig(
              model: sherpa.OfflineModelConfig(
                senseVoice: sherpa.OfflineSenseVoiceModelConfig(
                  model: '$directory/model.int8.onnx',
                  language: 'zh',
                  useInverseTextNormalization: true,
                ),
                tokens: '$directory/tokens.txt',
                numThreads: 2,
              ),
            ),
          );
        } else {
          throw StateError('不支持的本机识别模型：$kind');
        }
        loaded = '$kind:$directory';
      }
      String text;
      if (tiny != null) {
        text = tiny!.transcribe(samples);
      } else {
        final stream = sense!.createStream();
        try {
          stream.acceptWaveform(samples: samples, sampleRate: 16000);
          sense!.decode(stream);
          text = sense!.getResult(stream).text.trim();
        } finally {
          stream.free();
        }
      }
      replies.send(<String, String>{'text': text});
    } catch (error) {
      unload();
      replies.send(<String, String>{'error': '$error'});
    }
  });
}
