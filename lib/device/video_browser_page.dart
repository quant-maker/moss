import 'dart:async';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../ui/tokens.dart';
import 'video_downloads.dart';
import 'video_link.dart';
import 'video_lookup.dart';

/// The only value returned to the caller; it contains no header or credential.
class VideoSourceChoice {
  const VideoSourceChoice({required this.link, this.useSession = false});
  final VideoLink link;
  final bool useSession;
}

bool videoPlatformMayBrowse(VideoLink link, String raw) {
  final Uri? uri = Uri.tryParse(raw);
  if (uri == null || uri.scheme != 'https') return false;
  final String host = uri.host.toLowerCase();
  if (link.platform == 'shipinhao') {
    return host == 'qq.com' ||
        host.endsWith('.qq.com') ||
        host == 'weixin.qq.com' ||
        host.endsWith('.weixin.qq.com');
  }
  if (link.platform == 'douyin') {
    return host == 'douyin.com' ||
        host.endsWith('.douyin.com') ||
        host == 'iesdouyin.com' ||
        host.endsWith('.iesdouyin.com');
  }
  return host == link.uri.host || host == 'www.${link.uri.host}';
}

/// Pure UI intent check, not a claim that native has a working account session.
bool videoSessionChoiceAllowed({
  required VideoLink original,
  required VideoLink candidate,
  required String? grantPlatform,
  required String? grantHost,
  required String? grantCandidate,
}) {
  final String? loginUrl = officialVideoLoginUrl(original.platform);
  return loginUrl != null &&
      candidate.platform == original.platform &&
      grantPlatform == original.platform &&
      grantHost == Uri.parse(loginUrl).host &&
      grantCandidate == candidate.uri.toString() &&
      candidate.uri.userInfo.isEmpty &&
      (!candidate.uri.hasPort || candidate.uri.port == 443) &&
      videoPlatformMayBrowse(original, candidate.uri.toString());
}

/// A visible, user-driven player. It does not automate login or CAPTCHA.
class PublicVideoPage extends StatefulWidget {
  const PublicVideoPage({super.key, required this.link});
  final VideoLink link;

  @override
  State<PublicVideoPage> createState() => _PublicVideoPageState();
}

