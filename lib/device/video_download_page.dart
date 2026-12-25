import 'dart:async';

import 'package:flutter/material.dart';

import '../ui/tokens.dart';
import 'video_browser_page.dart';
import 'video_downloads.dart';
import 'video_link.dart';
import 'video_viewer.dart';

class VideoDownloadPage extends StatefulWidget {
  const VideoDownloadPage({super.key, this.initialInput = ''});
  final String initialInput;

  @override
  State<VideoDownloadPage> createState() => _VideoDownloadPageState();
}

class _VideoDownloadPageState extends State<VideoDownloadPage> {
  late final TextEditingController _input = TextEditingController(
    text: widget.initialInput,
  );
  List<VideoDownloadRecord> _records = const [];
  String _message = '';
  String? _receivedUri;
  bool _loading = false;
  bool _busy = false;
  bool _saveGallery = true;
  bool _cancelRequested = false;
  String _ticket = '';
  String? _authorizedInput;
  VideoDownloadProgress? _progress;

  @override
  void initState() {
    super.initState();
    _input.addListener(_resetAuthorizationOnInput);
    VideoDownloads.onProgress = _onProgress;
    unawaited(_load());
  }

  void _forgetSessionGrant() {
    unawaited(
      VideoDownloads.clearSessionAuthorization().catchError((Object _) {}),
    );
  }

  void _resetAuthorizationOnInput() {
    if (_authorizedInput != null && _input.text != _authorizedInput) {
      _authorizedInput = null;
      _forgetSessionGrant();
    }
  }

  @override
  void dispose() {
    if (_authorizedInput != null) _forgetSessionGrant();
    if (VideoDownloads.onProgress == _onProgress) {
      VideoDownloads.onProgress = null;
    }
    _input.dispose();
    super.dispose();
  }

