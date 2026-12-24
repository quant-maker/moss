import 'package:flutter_test/flutter_test.dart';
import 'package:moss/device/video_link.dart';

void main() {
  group('inspectVideoLink 基础规范', () {
    test('只把明确的 HTTP/HTTPS 升级为 HTTPS，并去掉默认端口', () {
      final VideoLink httpLink = _requiredLink(
        'http://media.synthetic.invalid/path/clip.mp4',
      );
      expect(
        httpLink.uri.toString(),
        'https://media.synthetic.invalid/path/clip.mp4',
      );
      expect(httpLink.kind, VideoInputKind.directVideo);
      expect(httpLink.platform, 'generic');

      final VideoLink upper = _requiredLink(
        'HTTP://MEDIA.TEST.INVALID:80/CLIP.MP4?download=.mov',
      );
      expect(
        upper.uri.toString(),
        'https://media.test.invalid/CLIP.MP4?download=.mov',
      );
      expect(upper.kind, VideoInputKind.directVideo);

      final VideoLink tls = _requiredLink(
        'https://media.test.invalid:443/movie.webm',
      );
      expect(tls.uri.toString(), 'https://media.test.invalid/movie.webm');
      expect(tls.uri.hasPort, isFalse);
    });

    test('path 的四种视频扩展名不区分大小写，query 不参与扩展名判断', () {
      for (final String extension in <String>[
        'mp4',
        'MP4',
        'm4v',
        'M4V',
        'mov',
        'MOV',
        'webm',
        'WEBM',
      ]) {
        final VideoLink link = _requiredLink(
          'https://media.synthetic.invalid/file.$extension?next=watch.html',
        );
        expect(link.kind, VideoInputKind.directVideo, reason: extension);
        expect(link.platform, 'generic');
      }

      expect(
        inspectVideoLink('https://media.synthetic.invalid/watch?file=clip.mp4'),
        isNull,
      );
      expect(
        inspectVideoLink('https://media.synthetic.invalid/clip.mp4/'),
        isNull,
      );
      expect(
        inspectVideoLink('https://media.synthetic.invalid/clip.mp4.html'),
        isNull,
      );
      expect(inspectVideoLink('https://synthetic.invalid/watch'), isNull);
    });

    test('原始输入最多 4096 字符，长度在清理之前检查', () {
      const String prefix = 'https://www.douyin.com/';
      final String accepted =
          '$prefix${List.filled(4096 - prefix.length, 'a').join()}';
      expect(accepted.length, 4096);
      expect(inspectVideoLink(accepted), isNotNull);

      final String tooLong = '${accepted}a';
      expect(tooLong.length, 4097);
      expect(inspectVideoLink(tooLong), isNull);
      expect(inspectVideoLink('$tooLong。'), isNull);
    });

    test('只清理首尾空白和句末标点，不接受链接之外的文案或内部空白', () {
      final VideoLink link = _requiredLink(
        ' \thttps://www.douyin.com/video/123。\uFF01 ',
      );
      expect(link.uri.toString(), 'https://www.douyin.com/video/123');
      expect(
        inspectVideoLink('https://media.synthetic.invalid/a.mp4!!!'),
        isNotNull,
      );

      _expectRejected(<String>[
        'https://www.douyin.com/video/123 复制打开',
        '请看 https://www.douyin.com/video/123',
        'https://media.synthetic.invalid/a b.mp4',
        'https://media.synthetic.invalid/\na.mp4',
        ' \n\t ',
      ]);
    });
  });

  group('inspectVideoLink 协议、凭据和端口', () {
    test('拒绝非 HTTP 协议、缺少 authority、用户信息与非标端口', () {
      _expectRejected(<String>[
        '',
        'www.douyin.com/video/123',
        '//www.douyin.com/video/123',
        'file:///sdcard/a.mp4',
        'blob:https://synthetic.invalid/a.mp4',
        'javascript://synthetic.invalid/a.mp4',
        'javascript:https://synthetic.invalid/a.mp4',
        'ftp://media.synthetic.invalid/a.mp4',
        'https:///a.mp4',
        'https://',
        'https://user@media.synthetic.invalid/a.mp4',
        'https://user:pass@media.synthetic.invalid/a.mp4',
        'https://@media.synthetic.invalid/a.mp4',
        'https://media.synthetic.invalid:8080/a.mp4',
        'https://media.synthetic.invalid:80/a.mp4',
        'http://media.synthetic.invalid:443/a.mp4',
        'https://media.synthetic.invalid:0/a.mp4',
        'https://media.synthetic.invalid:abc/a.mp4',
        'https://media.synthetic.invalid/%',
        'https://[::1/a.mp4',
      ]);
    });
  });

  group('inspectVideoLink 本机域名与 IPv4 特殊地址', () {
    test('拒绝 localhost 及 local、lan、internal 本机域名后缀', () {
      _expectRejected(<String>[
        'https://localhost/a.mp4',
        'https://LOCALHOST/a.mp4',
        'https://localhost./a.mp4',
        'https:// foo.localhost/a.mp4',
        'https://foo.localhost/a.mp4',
        'https://printer.local/a.mp4',
        'https://router.lan/a.mp4',
        'https://service.internal/a.mp4',
        'https://local/a.mp4',
        'https://lan/a.mp4',
        'https://internal/a.mp4',
      ]);
    });

    test('拒绝私网、回环、链路本地、NAT、广播、保留及测试 IPv4', () {
      const List<String> addresses = <String>[
        '0.0.0.0',
        '0.1.2.3',
        '10.0.0.1',
        '10.255.255.255',
        '100.64.0.1',
        '100.127.255.254',
        '127.0.0.1',
        '127.255.255.255',
        '169.254.1.1',
        '169.254.254.254',
        '172.16.0.1',
        '172.31.255.255',
        '192.0.0.1',
        '192.0.2.10',
        '192.88.99.1',
        '192.168.1.1',
        '198.18.0.1',
        '198.19.255.255',
        '198.51.100.1',
        '203.0.113.8',
        '224.0.0.1',
        '239.1.2.3',
        '240.0.0.1',
        '255.255.255.255',
      ];
      _expectRejected(<String>[
        for (final String address in addresses) 'https://$address/a.mp4',
      ]);
    });

    test('拒绝非法或有歧义的数字地址，但允许普通公网十进制 IPv4', () {
      _expectRejected(<String>[
        'https://127.1/a.mp4',
        'https://2130706433/a.mp4',
        'https://0177.0.0.1/a.mp4',
        'https://0x7f.0.0.1/a.mp4',
        'https://0x7f000001/a.mp4',
        'https://1.2.3.999/a.mp4',
        'https://1.2.3.4.5/a.mp4',
      ]);

      for (final String address in <String>[
        '1.1.1.1',
        '8.8.8.8',
        '100.128.0.1',
        '172.32.0.1',
        '192.0.3.1',
      ]) {
        expect(
          inspectVideoLink('https://$address/a.mp4')?.kind,
          VideoInputKind.directVideo,
          reason: address,
        );
      }
    });
  });

  group('inspectVideoLink IPv6 特殊地址', () {
    test('直接拒绝 loopback、unspecified、link-local、ULA、组播和文档段', () {
      _expectRejected(<String>[
        'https://[::]/a.mp4',
        'https://[::1]/a.mp4',
        'https://[0:0:0:0:0:0:0:0]/a.mp4',
        'https://[0:0:0:0:0:0:0:1]/a.mp4',
        'https://[fe80::1]/a.mp4',
        'https://[febf::1]/a.mp4',
        'https://[fc00::1]/a.mp4',
        'https://[fd12:3456::1]/a.mp4',
        'https://[ff02::1]/a.mp4',
        'https://[2001:db8::1]/a.mp4',
        'https://[fe80::1%25eth0]/a.mp4',
      ]);
    });

    test('IPv4 映射不能绕过 IPv4 拦截，其它地址留给原生连接前复核', () {
      _expectRejected(<String>[
        'https://[::ffff:127.0.0.1]/a.mp4',
        'https://[0:0:0:0:0:ffff:7f00:1]/a.mp4',
        'https://[::ffff:10.0.0.1]/a.mp4',
        'https://[::127.0.0.1]/a.mp4',
      ]);

      final VideoLink global = _requiredLink(
        'https://[2606:4700:4700::1111]/a.mp4',
      );
      expect(global.uri.toString(), 'https://[2606:4700:4700::1111]/a.mp4');
      expect(global.kind, VideoInputKind.directVideo);
      expect(global.platform, 'generic');
    });
  });

  group('抖音及 CDN 域名分类', () {
    test('自身与任意真子域的公开页都交给原生 sharePage 流程', () {
      for (final String raw in <String>[
        'https://douyin.com',
        'https://www.douyin.com/video/123',
        'http://v.douyin.com/AbC/?from=share',
        'https://www.iesdouyin.com/share/video/123/',
        'https://iesdouyin.com/share/video/123/',
        'https://deep.true.sub.douyin.com/public/share',
      ]) {
        final VideoLink link = _requiredLink(raw);
        expect(link.kind, VideoInputKind.sharePage, reason: raw);
        expect(link.platform, 'douyin', reason: raw);
        expect(link.uri.scheme, 'https', reason: raw);
      }
    });

    test('已知 CDN 没有视频扩展名时也允许进入正文纠偏与 MIME/sniff 流程', () {
      for (final String raw in <String>[
        'https://cdn.douyincdn.com/tokenized-media-key',
        'https://v26.douyinvod.com/tokenized-media-key',
        'https://cdn.douyinstatic.com/asset',
        'https://cdn.bytecdn.cn/asset',
        'https://cdn.bytecdntp.com/asset',
        'https://cdn.byteimg.com/asset',
        'https://cdn.ibyteimg.com/asset',
        'https://cdn.zjcdn.com/asset',
        'https://media.bytedance.com/even-an-mp4-name.mp4',
      ]) {
        final VideoLink link = _requiredLink(raw);
        expect(link.kind, VideoInputKind.sharePage, reason: raw);
        expect(link.platform, 'douyin', reason: raw);
      }
    });

    test('后缀拼接和相似拼写不能冒充抖音', () {
      _expectRejected(<String>[
        'https://douyin.com.evil.example/video/123',
        'https://evil-douyin.com/video/123',
        'https://notiesdouyin.com/video/123',
        'https://douyincdn.com.evil.example/media-key',
      ]);

      final VideoLink lookalike = _requiredLink(
        'https://douyin.com.evil.example/a.mp4',
      );
      expect(lookalike.kind, VideoInputKind.directVideo);
      expect(lookalike.platform, 'generic');
    });
  });

  group('视频号域名分类', () {
    test('只把指定微信视频号域名及真子域标成 sharePage', () {
      for (final String raw in <String>[
        'https://channels.weixin.qq.com',
        'https://sub.channels.weixin.qq.com/feed/123',
        'https://weixin.qq.com/share/123',
        'https://finder.video.qq.com/feed/123',
        'https://sub.finder.video.qq.com/feed/123',
      ]) {
        final VideoLink link = _requiredLink(raw);
        expect(link.kind, VideoInputKind.sharePage, reason: raw);
        expect(link.platform, 'shipinhao', reason: raw);
      }
      // 以上只是静态允许尝试，不断言真实页面必有免鉴权可播放地址。
    });

    test('不把其它 QQ 域名或后缀拼接当作视频号', () {
      _expectRejected(<String>[
        'https://qq.com/feed/123',
        'https://video.qq.com/feed/123',
        'https://evilchannels.weixin.qq.com/feed/123',
        'https://channels.weixin.qq.com.evil.example/feed/123',
        'https://finder.video.qq.com.evil.example/feed/123',
      ]);
    });
  });

  group('videoLinkFromShareText', () {
    test('从有文案的分享串取第一个候选，仍返回清洗并升级后的地址', () {
      const Map<String, String> samples = <String, String>{
        '复制这段 https://v.douyin.com/AbC/ 再打开': 'https://v.douyin.com/AbC/',
        '复制https://v.douyin.com/Next/，打开看看': 'https://v.douyin.com/Next/',
        '点击：http://media.synthetic.invalid/a.MP4?from=share。':
            'https://media.synthetic.invalid/a.MP4?from=share',
        '链接<http://media.test.invalid/movie.webm>，备用文案':
            'https://media.test.invalid/movie.webm',
        '“https://channels.weixin.qq.com/feed/abc” 谢谢':
            'https://channels.weixin.qq.com/feed/abc',
        'HTTP://MEDIA.TEST.INVALID/a.m4v!!!':
            'https://media.test.invalid/a.m4v',
      };
      samples.forEach((String raw, String expected) {
        expect(videoLinkFromShareText(raw), expected, reason: raw);
      });
    });

    test('首个候选不合格就返回 null，不跳过后面的地址或接受本地地址', () {
      _expectShareTextRejected(<String>[
        '没有链接 file:///sdcard/a.mp4',
        '先看 https://127.0.0.1/a.mp4，再看 https://media.synthetic.invalid/b.mp4',
        '先看 https://localhost/a.mp4',
        '先看 https://media.synthetic.invalid/watch，再看 https://media.test.invalid/b.mp4',
        '文案 https://user@media.synthetic.invalid/a.mp4',
      ]);
    });

    test('分享串整体也受 4096 字符限制', () {
      final String raw =
          '${List.filled(4096, '文').join()}https://v.douyin.com/a/';
      expect(raw.length, greaterThan(4096));
      expect(videoLinkFromShareText(raw), isNull);
    });
  });
}

VideoLink _requiredLink(String raw) {
  final VideoLink? link = inspectVideoLink(raw);
  expect(link, isNotNull, reason: raw);
  return link!;
}

void _expectRejected(Iterable<String> inputs) {
  for (final String raw in inputs) {
    expect(inspectVideoLink(raw), isNull, reason: raw);
  }
}

void _expectShareTextRejected(Iterable<String> inputs) {
  for (final String raw in inputs) {
    expect(videoLinkFromShareText(raw), isNull, reason: raw);
  }
}
