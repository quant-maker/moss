import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moss/device/video_download_page.dart';
import 'package:moss/device/video_downloads.dart';
import 'package:moss/device/video_lookup.dart';
import 'package:moss/main.dart' show ChatPage, ChatStore, Message, Settings;
import 'package:moss/scene/scene_stage.dart' show SceneMood;
import 'package:moss/settings/kv_store.dart';
import 'package:moss/settings/settings_file.dart';
import 'package:moss/ui/chat_app_bar.dart';
import 'package:moss/ui/theme.dart';
import 'package:moss/ui/tokens.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PageFake fake;

  setUp(() {
    AppPalette.resetSkin();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    KvStore.reader = (_) async => null;
    KvStore.writer = (_, _) async =>
        SettingsWriteResult(SettingsStore.data, 'MOCK memory file layer');
    KvStore.prefsLoader = null;
    fake = PageFake();
    fake.sync('takePending', (_) => null);
    fake.sync('list', (_) => <String, Object?>{'videos': <Object?>[]});
    VideoDownloads.invokerForTesting = fake.invoke;
    VideoDownloads.onProgress = null;
  });

  tearDown(() {
    VideoDownloads.invokerForTesting = null;
    VideoDownloads.onProgress = null;
    KvStore.reader = readNamedJson;
    KvStore.writer = writeNamedJson;
    KvStore.prefsLoader = null;
    SharedPreferences.setMockInitialValues(<String, Object>{});
    AppPalette.resetSkin();
  });

  group('decodeVideoLookup synthetic output', () {
    test('接受嵌套 JSON/String 与 Map，过滤私网/blob/伪平台地址', () {
      final Map<String, Object?> body = <String, Object?>{
        'pageUrl': 'https://media.synthetic.invalid/watch/index.html',
        'sources': <Object?>[
          '/relative/clip.mp4',
          'https://cdn.synthetic.invalid/movie.webm',
          'https://127.0.0.1/private.mp4',
          'blob:https://media.synthetic.invalid/not-a-file',
          'https://douyin.com.evil.example/not-a-video',
          null,
        ],
      };
      final VideoLookupResult nested = decodeVideoLookup(
        jsonEncode(jsonEncode(body)),
      );
      expect(nested.links.map((link) => link.uri.toString()), <String>[
        'https://media.synthetic.invalid/relative/clip.mp4',
        'https://cdn.synthetic.invalid/movie.webm',
      ]);
      expect(nested.onlyBlockedStreams, isFalse);

      final VideoLookupResult direct = decodeVideoLookup(body);
      expect(direct.links, hasLength(2));
      expect(direct.pageUrl, body['pageUrl']);

      final VideoLookupResult blocked = decodeVideoLookup(<String, Object?>{
        'pageUrl': 'https://media.synthetic.invalid/watch',
        'sources': <Object?>[
          'blob:https://media.synthetic.invalid/a',
          'https://192.168.1.8/a.mp4',
        ],
      });
      expect(blocked.links, isEmpty);
      expect(blocked.onlyBlockedStreams, isTrue);
      expect(() => decodeVideoLookup('not-json'), throwsFormatException);
    });
  });

  testWidgets('合法分享文案只有点击后才 download，参数与本地回执分别核对', (tester) async {
    fake.sync(
      'download',
      (Map<String, dynamic> args) => <String, Object?>{
        'ok': true,
        'video': _nativeRow(sourceUrl: args['url']! as String),
      },
    );
    await _pumpPage(tester);

    const String share = '主人提供的 MOCK 分享 https://v.douyin.com/AbC/ 后面的文案';
    await tester.enterText(
      find.byKey(const ValueKey('video-download-url')),
      share,
    );
    await tester.pump();
    expect(fake.calls.where((call) => call.method == 'download'), isEmpty);

    await _tap(tester, 'video-download-submit');
    await tester.pump();
    await tester.pump();
    final List<FakeCall> downloads = fake.calls
        .where((call) => call.method == 'download')
        .toList();
    expect(downloads, hasLength(1));
    expect(downloads.single.arguments['url'], 'https://v.douyin.com/AbC/');
    expect(downloads.single.arguments['saveGallery'], isTrue);
    expect(
      (downloads.single.arguments['ticket']! as String).isNotEmpty,
      isTrue,
    );
    expect(
      (downloads.single.arguments['ticket']! as String).length,
      lessThan(128),
    );

    expect(find.byKey(const ValueKey('video-entry-clip.mp4')), findsOneWidget);
    expect(_status(tester), contains('文件已保存在 Moss 私有目录'));
    expect(_status(tester), isNot(contains('系统相册也已写入')));
    final VideoDownloadRecord stored =
        (await VideoDownloadLibrary.persisted()).single;
    expect(stored.path, '/synthetic/clip.mp4');
    expect(stored.gallerySaved, isFalse);
  });

  testWidgets('进行中重复点击不重复下载，progress 与取消只表示 requested', (tester) async {
    final Completer<Object?> gate = Completer<Object?>();
    fake.handlers['download'] = (_) => gate.future;
    fake.sync('cancel', (_) => <String, Object?>{'cancelRequested': true});
    await _pumpPage(tester);
    await tester.enterText(
      find.byKey(const ValueKey('video-download-url')),
      _url,
    );
    await _tap(tester, 'video-download-submit');
    await tester.pump();
    await _tap(tester, 'video-download-submit');
    await tester.pump();
    expect(fake.calls.where((call) => call.method == 'download'), hasLength(1));

    final FakeCall download = fake.calls.firstWhere(
      (call) => call.method == 'download',
    );
    final String ticket = download.arguments['ticket']! as String;
    VideoDownloads.onProgress!(
      VideoDownloadProgress(
        ticket: ticket,
        done: 524288,
        total: 1048576,
        stage: 'MOCK reading',
      ),
    );
    await tester.pump();
    expect(find.textContaining('已读取 0.50 MiB / 1.00 MiB'), findsOneWidget);

    await _tap(tester, 'video-download-cancel');
    await tester.pump();
    await _tap(tester, 'video-download-cancel');
    await tester.pump();
    final List<FakeCall> cancels = fake.calls
        .where((call) => call.method == 'cancel')
        .toList();
    expect(cancels, hasLength(1));
    expect(cancels.single.arguments, <String, Object?>{'ticket': ticket});
    expect(_status(tester), contains('已请求停止'));
    expect(_status(tester), contains('尚未收到取消完成回执'));
    expect(find.byKey(const ValueKey('video-entry-clip.mp4')), findsNothing);

    gate.complete(<String, Object?>{'ok': true, 'video': _nativeRow()});
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(_status(tester), contains('文件已保存在 Moss 私有目录'));
    expect(_status(tester), isNot(contains('已请求停止')));
  });

  testWidgets('HTTP-like 有 ok 但没有 video：显示失败，不新增文件成功记录', (tester) async {
    fake.sync(
      'download',
      (_) => <String, Object?>{
        'ok': true,
        'status': 200,
        'headers': <String, Object?>{'content-type': 'video/mp4'},
      },
    );
    await _pumpPage(tester);
    await tester.enterText(
      find.byKey(const ValueKey('video-download-url')),
      _url,
    );
    await _tap(tester, 'video-download-submit');
    await tester.pump();
    await tester.pump();

    expect(_status(tester), contains('没有成功下载'));
    expect(_status(tester), isNot(contains('文件已保存')));
    expect(find.byKey(const ValueKey('video-entry-clip.mp4')), findsNothing);
    expect(await VideoDownloadLibrary.persisted(), isEmpty);
  });

  testWidgets('原生访问失败永远不落成功回执，页面其它内容仍可用', (tester) async {
    fake.handlers['download'] = (_) async => throw StateError('MOCK offline');
    await _pumpPage(tester);
    await tester.enterText(
      find.byKey(const ValueKey('video-download-url')),
      _url,
    );
    await _tap(tester, 'video-download-submit');
    await tester.pump();
    await tester.pump();
    expect(_status(tester), contains('MOCK offline'));
    expect(_status(tester), isNot(contains('文件已保存')));
    expect(find.byKey(const ValueKey('video-download-url')), findsOneWidget);
    expect(find.byKey(const ValueKey('video-entry-clip.mp4')), findsNothing);
  });

  testWidgets('KV 失败不抹掉已经返回的物理文件，也不反说下载失败', (tester) async {
    KvStore.writer = (_, _) async => throw StateError('MOCK KV unavailable');
    KvStore.prefsLoader = () async =>
        throw StateError('MOCK prefs unavailable');
    fake.sync(
      'download',
      (_) => <String, Object?>{'ok': true, 'video': _nativeRow()},
    );
    await _pumpPage(tester);
    await tester.enterText(
      find.byKey(const ValueKey('video-download-url')),
      _url,
    );
    await _tap(tester, 'video-download-submit');
    await tester.pump();
    await tester.pump();

    expect(_status(tester), contains('文件已保存在 Moss 私有目录'));
    expect(_status(tester), contains('/synthetic/clip.mp4'));
    expect(_status(tester), contains('KvStore'));
    expect(_status(tester), isNot(contains('没有成功下载')));
    expect(find.byKey(const ValueKey('video-entry-clip.mp4')), findsOneWidget);
  });

  testWidgets('分享 content URI 只待确认；关闭相册后 importUri 明确传 false', (tester) async {
    fake.sync(
      'takePending',
      (_) => <String, Object?>{
        'kind': 'file',
        'uri': 'content://mock/shared-video',
      },
    );
    fake.sync(
      'importUri',
      (Map<String, dynamic> args) => <String, Object?>{
        'ok': true,
        'video': _nativeRow(sourceUrl: args['uri']! as String, actualUrl: ''),
      },
    );
    await _pumpPage(tester);
    expect(find.byKey(const ValueKey('video-import-shared')), findsOneWidget);
    expect(fake.calls.where((call) => call.method == 'importUri'), isEmpty);
    expect(_status(tester), contains('只有你点'));

    await _tap(tester, 'video-save-gallery');
    await tester.pump();
    await _tap(tester, 'video-import-shared');
    await tester.pump();
    await tester.pump();
    final FakeCall imported = fake.calls.singleWhere(
      (call) => call.method == 'importUri',
    );
    expect(imported.arguments, <String, Object?>{
      'uri': 'content://mock/shared-video',
      'saveGallery': false,
    });
    expect(
      (await VideoDownloadLibrary.persisted()).single.gallerySaved,
      isFalse,
    );
    expect(
      (await VideoDownloadLibrary.persisted()).single.sourceUrl,
      'content://mock/shared-video',
    );
  });

  testWidgets('分享文本只预填，不自动请求网络；无 public result 也有完整页面', (tester) async {
    fake.sync(
      'takePending',
      (_) => <String, Object?>{
        'kind': 'text',
        'text': '复制 https://v.douyin.com/OnlyPrefill/ 再打开',
      },
    );
    await _pumpPage(tester);
    final TextField input = tester.widget(
      find.byKey(const ValueKey('video-download-url')),
    );
    expect(input.controller!.text, 'https://v.douyin.com/OnlyPrefill/');
    expect(fake.calls.where((call) => call.method == 'download'), isEmpty);
    expect(_status(tester), contains('是否下载由你确认'));
    expect(find.byKey(const ValueKey('video-download-submit')), findsOneWidget);
    expect(find.textContaining('还没有已核验的本地视频'), findsOneWidget);
  });

  testWidgets('历史由 MOCK KV+物理列表恢复，预览不打开；相册/来源/分享各自调用', (tester) async {
    await VideoDownloadLibrary.save(_row());
    fake.sync(
      'list',
      (_) => <String, Object?>{
        'videos': <Object?>[
          <String, Object?>{
            'id': 'clip.mp4',
            'name': 'clip.mp4',
            'path': '/synthetic/clip.mp4',
            'bytes': 524288,
            'createdAtMs': 1766000000000,
          },
        ],
      },
    );
    fake.sync(
      'saveGallery',
      (_) => <String, Object?>{
        'gallerySaved': false,
        'galleryUri': 'content://mock/stale',
        'error': 'MOCK MediaStore rejected commit',
      },
    );
    fake.sync('openUrl', (_) => null);
    fake.sync('share', (_) => null);
    await _pumpPage(tester);

    expect(find.byKey(const ValueKey('video-entry-clip.mp4')), findsOneWidget);
    expect(find.textContaining('/synthetic/clip.mp4'), findsWidgets);
    expect(find.textContaining('来源：media.synthetic.invalid'), findsWidgets);
    expect(
      find.byKey(const ValueKey('video-preview-clip.mp4')),
      findsOneWidget,
    );
    // Deliberately do not tap preview: LocalVideoPage would touch dart:io.

    await _tap(tester, 'video-gallery-clip.mp4');
    await tester.pump();
    await tester.pump();
    expect(_status(tester), isNot(contains('没有保存进系统相册')));
    expect(_status(tester), contains('系统相册未写入'));
    expect(_status(tester), contains('rejected commit'));
    expect(_status(tester), isNot(contains('系统相册也已写入')));
    VideoDownloadRecord stored =
        (await VideoDownloadLibrary.persisted()).single;
    expect(stored.path, '/synthetic/clip.mp4');
    expect(stored.sourceUrl, _url);
    expect(stored.gallerySaved, isFalse);
    expect(stored.galleryUri, isNull);

    fake.sync(
      'saveGallery',
      (_) => <String, Object?>{
        'gallerySaved': true,
        'galleryUri': 'content://mock/gallery/committed',
      },
    );
    await _tap(tester, 'video-gallery-clip.mp4');
    await tester.pump();
    await tester.pump();
    expect(_status(tester), contains('系统相册也已写入'));
    stored = (await VideoDownloadLibrary.persisted()).single;
    expect(stored.path, '/synthetic/clip.mp4');
    expect(stored.gallerySaved, isTrue);
    expect(stored.galleryUri, 'content://mock/gallery/committed');

    await _tap(tester, 'video-source-clip.mp4');
    await tester.pump();
    await _tap(tester, 'video-share-clip.mp4');
    await tester.pump();
    expect(
      fake.calls.singleWhere((call) => call.method == 'openUrl').arguments,
      <String, Object?>{'url': _url},
    );
    expect(
      fake.calls.singleWhere((call) => call.method == 'share').arguments,
      <String, Object?>{'path': '/synthetic/clip.mp4'},
    );
    expect(fake.calls.where((call) => call.method == 'download'), isEmpty);
  });

  testWidgets('历史读取失败显示错误而不是空白或永久无内容 spinner', (tester) async {
    fake.handlers['list'] = (_) async =>
        throw StateError('MOCK native list down');
    await _pumpPage(tester);
    expect(_status(tester), contains('没有读到下载历史或分享内容'));
    expect(find.byKey(const ValueKey('video-download-url')), findsOneWidget);
    expect(find.byKey(const ValueKey('video-download-submit')), findsOneWidget);
  });

  testWidgets('手机更多菜单完整回调下载页，并保留历史会话回调', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    int downloads = 0;
    int history = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          appBar: ChatAppBar(
            title: 'Moss',
            status: 'MOCK',
            mood: SceneMood.idle,
            onFootprints: () {},
            onComfy: () {},
            onNewChat: () {},
            onSettings: () {},
            onHistory: () => history++,
            onVideoDownloads: () => downloads++,
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('more-menu')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const ValueKey('chat-video-downloads')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(downloads, 1);

    await tester.tap(find.byKey(const ValueKey('more-menu')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('历史会话'));
    await tester.pump();
    expect(history, 1);
  });

  testWidgets('open_video_download 工具只打开 Android 确认页，不自动下载', (tester) async {
    await Settings(
      baseUrl: 'https://never-called.synthetic.invalid/v1',
      apiKey: 'unit-test-only',
      model: 'never-called',
      persona: '',
    ).save();
    await ChatStore.save(const <Message>[]);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await tester.pumpWidget(
        MaterialApp(theme: AppTheme.dark(), home: const ChatPage()),
      );
      for (int i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 25));
      }
      final dynamic state = tester.state(find.byType(ChatPage));
      const String share = '只解析这段 https://v.douyin.com/ToolOpensOnly/ 分享';
      final String result =
          await state.debugVideoDownloadToolForTesting(<String, dynamic>{
                'url': share,
              })
              as String;
      await tester.pump();
      await tester.pump();
      expect(result, contains('只打开页面并未获取/下载文件'));
      expect(find.byType(VideoDownloadPage), findsOneWidget);
      final TextField input = tester.widget(
        find.byKey(const ValueKey('video-download-url')),
      );
      expect(input.controller!.text, share);
      expect(fake.calls.where((call) => call.method == 'download'), isEmpty);
      expect(fake.calls.where((call) => call.method == 'importUri'), isEmpty);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}

