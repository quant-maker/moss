import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../ui/tokens.dart';

class LocalVideoPage extends StatefulWidget {
  const LocalVideoPage({super.key, required this.path, this.title = '本地视频'});
  final String path;
  final String title;

  @override
  State<LocalVideoPage> createState() => _LocalVideoPageState();
}

class _LocalVideoPageState extends State<LocalVideoPage> {
  VideoPlayerController? _controller;
  String _error = '';

  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  Future<void> _open() async {
    try {
      final VideoPlayerController controller = VideoPlayerController.file(
        File(widget.path),
      );
      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      setState(() => _controller = controller);
    } catch (error) {
      if (mounted) {
        setState(
          () => _error =
              '播放器无法打开这份视频：$error\n文件仍在 $widget.path，可用「分享」交给手机上的其他播放器。',
        );
      }
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final VideoPlayerController? controller = _controller;
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      backgroundColor: AppPalette.ink,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: _error.isNotEmpty
              ? Text(_error, style: AppType.body)
              : controller == null
              ? const Center(child: CircularProgressIndicator())
              : Column(
                  children: [
                    AspectRatio(
                      aspectRatio: controller.value.aspectRatio > 0
                          ? controller.value.aspectRatio
                          : 16 / 9,
                      child: VideoPlayer(controller),
                    ),
                    const SizedBox(height: 16),
                    VideoProgressIndicator(controller, allowScrubbing: true),
                    const SizedBox(height: 12),
                    ValueListenableBuilder<VideoPlayerValue>(
                      valueListenable: controller,
                      builder: (_, VideoPlayerValue value, __) =>
                          IconButton.filled(
                            key: const ValueKey('local-video-play'),
                            tooltip: value.isPlaying ? '暂停' : '播放',
                            onPressed: () => setState(() {
                              if (value.isPlaying) {
                                controller.pause();
                              } else {
                                controller.play();
                              }
                            }),
                            icon: Icon(
                              value.isPlaying ? Icons.pause : Icons.play_arrow,
                            ),
                          ),
                    ),
                    Text('本地文件：$widget.path', style: AppType.caption),
                  ],
                ),
        ),
      ),
    );
  }
}