class _PublicVideoPageState extends State<PublicVideoPage> {
  late final WebViewController _controller;
  String _error = '';
  String _host = '';
  bool _loading = true;
  bool _reading = false;
  bool _inLoginFlow = false;
  bool _openingLogin = false;
  bool _authorizingSession = false;
  bool _sessionAuthorized = false;
  bool _keptGrantForChoice = false;
  String? _grantPlatform;
  String? _grantHost;
  String? _grantCandidate;
  List<VideoLink> _links = const <VideoLink>[];
  VideoLink? _selected;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController();
    _prepare();
  }

  bool _mayBrowse(String raw) => videoPlatformMayBrowse(widget.link, raw);

  Future<void> _prepare() async {
    try {
      await _controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      await _controller.setBackgroundColor(AppPalette.ink);
      await _controller.setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (NavigationRequest request) {
            if (_mayBrowse(request.url)) return NavigationDecision.navigate;
            if (mounted) {
              setState(() => _error = '已阻止离开这个公开平台或打开不支持的协议。没有出现新的下载动作。');
            }
            return NavigationDecision.prevent;
          },
          onPageStarted: (String url) {
            if (mounted) {
              setState(() {
                _loading = true;
                _host = Uri.tryParse(url)?.host ?? '';
              });
            }
          },
          onPageFinished: (_) {
            if (mounted) setState(() => _loading = false);
          },
          onWebResourceError: (WebResourceError error) {
            if (mounted && error.isForMainFrame == true) {
              setState(() {
                _loading = false;
                _error = '页面无法打开：${error.description}';
              });
            }
          },
        ),
      );
      await _controller.loadRequest(widget.link.uri);
    } catch (error) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = '无法建立公开页面：$error';
        });
      }
    }
  }

  void _resetGrant() {
    _sessionAuthorized = false;
    _grantPlatform = null;
    _grantHost = null;
    _grantCandidate = null;
  }

  Future<void> _startLogin() async {
    if (_openingLogin || officialVideoLoginUrl(widget.link.platform) == null) {
      return;
    }
    setState(() {
      _openingLogin = true;
      _error = '';
    });
    try {
      await VideoDownloads.clearSessionAuthorization();
      final VideoLoginPage page = await VideoDownloads.loginPage(
        widget.link.platform,
      );
      if (!_mayBrowse(page.uri.toString())) {
        throw StateError('官方登录页不在本平台白名单内，已阻止打开。');
      }
      if (!mounted) return;
      setState(() {
        _inLoginFlow = true;
        _links = const <VideoLink>[];
        _selected = null;
        _resetGrant();
      });
      await _controller.loadRequest(page.uri);
    } catch (error) {
      if (mounted) setState(() => _error = '无法打开官方登录流程：$error');
    } finally {
      if (mounted) setState(() => _openingLogin = false);
    }
  }

  Future<void> _returnToOriginal() async {
    try {
      await VideoDownloads.clearSessionAuthorization();
      if (!mounted) return;
      setState(() {
        _links = const <VideoLink>[];
        _selected = null;
        _resetGrant();
        _error = '';
      });
      await _controller.loadRequest(widget.link.uri);
    } catch (error) {
      if (mounted) setState(() => _error = '回到原视频页失败：$error');
    }
  }

  Future<void> _authorizeSelectedSession() async {
    final VideoLink? candidate = _selected;
    if (!_inLoginFlow ||
        _sessionAuthorized ||
        _authorizingSession ||
        candidate == null) {
      return;
    }
    setState(() {
      _authorizingSession = true;
      _error = '';
    });
    try {
      final VideoSessionAuthorization grant =
          await VideoDownloads.authorizeSession(widget.link.platform);
      if (!mounted) return;
      if (_selected?.uri.toString() != candidate.uri.toString() ||
          _selected?.platform != candidate.platform) {
        await VideoDownloads.clearSessionAuthorization();
        if (!mounted) return;
        setState(() {
          _resetGrant();
          _error = '候选地址已改变，请对当前选中的地址重新明确授权。';
        });
        return;
      }
      setState(() {
        _sessionAuthorized = true;
        _grantPlatform = grant.platform;
        _grantHost = grant.host;
        _grantCandidate = candidate.uri.toString();
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _resetGrant();
          _error = '本次会话授权失败：$error';
        });
      }
    } finally {
      if (mounted) setState(() => _authorizingSession = false);
    }
  }

  Future<void> _cancelAuthorization() async {
    try {
      await VideoDownloads.clearSessionAuthorization();
    } catch (error) {
      if (mounted) setState(() => _error = '未能通知原生层清除内存授权：$error');
    }
    if (!mounted) return;
    setState(() {
      _inLoginFlow = false;
      _resetGrant();
    });
  }

  void _forgetGrantQuietly() {
    unawaited(
      VideoDownloads.clearSessionAuthorization().catchError((Object _) {}),
    );
  }

  void _changeSource(VideoLink? value) {
    if (value?.uri.toString() != _grantCandidate ||
        (_sessionAuthorized && value?.platform != _selected?.platform)) {
      _resetGrant();
      _forgetGrantQuietly();
    }
    setState(() => _selected = value);
  }

  void _useSelected() {
    final VideoLink? candidate = _selected;
    if (candidate == null) return;
    final bool authorized = videoSessionChoiceAllowed(
      original: widget.link,
      candidate: candidate,
      grantPlatform: _grantPlatform,
      grantHost: _grantHost,
      grantCandidate: _grantCandidate,
    );
    _keptGrantForChoice = authorized;
    Navigator.of(context).pop<VideoSourceChoice>(
      VideoSourceChoice(link: candidate, useSession: authorized),
    );
  }

  Future<void> _lookup() async {
    if (_reading) return;
    if (_sessionAuthorized) {
      _forgetGrantQuietly();
    }
    setState(() {
      _reading = true;
      _error = '';
      _links = const <VideoLink>[];
      _selected = null;
      _resetGrant();
    });
    try {
      final result = await _controller.runJavaScriptReturningResult(
        publicVideoLookupScript,
      );
      final VideoLookupResult lookup = decodeVideoLookup(result);
      if (!mounted) return;
      setState(() {
        _links = lookup.links;
        _selected = lookup.links.isEmpty ? null : lookup.links.first;
        if (lookup.links.isEmpty) {
          _error = lookup.onlyBlockedStreams
              ? '页面只泄露了 blob:、分段地址或本页不能公开读取的资源。这版没有把它伪装成 MP4。可以改用官方保存后导入。'
              : '还没有读到公开视频地址。可先在页面正常播放，再点一次查找；不会自动登录、代替你完成验证码或破解权限。';
        }
      });
    } catch (error) {
      if (mounted) setState(() => _error = '没有读到公开视频地址：$error');
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  @override
  void dispose() {
    if (!_keptGrantForChoice) {
      _forgetGrantQuietly();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('公开视频${_host.isEmpty ? '' : ' · $_host'}')),
      body: Column(
        children: [
          if (_loading) const LinearProgressIndicator(),
          Expanded(child: WebViewWidget(controller: _controller)),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '只读取这个页面的公开播放地址；不交给第三方解析站，不替你发送或转发。',
                  style: AppType.caption,
                ),
                if (_error.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(
                      _error,
                      style: AppType.caption.copyWith(color: AppPalette.danger),
                    ),
                  ),
                if (_selected != null)
                  DropdownButton<VideoLink>(
                    key: const ValueKey('video-public-source-select'),
                    isExpanded: true,
                    value: _selected,
                    items: [
                      for (int index = 0; index < _links.length; index++)
                        DropdownMenuItem<VideoLink>(
                          value: _links[index],
                          child: Text(
                            '视频地址 ${index + 1} · ${_links[index].uri.host}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppType.body,
                          ),
                        ),
                    ],
                    onChanged: _changeSource,
                  ),
                const SizedBox(height: 10),
                FilledButton.icon(
                  key: const ValueKey('video-find-public-source'),
                  onPressed: _reading ? null : _lookup,
                  icon: const Icon(Icons.search),
                  label: Text(_reading ? '正在查找公开地址…' : '查找这个页面里的公开播放地址'),
                ),
                if (officialVideoLoginUrl(widget.link.platform) != null &&
                    !_inLoginFlow)
                  OutlinedButton.icon(
                    key: const ValueKey('video-start-official-login'),
                    onPressed: _openingLogin ? null : _startLogin,
                    icon: const Icon(Icons.login),
                    label: const Text('去平台官方页面登录'),
                  ),
                if (_inLoginFlow) ...[
                  Text(
                    '官方页面只由你亲自登录，不会因打开页面而自动授权。请回原视频页选中地址，再明确授权本次下载；这不保证账号或视频可访问。',
                    style: AppType.caption,
                  ),
                  if (!_sessionAuthorized) ...[
                    OutlinedButton(
                      key: const ValueKey('video-return-original'),
                      onPressed: _returnToOriginal,
                      child: const Text('登录后回到原视频页'),
                    ),
                    FilledButton.tonalIcon(
                      key: const ValueKey('video-authorize-session'),
                      onPressed: _selected == null || _authorizingSession
                          ? null
                          : _authorizeSelectedSession,
                      icon: const Icon(Icons.verified_user_outlined),
                      label: Text(
                        _authorizingSession ? '正在授权本次会话…' : '我已完成登录，授权本次会话用于下载',
                      ),
                    ),
                  ] else
                    Text(
                      '已把官方主机 $_grantHost 的内存授权绑定到当前地址，仅本次下载尝试使用。',
                      style: AppType.caption,
                    ),
                  TextButton(
                    key: const ValueKey('video-cancel-session-authorization'),
                    onPressed: _cancelAuthorization,
                    child: const Text('取消本次会话授权（不退出网站账号）'),
                  ),
                ],
                if (_selected != null)
                  OutlinedButton.icon(
                    key: const ValueKey('video-use-public-source'),
                    onPressed: _useSelected,
                    icon: const Icon(Icons.download_for_offline_outlined),
                    label: const Text('把选中的地址带回下载中心'),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