const String _url = 'https://media.synthetic.invalid/clip.mp4';

Map<String, Object?> _nativeRow({String? sourceUrl, String? actualUrl}) =>
    <String, Object?>{
      'id': 'clip.mp4',
      'name': 'clip.mp4',
      'path': '/synthetic/clip.mp4',
      'sourceUrl': sourceUrl ?? _url,
      'actualUrl': actualUrl ?? _url,
      'bytes': 524288,
      'sha256': 'MOCK-descriptor-only',
      'createdAtMs': 1766000000000,
      'gallerySaved': false,
      'galleryError': 'MOCK gallery not saved',
    };

VideoDownloadRecord _row() => VideoDownloadRecord.fromNative(_nativeRow());

Future<void> _pumpPage(WidgetTester tester) async {
  tester.view.physicalSize = const Size(800, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(theme: AppTheme.dark(), home: const VideoDownloadPage()),
  );
  await tester.pump();
  await tester.pump();
}

Future<void> _tap(WidgetTester tester, String key) async {
  final Finder target = find.byKey(ValueKey<String>(key));
  await tester.ensureVisible(target);
  await tester.pump();
  await tester.tap(target);
}

String _status(WidgetTester tester) => tester
    .widget<Text>(find.byKey(const ValueKey('video-download-status')))
    .data!;

class PageFake {
  final List<FakeCall> calls = <FakeCall>[];
  final Map<String, Future<Object?> Function(Map<String, dynamic>)> handlers =
      <String, Future<Object?> Function(Map<String, dynamic>)>{};

  void sync(String method, Object? Function(Map<String, dynamic>) handler) {
    handlers[method] = (Map<String, dynamic> args) async => handler(args);
  }

  Future<Object?> invoke(String method, Map<String, dynamic> arguments) {
    calls.add(FakeCall(method, Map<String, dynamic>.of(arguments)));
    final Future<Object?> Function(Map<String, dynamic>)? handler =
        handlers[method];
    if (handler == null) throw StateError('Unexpected MOCK call: $method');
    return handler(arguments);
  }
}

class FakeCall {
  const FakeCall(this.method, this.arguments);
  final String method;
  final Map<String, dynamic> arguments;
}