  void _onProgress(VideoDownloadProgress progress) {
    if (mounted && _busy && _ticket == progress.ticket) {
      setState(() => _progress = progress);
    }
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final VideoPendingInput? incoming = await VideoDownloads.takePending();
      if (!mounted) return;
      if (incoming?.kind == 'file') {
        _receivedUri = incoming!.value;
        _message = '收到你分享的视频。只有你点「导入这个视频」才会读取并保存，还没有自动导入。';
      } else if (incoming?.kind == 'text') {
        final String? url = videoLinkFromShareText(incoming!.value);
        if (url != null) {
          _input.text = url;
          _message = '已取出分享文案中的公开链接，是否下载由你确认。';
        } else {
          _message = '分享文案里没有合格的公开链接，尚未开始任何网络请求。';
        }
      }
      _records = await VideoDownloadLibrary.list();
    } catch (error) {
      _message = '没有读到下载历史或分享内容：$error';
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  VideoLink? _parsedLink([String? value]) {
    final String? raw = videoLinkFromShareText(value ?? _input.text.trim());
    return raw == null ? null : inspectVideoLink(raw);
  }

  Future<void> _findPublicSource() async {
    final VideoLink? link = _parsedLink();
    if (link == null) {
      setState(() => _message = '请先粘贴有效的公开视频分享链接，不接受本地、blob 或不支持的地址。');
      return;
    }
    final VideoSourceChoice? result = await Navigator.of(context)
        .push<VideoSourceChoice>(
          MaterialPageRoute<VideoSourceChoice>(
            builder: (_) => PublicVideoPage(link: link),
          ),
        );
    if (result != null && mounted) {
      setState(() {
        _input.text = result.link.uri.toString();
        _authorizedInput = result.useSession
            ? result.link.uri.toString()
            : null;
        _message = result.useSession
            ? '带回了当前地址和一次性会话授权意图。它仍需你点击下载，不保证登录有效或视频可访问。\n来源页面：${link.uri}'
            : '带回了页面显示的实际播放地址。它仍需下载和校验，还没有保存到手机。\n来源页面：${link.uri}';
      });
    }
  }

  Future<void> _download() async {
    if (_busy) return;
    final VideoLink? link = _parsedLink();
    if (link == null) {
      setState(() => _message = '无法识别这个链接。请粘贴你有权保存的公开分享网址，不能拿本地文件地址或伪造域名代替。');
      return;
    }
    final bool useSession = _authorizedInput == link.uri.toString();
    setState(() {
      _busy = true;
      _message = useSession
          ? '正在尝试使用你本次明确授权的会话，不保证账号或视频可访问…'
          : '正在访问你点名的公开链接，并核对它是不是可保存的视频…';
      _ticket = '${DateTime.now().microsecondsSinceEpoch}';
      _cancelRequested = false;
      _progress = null;
    });
    try {
      final VideoDownloadRecord row = await VideoDownloads.download(
        url: link.uri.toString(),
        ticket: _ticket,
        saveGallery: _saveGallery,
        useSession: useSession,
      );
      await _accept(row);
    } catch (error) {
      if (mounted) setState(() => _message = '没有成功下载：$error');
    } finally {
      _authorizedInput =
          null; // Never reuse one explicit grant for another tap.
      if (mounted) {
        setState(() {
          _busy = false;
          _progress = null;
        });
      }
    }
  }

  Future<void> _cancel() async {
    if (!_busy || _cancelRequested || _ticket.isEmpty) return;
    final String ticket = _ticket;
    setState(() => _cancelRequested = true);
    try {
      await VideoDownloads.cancel(ticket);
      // A successful cancel call only means that the request reached native.
      // Do not replace a later real success/failure with a completion claim.
      if (mounted && _busy && _ticket == ticket) {
        setState(() => _message = '已请求停止，正在等当前读取结束；尚未收到取消完成回执。');
      }
    } catch (error) {
      if (mounted && _busy && _ticket == ticket) {
        setState(() {
          _cancelRequested = false;
          _message = '取消请求没有送达：$error';
        });
      }
    }
  }

  Future<void> _chooseFile() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final VideoDownloadRecord? row = await VideoDownloads.pick(
        saveGallery: _saveGallery,
      );
      if (row != null) {
        await _accept(row);
      } else if (mounted) {
        setState(() => _message = '没有选择视频，原来下载的视频和本地文件都还在。');
      }
    } catch (error) {
      if (mounted) setState(() => _message = '没有导入视频：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importShared() async {
    final String? uri = _receivedUri;
    if (uri == null || _busy) return;
    setState(() => _busy = true);
    try {
      final VideoDownloadRecord row = await VideoDownloads.importUri(
        uri,
        saveGallery: _saveGallery,
      );
      _receivedUri = null;
      await _accept(row);
    } catch (error) {
      if (mounted) setState(() => _message = '没有导入这份视频：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _accept(VideoDownloadRecord row) async {
    bool stored = false;
    Object? storeError;
    try {
      stored = await VideoDownloadLibrary.save(row);
    } catch (error) {
      // A metadata failure cannot turn an already returned physical file into
      // a failed network download. Keep the local row and explain both facts.
      storeError = error;
    }
    if (!mounted) return;
    setState(() {
      _records = <VideoDownloadRecord>[
        row,
        for (final VideoDownloadRecord old in _records)
          if (old.path != row.path) old,
      ];
      final String storageNote = stored
          ? ''
          : '\n文件本身仍在 ${row.path}，但下载记录未能确认写入 KvStore'
                '${storeError == null ? '。' : '：$storeError'}';
      _message = row.gallerySaved
          ? '文件已保存，系统相册也已写入。$storageNote'
          : '文件已保存在 Moss 私有目录。系统相册未写入：'
                '${row.galleryError ?? '按当前选择未请求相册保存，或原生没有返回相册回执。'}'
                '$storageNote';
    });
  }

  Future<void> _saveToGallery(VideoDownloadRecord row) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final VideoDownloadRecord updated = row.withGalleryState(
        await VideoDownloads.saveGallery(row.path),
      );
      await _accept(updated);
    } catch (error) {
      if (mounted) setState(() => _message = '没有保存进系统相册：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _share(VideoDownloadRecord row) async {
    if (_busy) return;
    try {
      await VideoDownloads.share(row.path);
    } catch (error) {
      if (mounted) setState(() => _message = '无法打开系统分享：$error');
    }
  }

  Future<void> _openOriginal(VideoDownloadRecord row) async {
    if (_busy) return;
    final VideoLink? link = _parsedLink(
      row.actualUrl.isEmpty ? row.sourceUrl : row.actualUrl,
    );
    if (link == null) {
      setState(() => _message = '这份文件没有可再次打开的公开来源；文件本身没有被删除。');
      return;
    }
    try {
      await VideoDownloads.openUrl(link.uri.toString());
    } catch (error) {
      if (mounted) setState(() => _message = '无法打开来源：$error');
    }
  }

  Widget _card(VideoDownloadRecord row) {
    final double mib = row.bytes / 1024 / 1024;
    final String time = row.createdAtMs == 0
        ? ''
        : DateTime.fromMillisecondsSinceEpoch(
            row.createdAtMs,
          ).toIso8601String().substring(0, 16).replaceFirst('T', ' ');
    return Container(
      key: ValueKey('video-entry-${row.id}'),
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        border: Border.all(color: AppPalette.line),
        borderRadius: BorderRadius.circular(18),
        color: AppPalette.surface,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(row.name, style: AppType.title),
          const SizedBox(height: 6),
          Text(
            '${mib.toStringAsFixed(2)} MiB · ${row.sourceLabel}${time.isEmpty ? '' : ' · $time'}',
            style: AppType.caption,
          ),
          Text(
            '本地：${row.path}\n相册：${row.gallerySaved ? '已确认写入 ${row.galleryUri ?? ''}' : '没有写入回执'}',
            style: AppType.caption,
          ),
          if (row.galleryError != null)
            Text(
              row.galleryError!,
              style: AppType.caption.copyWith(color: AppPalette.warm),
            ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                key: ValueKey('video-preview-${row.id}'),
                onPressed: _busy
                    ? null
                    : () => Navigator.of(context).push<void>(
                        MaterialPageRoute<void>(
                          builder: (_) => LocalVideoPage(path: row.path),
                        ),
                      ),
                icon: const Icon(Icons.play_circle_outline, size: 18),
                label: const Text('预览'),
              ),
              TextButton.icon(
                key: ValueKey('video-share-${row.id}'),
                onPressed: _busy ? null : () => _share(row),
                icon: const Icon(Icons.share_outlined, size: 18),
                label: const Text('分享本地文件'),
              ),
              if (!row.gallerySaved)
                TextButton.icon(
                  key: ValueKey('video-gallery-${row.id}'),
                  onPressed: _busy ? null : () => _saveToGallery(row),
                  icon: const Icon(Icons.save_alt, size: 18),
                  label: const Text('保存到相册'),
                ),
              if (row.actualUrl.isNotEmpty || row.sourceUrl.startsWith('http'))
                TextButton.icon(
                  key: ValueKey('video-source-${row.id}'),
                  onPressed: _busy ? null : () => _openOriginal(row),
                  icon: const Icon(Icons.open_in_new, size: 18),
                  label: const Text('来源'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('下载视频')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          children: [
            Text(
              '把抖音、视频号或其他公开视频链接放在这里。你点下载后，才会访问那个地址；不会用到模型厂商 Key，也不会交给第三方代理解析。',
              style: AppType.body,
            ),
            const SizedBox(height: 8),
            Text(
              '仅保存你有权保存的公开视频。不会绕过私密权限、验证码或 DRM；平台只给受限、分段地址时，会如实提示。',
              style: AppType.caption,
            ),
            const SizedBox(height: 16),
            TextField(
              key: const ValueKey('video-download-url'),
              controller: _input,
              enabled: !_busy,
              minLines: 1,
              maxLines: 3,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: '公开视频链接或分享文案',
                hintText: '粘贴 https://…',
              ),
            ),
            CheckboxListTile(
              key: const ValueKey('video-save-gallery'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _saveGallery,
              onChanged: _busy
                  ? null
                  : (bool? yes) => setState(() => _saveGallery = yes ?? false),
              title: const Text('同时保存到系统相册'),
              subtitle: const Text('关掉就只存进 Moss。相册失败时，已下载的本地文件仍然保留。'),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  key: const ValueKey('video-download-submit'),
                  onPressed: _busy ? null : _download,
                  icon: const Icon(Icons.download_for_offline_outlined),
                  label: const Text('下载这份视频'),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('video-open-public-page'),
                  onPressed: _busy ? null : _findPublicSource,
                  icon: const Icon(Icons.public),
                  label: const Text('在页面里找播放地址'),
                ),
                if (_busy)
                  OutlinedButton.icon(
                    key: const ValueKey('video-download-cancel'),
                    onPressed: _cancel,
                    icon: const Icon(Icons.stop_circle_outlined),
                    label: const Text('请求停止'),
                  ),
              ],
            ),
            if (_receivedUri != null)
              OutlinedButton.icon(
                key: const ValueKey('video-import-shared'),
                onPressed: _busy ? null : _importShared,
                icon: const Icon(Icons.file_open),
                label: const Text('导入这个视频'),
              ),
            OutlinedButton.icon(
              key: const ValueKey('video-import-file'),
              onPressed: _busy ? null : _chooseFile,
              icon: const Icon(Icons.folder_open),
              label: const Text('导入已有视频'),
            ),
            if (_progress != null) ...[
              LinearProgressIndicator(
                value: _progress!.total > 0
                    ? (_progress!.done / _progress!.total)
                          .clamp(0.0, 1.0)
                          .toDouble()
                    : null,
              ),
              Text(
                '已读取 ${(_progress!.done / 1048576).toStringAsFixed(2)} MiB${_progress!.total > 0 ? ' / ${(_progress!.total / 1048576).toStringAsFixed(2)} MiB' : ''}',
                style: AppType.caption,
              ),
            ],
            if (_message.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Text(
                  _message,
                  key: const ValueKey('video-download-status'),
                  style: AppType.body,
                ),
              ),
            const Divider(height: 36),
            Text('本机视频与保存回执', style: AppType.title),
            if (_loading)
              const LinearProgressIndicator()
            else if (_records.isEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: Text('还没有已核验的本地视频。链接、网页访问都不能替代完整文件。'),
              ),
            for (final VideoDownloadRecord row in _records) _card(row),
          ],
        ),
      ),
    );
  }
}
