import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moss/settings/uninstall_cleanup.dart';

void main() {
  const List<String> removedSources = <String>[
    'android/app/src/main/kotlin/app/moss/moss/LocalMnnBridge.kt',
    'android/app/src/main/cpp/moss_llm.cpp',
    'android/app/src/main/cpp/moss_utf.hpp',
    'android/app/src/main/cpp/CMakeLists.txt',
    'tools/prepare_mnn.sh',
    'lib/companion/local_companion_chat.dart',
    'lib/device/local_companion_model_card.dart',
    'lib/device/local_llm.dart',
    'lib/device/local_llm_io.dart',
    'lib/device/local_llm_web.dart',
    'lib/device/local_llm_models.dart',
    'lib/device/local_llm_models_io.dart',
    'lib/device/local_llm_models_web.dart',
    'lib/device/local_model_panel.dart',
    'lib/device/reply_composer.dart',
  ];

  test('MNN bridge/native/build/downloader source is physically absent', () {
    for (final String path in removedSources) {
      expect(
        File(path).existsSync(),
        isFalse,
        reason: '$path must not ship or be referenced',
      );
    }
  });

  test(
    'Gradle/MainActivity/CMake pipeline no longer loads MNN; other channels survive',
    () {
      final String gradle = File(
        'android/app/build.gradle.kts',
      ).readAsStringSync();
      expect(gradle, isNot(contains('externalNativeBuild')));
      expect(gradle, isNot(contains('mnn-android')));
      expect(gradle, isNot(contains('moss_llm_jni')));
      // ONNX extraction/packaging rules are not an MNN replacement target.
      expect(gradle, contains('useLegacyPackaging = true'));
      expect(gradle, contains('libonnxruntime.so'));

      final String activity = File(
        'android/app/src/main/kotlin/app/moss/moss/MainActivity.kt',
      ).readAsStringSync();
      expect(activity, isNot(contains('LocalMnnBridge')));
      expect(activity, isNot(contains('moss/local_llm')));
      expect(activity, isNot(contains('System.loadLibrary("MNN")')));
      expect(activity, isNot(contains('mnn_native')));
      expect(activity, contains('videoDownloads.attach(flutterEngine)'));
      expect(activity, contains('SoulContextBridge.handle'));
      expect(activity, contains('System.loadLibrary("onnxruntime4j_jni")'));
    },
  );

  test(
    'CI has no MNN preparation or vendor asset; APK verifier is a negative proof',
    () {
      final String workflow = File(
        '.github/workflows/build.yml',
      ).readAsStringSync();
      expect(workflow.toLowerCase(), isNot(contains('prepare_mnn')));
      expect(workflow, isNot(contains('assets/vendor/mnn/LICENSE')));
      final String pubspec = File('pubspec.yaml').readAsStringSync();
      expect(pubspec, isNot(contains('assets/vendor/mnn/')));
      expect(pubspec, contains('version: 0.82.0+820'));

      final String verify = File(
        'tools/verify_android_trial.py',
      ).readAsStringSync();
      expect(verify, contains('MNN runtime/JNI must be absent'));
      expect(verify, contains('MNN dynamic dependency retained'));
      expect(
        verify,
        contains('LocalMnnBridge must be absent from compiled dex'),
      );
      expect(verify, contains('MNN vendor assets must be absent'));
      expect(
        verify,
        contains('libc++_shared.so is deliberately not a negative signal'),
      );
      expect(verify.toLowerCase(), isNot(contains('missing mnn library')));
      expect(
        verify,
        contains('com/masicai/flutteronnxruntime/FlutterOnnxruntimePlugin'),
      );
      expect(
        verify,
        contains('io/flutter/plugins/webviewflutter/WebViewFlutterPlugin'),
      );
    },
  );

  test('active Dart/UI has no native generation or MNN downloader entry', () {
    final String main = File('lib/main.dart').readAsStringSync();
    expect(main, isNot(contains('LocalCompanionChat.reply')));
    expect(main, isNot(contains('LocalLlmEngine')));
    expect(main, isNot(contains('LocalCompanionModelCard')));
    expect(main, isNot(contains("import 'device/local_llm")));
    expect(main, isNot(contains('准备本机模型')));
    final String replies = File(
      'lib/device/chat_reply_page.dart',
    ).readAsStringSync();
    expect(replies, isNot(contains('reply-engine-local')));
    expect(replies, isNot(contains('prepareLocal')));
    final String soul = File(
      'lib/device/soul_draft_panel.dart',
    ).readAsStringSync();
    expect(soul, isNot(contains('soul-model-prepare')));
    expect(soul, isNot(contains('prepareLocal')));
  });

  test(
    'legacy Qwen remains a narrow delete-only cleanup choice with unchanged guard',
    () {
      final ModelCleanupKind? qwen = modelCleanupKind('llm_qwen_06');
      expect(qwen, isNotNull);
      expect(qwen!.label, contains('仅清理'));
      expect(modelCleanupKind('any_other_old_model_folder'), isNull);
      final String inspector = File(
        'lib/settings/uninstall_cleanup_io.dart',
      ).readAsStringSync();
      expect(
        inspector,
        contains('modelDir(kind.name, createIfMissing: false)'),
      );
      expect(inspector, contains('confirmedDirectories'));
      expect(inspector, contains('_readDirectory'));
      expect(inspector, contains('followLinks: false'));
      expect(inspector, isNot(contains('LocalLlmModels')));
    },
  );

  test(
    'cleartext is scoped to loopback; base HTTPS and unrelated model runtimes are intact',
    () {
      final String manifest = File(
        'android/app/src/main/AndroidManifest.xml',
      ).readAsStringSync();
      expect(manifest, contains('android:usesCleartextTraffic="false"'));
      expect(
        manifest,
        contains(
          'android:networkSecurityConfig="@xml/network_security_config"',
        ),
      );
      expect(manifest, isNot(contains('android:usesCleartextTraffic="true"')));
      final String config = File(
        'android/app/src/main/res/xml/network_security_config.xml',
      ).readAsStringSync();
      expect(
        config,
        contains('<base-config cleartextTrafficPermitted="false" />'),
      );
      expect(
        config,
        contains('<domain-config cleartextTrafficPermitted="true">'),
      );
      expect(config, contains('>127.0.0.1</domain>'));
      expect(config, contains('>localhost</domain>'));
      expect(config, isNot(contains('0.0.0.0')));
      expect(config, isNot(contains('192.168.')));
      expect(
        File('lib/diag/machine_native_io.dart').readAsStringSync(),
        contains('modelFileState'),
      );
      expect(
        File('lib/ui/machine_tile.dart').readAsStringSync(),
        contains('libsherpa-onnx-c-api.so'),
      );
      expect(
        File('pubspec.yaml').readAsStringSync(),
        contains('flutter_onnxruntime:'),
      );
    },
  );
}
