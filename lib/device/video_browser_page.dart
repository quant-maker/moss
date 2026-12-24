import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../ui/tokens.dart';
import 'video_link.dart';
import 'video_lookup.dart';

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
  List<VideoLink> _links = const <VideoLink>[];
  VideoLink? _selected;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController();
    _prepare();
  }

  bool _mayBrowse(String raw) {
    final Uri? uri = Uri.tryParse(raw);
    if (uri == null || uri.scheme != 'https') return false;
    final String host = uri.host.toLowerCase();
    if (widget.link.platform == 'shipinhao') {
      return host == 'qq.com' ||
          host.endsWith('.qq.com') ||
          host == 'weixin.qq.com' ||
          host.endsWith('.weixin.qq.com');
    }
    if (widget.link.platform == 'douyin') {
      return host == 'douyin.com' ||
          host.endsWith('.douyin.com') ||
          host == 'iesdouyin.com' ||
          host.endsWith('.iesdouyin.com');
    }
    return host == widget.link.uri.host ||
        host == 'www.${widget.link.uri.host}';
  }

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

  Future<void> _lookup() async {
    if (_reading) return;
    setState(() {
      _reading = true;
      _error = '';
      _links = const <VideoLink>[];
      _selected = null;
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
                    onChanged: (VideoLink? value) =>
                        setState(() => _selected = value),
                  ),
                const SizedBox(height: 10),
                FilledButton.icon(
                  key: const ValueKey('video-find-public-source'),
                  onPressed: _reading ? null : _lookup,
                  icon: const Icon(Icons.search),
                  label: Text(_reading ? '正在查找公开地址…' : '查找这个页面里的公开播放地址'),
                ),
                if (_selected != null)
                  OutlinedButton.icon(
                    key: const ValueKey('video-use-public-source'),
                    onPressed: () =>
                        Navigator.of(context).pop<VideoLink>(_selected),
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
