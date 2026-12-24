import 'package:flutter/material.dart';

class LocalVideoPage extends StatelessWidget {
  const LocalVideoPage({super.key, required this.path, this.title = '本地视频'});
  final String path;
  final String title;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: const Padding(
      padding: EdgeInsets.all(24),
      child: Text('本地播放器只在支持文件访问的手机端打开；这个环境没有这首视频可用的本地文件。'),
    ),
  );
}
