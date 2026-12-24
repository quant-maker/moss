import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:moss/device/video_downloads.dart';
import 'package:moss/settings/kv_store.dart';
import 'package:moss/settings/settings_file.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    VideoDownloads.invokerForTesting = null;
    VideoDownloads.onProgress = null;
    // MOCK file layer: these tests never create /synthetic paths on disk.
    KvStore.reader = (_) async => null;
    KvStore.writer = (_, _) async =>
        SettingsWriteResult(SettingsStore.data, 'MOCK memory file layer');
    KvStore.prefsLoader = null;
  });

  tearDown(() {
    VideoDownloads.invokerForTesting = null;
    VideoDownloads.onProgress = null;
    KvStore.reader = readNamedJson;
    KvStore.writer = writeNamedJson;
    KvStore.prefsLoader = null;
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test('大 int 文件与 camel/snake 字段按描述符解析，失败回执丢弃旧 URI', () {
    final VideoDownloadRecord local =
        VideoDownloadRecord.fromNative(<Object?, Object?>{
          'id': 'large.mp4',
          'name': 'large.mp4',
          'path': '/synthetic/large.mp4',
          'bytes': 536870912,
          'createdAtMs': 1766000000000,
          'source_url': 'https://media.synthetic.invalid/source.mp4',
          'actual_url': 'https://cdn.synthetic.invalid/actual.mp4',
          'gallerySaved': false,
          'galleryUri': 'content://stale/must-not-survive',
          'gallery_error': 'MOCK gallery denied',
        });
    expect(local.bytes, 536870912);
    expect(local.createdAtMs, 1766000000000);
    expect(local.sourceUrl, 'https://media.synthetic.invalid/source.mp4');
    expect(local.actualUrl, 'https://cdn.synthetic.invalid/actual.mp4');
    expect(local.gallerySaved, isFalse);
    expect(local.galleryUri, isNull);
    expect(local.galleryError, 'MOCK gallery denied');

    final VideoDownloadRecord saved = VideoDownloadRecord.fromNative(
      <Object?, Object?>{
        ...local.toJson(),
        'gallery_saved': true,
        'gallery_uri': 'content://mock/saved',
      }..remove('gallerySaved'),
    );
    expect(saved.gallerySaved, isTrue);
    expect(saved.galleryUri, 'content://mock/saved');
    expect(saved.galleryError, isNull);

    final VideoDownloadRecord explicitFalse =
        VideoDownloadRecord.fromNative(<Object?, Object?>{
          ...local.toJson(),
          'gallerySaved': false,
          'gallery_saved': true,
          'gallery_uri': 'content://mock/stale',
        });
    expect(explicitFalse.gallerySaved, isFalse);
    expect(explicitFalse.galleryUri, isNull);
  });

  test('损坏描述符和 HTTP-like 空回执都不能凭空成为下载成功', () async {
    final List<Object?> badReplies = <Object?>[
      <String, Object?>{'status': 200, 'ok': true},
      <String, Object?>{'ok': false, 'video': _nativeRow()},
      <String, Object?>{'ok': true, 'video': <String, Object?>{}},
      <String, Object?>{
        'ok': true,
        'video': _nativeRow(<String, Object?>{'bytes': -1}),
      },
      <String, Object?>{
        'ok': true,
        'video': _nativeRow(<String, Object?>{'path': ''}),
      },
    ];
    final FakeVideoDownloads fake = FakeVideoDownloads();
    VideoDownloads.invokerForTesting = fake.invoke;
    for (final Object? reply in badReplies) {
      fake.handlers['download'] = (_) => reply;
      await expectLater(
        VideoDownloads.download(url: _url, ticket: 'bad-reply'),
        throwsA(anyOf(isA<FormatException>(), isA<StateError>())),
      );
    }
  });

  test('download/importUri/pick 明确传递 saveGallery，取消只发 ticket', () async {
    final FakeVideoDownloads fake = FakeVideoDownloads();
    fake.handlers['download'] = (Map<String, dynamic> args) =>
        <String, Object?>{'ok': true, 'video': _nativeRow()};
    fake.handlers['importUri'] = (Map<String, dynamic> args) =>
        <String, Object?>{
          'ok': true,
          'video': _nativeRow(<String, Object?>{
            'sourceUrl': args['uri'],
            'actualUrl': '',
          }),
        };
    fake.handlers['pick'] = (Map<String, dynamic> args) => <String, Object?>{
      'ok': true,
      'video': _nativeRow(),
    };
    fake.handlers['cancel'] = (_) => <String, Object?>{'cancelRequested': true};
    VideoDownloads.invokerForTesting = fake.invoke;

    await VideoDownloads.download(url: _url, ticket: 'ticket-default');
    await VideoDownloads.importUri('content://mock/picked');
    expect(await VideoDownloads.pick(), isNotNull);
    await VideoDownloads.download(
      url: _url,
      ticket: 'ticket-private',
      saveGallery: false,
    );
    await VideoDownloads.importUri('content://mock/picked', saveGallery: false);
    await VideoDownloads.pick(saveGallery: false);
    await VideoDownloads.cancel('ticket-private');

    expect(fake.calls.map((call) => call.method), <String>[
      'download',
      'importUri',
      'pick',
      'download',
      'importUri',
      'pick',
      'cancel',
    ]);
    expect(fake.calls[0].arguments, <String, Object?>{
      'url': _url,
      'ticket': 'ticket-default',
      'saveGallery': true,
    });
    expect(fake.calls[1].arguments['saveGallery'], isTrue);
    expect(fake.calls[2].arguments, <String, Object?>{'saveGallery': true});
    expect(fake.calls[3].arguments['saveGallery'], isFalse);
    expect(fake.calls[4].arguments['saveGallery'], isFalse);
    expect(fake.calls[5].arguments['saveGallery'], isFalse);
    expect(fake.calls[6].arguments, <String, Object?>{
      'ticket': 'ticket-private',
    });
  });

  test('KvStore 往返保存相册元数据，物理列表恢复来源但不覆盖文件事实', () async {
    final VideoDownloadRecord original = _row(
      gallerySaved: true,
      galleryUri: 'content://mock/gallery/7',
    );
    expect(await VideoDownloadLibrary.save(original), isTrue);

    final FakeVideoDownloads fake = FakeVideoDownloads();
    fake.handlers['list'] = (_) => <String, Object?>{
      'videos': <Object?>[
        <String, Object?>{
          'id': 'physical.mp4',
          'name': 'physical.mp4',
          'path': original.path,
          'bytes': original.bytes + 128,
          'createdAtMs': original.createdAtMs + 5000,
        },
      ],
    };
    VideoDownloads.invokerForTesting = fake.invoke;

    final List<VideoDownloadRecord> restored =
        await VideoDownloadLibrary.list();
    expect(restored, hasLength(1));
    expect(restored.single.path, original.path);
    expect(restored.single.bytes, original.bytes + 128);
    expect(restored.single.createdAtMs, original.createdAtMs + 5000);
    expect(restored.single.sourceUrl, original.sourceUrl);
    expect(restored.single.actualUrl, original.actualUrl);
    expect(restored.single.gallerySaved, isTrue);
    expect(restored.single.galleryUri, original.galleryUri);

    final List<VideoDownloadRecord> persisted =
        await VideoDownloadLibrary.persisted();
    expect(persisted.single.path, original.path);
    expect(persisted.single.gallerySaved, isTrue);
    expect(persisted.single.galleryUri, 'content://mock/gallery/7');
  });

  test('saveGallery 是独立回调，保留本地 path 和来源并更新 KV；失败清 URI', () async {
    final VideoDownloadRecord original = _row();
    final FakeVideoDownloads fake = FakeVideoDownloads();
    fake.handlers['saveGallery'] = (_) => <String, Object?>{
      'gallerySaved': true,
      'galleryUri': 'content://mock/gallery/new',
    };
    VideoDownloads.invokerForTesting = fake.invoke;

    final VideoGalleryResult result = await VideoDownloads.saveGallery(
      original.path,
    );
    final VideoDownloadRecord saved = original.withGalleryState(result);
    expect(saved.path, original.path);
    expect(saved.sourceUrl, original.sourceUrl);
    expect(saved.actualUrl, original.actualUrl);
    expect(saved.gallerySaved, isTrue);
    expect(saved.galleryUri, 'content://mock/gallery/new');
    expect(await VideoDownloadLibrary.save(saved), isTrue);

    fake.handlers['saveGallery'] = (_) => <String, Object?>{
      'gallerySaved': false,
      'galleryUri': 'content://mock/stale',
      'error': 'MOCK MediaStore not committed',
    };
    final VideoDownloadRecord failed = saved.withGalleryState(
      await VideoDownloads.saveGallery(original.path),
    );
    expect(failed.path, original.path);
    expect(failed.gallerySaved, isFalse);
    expect(failed.galleryUri, isNull);
    expect(failed.galleryError, contains('not committed'));
    expect(fake.calls.map((call) => call.method), <String>[
      'saveGallery',
      'saveGallery',
    ]);
    expect(
      fake.calls.every((call) => call.arguments['path'] == original.path),
      isTrue,
    );
    expect(
      (await VideoDownloadLibrary.persisted()).single.gallerySaved,
      isTrue,
    );
  });

  test('坏 KV 行被隔离，合法元数据仍能 roundtrip；pending 仅描述输入', () async {
    final VideoDownloadRecord valid = _row();
    await KvStore.setStringList(VideoDownloadLibrary.key, <String>[
      'not json',
      '{}',
      jsonEncode(valid.toJson()),
    ]);
    final List<VideoDownloadRecord> rows =
        await VideoDownloadLibrary.persisted();
    expect(rows, hasLength(1));
    expect(rows.single.path, valid.path);

    final FakeVideoDownloads fake = FakeVideoDownloads();
    final List<Object?> pending = <Object?>[
      null,
      <String, Object?>{'kind': 'text', 'text': '分享 $_url'},
      <String, Object?>{'kind': 'file', 'uri': 'content://mock/video'},
      <String, Object?>{'kind': 'unknown', 'value': 'ignored'},
    ];
    fake.handlers['takePending'] = (_) => pending.removeAt(0);
    VideoDownloads.invokerForTesting = fake.invoke;
    expect(await VideoDownloads.takePending(), isNull);
    expect((await VideoDownloads.takePending())!.value, '分享 $_url');
    expect((await VideoDownloads.takePending())!.value, 'content://mock/video');
    expect(await VideoDownloads.takePending(), isNull);
  });
}

const String _url = 'https://media.synthetic.invalid/clip.mp4';

Map<String, Object?> _nativeRow([Map<String, Object?> patch = const {}]) =>
    <String, Object?>{
      'id': 'clip.mp4',
      'name': 'clip.mp4',
      'path': '/synthetic/clip.mp4',
      'sourceUrl': _url,
      'actualUrl': _url,
      'bytes': 524288,
      'sha256': 'mock-sha256',
      'createdAtMs': 1766000000000,
      'gallerySaved': false,
      ...patch,
    };

VideoDownloadRecord _row({bool gallerySaved = false, String? galleryUri}) =>
    VideoDownloadRecord.fromNative(<Object?, Object?>{
      ..._nativeRow(<String, Object?>{
        'id': gallerySaved ? 'physical.mp4' : 'clip.mp4',
        'name': gallerySaved ? 'physical.mp4' : 'clip.mp4',
        'path': gallerySaved
            ? '/synthetic/physical.mp4'
            : '/synthetic/clip.mp4',
        'gallerySaved': gallerySaved,
        'galleryUri': galleryUri,
        if (!gallerySaved) 'galleryError': 'MOCK not requested',
      }),
    });

class FakeVideoDownloads {
  final List<FakeCall> calls = <FakeCall>[];
  final Map<String, Object? Function(Map<String, dynamic>)> handlers =
      <String, Object? Function(Map<String, dynamic>)>{};

  Future<Object?> invoke(String method, Map<String, dynamic> arguments) async {
    calls.add(FakeCall(method, Map<String, dynamic>.of(arguments)));
    final Object? Function(Map<String, dynamic>)? handler = handlers[method];
    if (handler == null) throw StateError('Unexpected MOCK call: $method');
    return handler(arguments);
  }
}

class FakeCall {
  const FakeCall(this.method, this.arguments);
  final String method;
  final Map<String, dynamic> arguments;
}
