import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moss/device/video_browser_page.dart';
import 'package:moss/device/video_downloads.dart';
import 'package:moss/device/video_link.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late List<_Call> calls;
  late VideoDownloadInvoker responder;

  setUp(() {
    calls = <_Call>[];
    responder = (String method, Map<String, dynamic> arguments) async {
      calls.add(_Call(method, Map<String, dynamic>.of(arguments)));
      switch (method) {
        case 'loginPage':
          final String platform = arguments['platform']! as String;
          final String? url = officialVideoLoginUrl(platform);
          if (url == null) {
            throw PlatformException(code: 'UNSUPPORTED_PLATFORM');
          }
          return <String, Object?>{'platform': platform, 'url': url};
        case 'authorizeSession':
          final String platform = arguments['platform']! as String;
          return <String, Object?>{
            'authorized': true,
            'platform': platform,
            'host': Uri.parse(officialVideoLoginUrl(platform)!).host,
            'scope': 'in_memory_official_host',
          };
        case 'clearSessionAuthorization':
          return <String, Object?>{'cleared': true, 'siteLogout': false};
        case 'download':
          final String url = arguments['url']! as String;
          return <String, Object?>{
            'ok': true,
            'video': <String, Object?>{
              'id': 'synthetic.mp4',
              'name': 'synthetic.mp4',
              'path': '/synthetic/synthetic.mp4',
              'sourceUrl': url,
              'actualUrl': url,
              'bytes': 1024,
              'sha256': 'synthetic-descriptor',
              'createdAtMs': 1,
              'gallerySaved': false,
            },
          };
        default:
          throw StateError('Unexpected synthetic method: $method');
      }
    };
    VideoDownloads.invokerForTesting = responder;
  });

  tearDown(() {
    VideoDownloads.invokerForTesting = null;
  });

  test(
    'official login templates are scoped and unsupported input fails',
    () async {
      final VideoLoginPage douyin = await VideoDownloads.loginPage('douyin');
      final VideoLoginPage shipinhao = await VideoDownloads.loginPage(
        'shipinhao',
      );
      expect(douyin.uri.toString(), 'https://www.douyin.com/');
      expect(shipinhao.uri.toString(), 'https://channels.weixin.qq.com/');
      expect(officialVideoLoginUrl('generic'), isNull);
      expect(calls.map((call) => call.arguments), <Map<String, dynamic>>[
        <String, dynamic>{'platform': 'douyin'},
        <String, dynamic>{'platform': 'shipinhao'},
      ]);
      await expectLater(
        VideoDownloads.loginPage('generic'),
        throwsArgumentError,
      );
    },
  );

  test(
    'mismatched native login or grant host is rejected before navigation',
    () async {
      VideoDownloads.invokerForTesting =
          (String method, Map<String, dynamic> arguments) async =>
              <String, Object?>{
                'platform': 'shipinhao',
                'url': 'https://channels.weixin.qq.com/',
              };
      await expectLater(VideoDownloads.loginPage('douyin'), throwsStateError);

      VideoDownloads.invokerForTesting =
          (String method, Map<String, dynamic> arguments) async =>
              <String, Object?>{
                'authorized': true,
                'platform': 'douyin',
                'host': 'www.douyin.com.evil.invalid',
                'scope': 'in_memory_official_host',
              };
      await expectLater(
        VideoDownloads.authorizeSession('douyin'),
        throwsStateError,
      );
    },
  );

  test(
    'grant wrappers exchange only platform and non-secret descriptors',
    () async {
      final VideoSessionAuthorization grant =
          await VideoDownloads.authorizeSession('douyin');
      expect(grant.platform, 'douyin');
      expect(grant.host, 'www.douyin.com');
      expect(grant.scope, 'in_memory_official_host');
      expect(calls.single.arguments, <String, dynamic>{'platform': 'douyin'});
      await VideoDownloads.clearSessionAuthorization();
      expect(calls.last.method, 'clearSessionAuthorization');
      expect(calls.last.arguments, isEmpty);
    },
  );

  test(
    'choice intent resets on cancellation, new URL, platform or evil host',
    () {
      final VideoLink original = VideoLink(
        uri: Uri.parse('https://www.douyin.com/video/synthetic'),
        kind: VideoInputKind.sharePage,
        platform: 'douyin',
      );
      final VideoLink candidate = VideoLink(
        uri: Uri.parse('https://www.douyin.com/video/synthetic.mp4'),
        kind: VideoInputKind.directVideo,
        platform: 'douyin',
      );
      bool allowed({VideoLink? selected, String? platform}) {
        final VideoLink actual = selected ?? candidate;
        return videoSessionChoiceAllowed(
          original: original,
          candidate: actual,
          grantPlatform: platform,
          grantHost: 'www.douyin.com',
          grantCandidate: actual.uri.toString(),
        );
      }

      expect(allowed(platform: 'douyin'), isTrue);
      expect(allowed(platform: 'shipinhao'), isFalse);
      expect(
        videoSessionChoiceAllowed(
          original: original,
          candidate: candidate,
          grantPlatform: null,
          grantHost: null,
          grantCandidate: null,
        ),
        isFalse,
      );
      final VideoLink changed = VideoLink(
        uri: Uri.parse('https://www.douyin.com/other.mp4'),
        kind: VideoInputKind.directVideo,
        platform: 'douyin',
      );
      expect(
        videoSessionChoiceAllowed(
          original: original,
          candidate: changed,
          grantPlatform: 'douyin',
          grantHost: 'www.douyin.com',
          grantCandidate: candidate.uri.toString(),
        ),
        isFalse,
      );
      expect(
        allowed(
          selected: VideoLink(
            uri: Uri.parse('https://www.douyin.com.evil.invalid/a.mp4'),
            kind: VideoInputKind.directVideo,
            platform: 'douyin',
          ),
          platform: 'douyin',
        ),
        isFalse,
      );
      expect(VideoSourceChoice(link: candidate).useSession, isFalse);
      final VideoLink changedPlatform = VideoLink(
        uri: candidate.uri,
        kind: candidate.kind,
        platform: 'shipinhao',
      );
      expect(
        videoSessionChoiceAllowed(
          original: original,
          candidate: changedPlatform,
          grantPlatform: 'douyin',
          grantHost: 'www.douyin.com',
          grantCandidate: candidate.uri.toString(),
        ),
        isFalse,
      );
      expect(
        VideoSourceChoice(link: candidate, useSession: true).useSession,
        isTrue,
      );
    },
  );

  test(
    'public and explicit downloads carry only the boolean session intent',
    () async {
      await VideoDownloads.download(
        url: 'https://www.douyin.com/synthetic.mp4',
        ticket: 'public-synthetic',
        saveGallery: false,
      );
      expect(calls.single.arguments, <String, dynamic>{
        'url': 'https://www.douyin.com/synthetic.mp4',
        'ticket': 'public-synthetic',
        'saveGallery': false,
      });
      expect(calls.single.arguments['useSession'] ?? false, isFalse);
      calls.clear();
      await VideoDownloads.download(
        url: 'https://www.douyin.com/synthetic.mp4',
        ticket: 'authorized-synthetic',
        useSession: true,
      );
      expect(calls.single.arguments, <String, dynamic>{
        'url': 'https://www.douyin.com/synthetic.mp4',
        'ticket': 'authorized-synthetic',
        'saveGallery': true,
        'useSession': true,
      });
      expect(calls.single.method, 'download');
      for (final String forbidden in <String>[
        'cookie',
        'Cookie',
        'accessToken',
        'Authorization',
        'apiKey',
        'headers',
      ]) {
        expect(calls.single.arguments.containsKey(forbidden), isFalse);
      }
    },
  );

  test('native source retains exact-host, in-memory, one-shot boundaries', () {
    final String source = File(
      'android/app/src/main/kotlin/app/moss/moss/VideoDownloadBridge.kt',
    ).readAsStringSync();
    final int sessionStart = source.indexOf('private fun sessionCookie(');
    final int sessionEnd = source.indexOf(
      '/** Returns whether cancellation',
      sessionStart,
    );
    final String session = source.substring(sessionStart, sessionEnd);
    expect(session, contains('if (!useSession) return null'));
    expect(session, contains('val grant = sessionGrant'));
    expect(session, contains('uri.userInfo != null'));
    expect(session, contains('uri.port !in setOf(-1, 443)'));
    expect(
      session,
      contains('grant.host !in COOKIE_HOSTS || host != grant.host'),
    );
    expect(session, isNot(contains('endsWith')));

    expect(
      RegExp(r'CookieManager\.getInstance\(\)\.getCookie').allMatches(source),
      hasLength(1),
    );
    expect(
      source,
      contains('if (cookie != null) setRequestProperty("Cookie", cookie)'),
    );
    expect(
      source,
      contains('return openPublic(next, redirects + 1, useSession)'),
    );
    expect(source, contains('openPublic(address, useSession = useSession)'));
    expect(source, contains('if (useSession) sessionGrant = null'));
    expect(source, contains('"scope" to "in_memory_official_host"'));
    expect(source, contains('throw DownloadError("SESSION_REQUIRED"'));
    expect(source, contains('if (cookie.isNullOrBlank())'));
    expect(source, contains('cookie.length > MAX_COOKIE'));
    expect(source, contains('throw DownloadError("SESSION_NOT_AVAILABLE"'));
    expect(source, contains('throw DownloadError("UNSUPPORTED_PLATFORM"'));
    expect(source, isNot(contains('Log.')));
    expect(source, isNot(contains('SharedPreferences')));
    expect(source, contains('status in setOf(401, 403)'));
    expect(source, isNot(contains('removeAllCookies')));
    expect(source, isNot(contains('removeSessionCookies')));
    expect(source, isNot(contains('setRequestProperty("Authorization"')));
    expect(source, isNot(contains('KvStore')));
  });
}

class _Call {
  const _Call(this.method, this.arguments);
  final String method;
  final Map<String, dynamic> arguments;
}
