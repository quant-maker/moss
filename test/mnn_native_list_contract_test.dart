import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'retired Java List JNI contract cannot be instantiated from current source',
    () {
      expect(
        File('android/app/src/main/cpp/moss_llm.cpp').existsSync(),
        isFalse,
      );
      expect(
        File(
          'android/app/src/main/kotlin/app/moss/moss/LocalMnnBridge.kt',
        ).existsSync(),
        isFalse,
      );
      for (final String path in <String>[
        'android/app/build.gradle.kts',
        'android/app/src/main/kotlin/app/moss/moss/MainActivity.kt',
        'lib/main.dart',
        'lib/device/chat_reply_page.dart',
        'lib/device/soul_draft_panel.dart',
      ]) {
        final String source = File(path).readAsStringSync();
        expect(source, isNot(contains('Java_app_moss_moss_LocalMnnBridge')));
        expect(source, isNot(contains('LocalMnnBridge.generate')));
        expect(source, isNot(contains('MethodChannel(\'moss/local_llm\')')));
      }
    },
  );

  test(
    'source removal does not erase still-used independent native libraries or channels',
    () {
      expect(File('lib/diag/machine_native_io.dart').existsSync(), isTrue);
      expect(File('lib/device/chat_reply.dart').existsSync(), isTrue);
      expect(File('lib/device/soul_context_models.dart').existsSync(), isTrue);
      final String manifest = File(
        'android/app/src/main/AndroidManifest.xml',
      ).readAsStringSync();
      expect(manifest, contains('android.permission.INTERNET'));
      expect(manifest, contains('BIND_NOTIFICATION_LISTENER_SERVICE'));
      expect(manifest, contains('android.support.FILE_PROVIDER_PATHS'));
      final String activity = File(
        'android/app/src/main/kotlin/app/moss/moss/MainActivity.kt',
      ).readAsStringSync();
      expect(activity, contains('moss/replies'));
      expect(activity, contains('moss/soul_context'));
      expect(activity, contains('videoDownloads.attach(flutterEngine)'));
      expect(
        File(
          'android/app/src/main/kotlin/app/moss/moss/VideoDownloadBridge.kt',
        ).readAsStringSync(),
        contains('moss/video_downloads'),
      );
      expect(activity, isNot(contains('moss/local_llm')));
    },
  );
}
