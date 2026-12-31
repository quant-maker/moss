// Manual native integration check using explicitly supplied PUBLIC test audio.
// dart run tool/tinyasr_smoke.dart <library> <model-dir> <wav>
import 'dart:ffi';
import 'dart:io';

import 'package:moss/voice/asr_audio.dart';
import 'package:moss/voice/tiny_asr_native.dart';

void main(List<String> args) {
  if (args.length != 3) {
    stderr.writeln('Usage: tinyasr_smoke.dart <library> <model-dir> <wav>');
    exitCode = 2;
    return;
  }
  final samples = decodeAsrWav(File(args[2]).readAsBytesSync());
  final timer = Stopwatch()..start();
  final engine = TinyAsrNative(
    args[1],
    runtime: DynamicLibrary.open(File(args[0]).absolute.path),
  );
  stdout.writeln('Model loaded: ${timer.elapsedMilliseconds} ms');
  try {
    for (var attempt = 0; attempt < 2; attempt++) {
      timer.reset();
      final text = engine.transcribe(samples);
      if (text.isEmpty) {
        throw StateError('No transcript from the supplied speech fixture');
      }
      stdout.writeln(
        'Pass ${attempt + 1}: ${timer.elapsedMilliseconds} ms / ${samples.length / 16000}s audio',
      );
      stdout.writeln(text);
    }
  } finally {
    engine.dispose();
  }
}
