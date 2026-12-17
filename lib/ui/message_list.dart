import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../companion/game_marker.dart';

import '../main.dart' show Message;
import 'bubble.dart';
import 'tokens.dart';

/// Formats [at] as `HH:mm`, prefixed with `M月d日 ` when it is not today.
/// Hand-rolled to avoid a dependency on `intl`.
String _timeLabel(DateTime at) {
  final DateTime now = DateTime.now();
  final bool today =
      at.year == now.year && at.month == now.month && at.day == now.day;
  final String hh = at.hour.toString().padLeft(2, '0');
  final String mm = at.minute.toString().padLeft(2, '0');
  return today ? '$hh:$mm' : '${at.month}月${at.day}日 $hh:$mm';
}

/// Scrollable chat history rendered as a list of [MessageBubble]s.
///
/// The list owns no state: the owning page supplies the messages, streaming
/// flags and the image-open callback.
class MessageList extends StatelessWidget {
  const MessageList({
    super.key,
    required this.messages,
    required this.busy,
    required this.waitingFirstToken,
    required this.onOpenImage,
    this.onOpenGame,
    this.padding,
    this.controller,
    this.topInset = 0,
    this.avatarBase64,
    this.userAvatarBase64,
    this.glaze = false,
    this.selectionMode = false,
    this.selected = const <int>{},
    this.unreadStartAt,
    this.unreadAnchorKey,
    this.onToggleSelected,
    this.onStartSelection,
  });

  final List<Message> messages;
  final bool busy;
  final bool waitingFirstToken;
  final void Function(String) onOpenImage;

  /// 点开他做的小玩意（聊天里的卡片）。
  final void Function(String id)? onOpenGame;
  final EdgeInsets? padding;
  final ScrollController? controller;
  final String? avatarBase64;
  final String? userAvatarBase64;
  final bool glaze;

  /// 顶栏盖在内容上（`extendBodyBehindAppBar`），列表得让出顶栏的高度，
  /// 否则第一条消息的头像会正好压在他的头像/标题底下，看着像叠在一起。
  final double topInset;

  /// 多选模式：长按一条进来，之后点谁选谁，顶部那条栏负责复制。
  final bool selectionMode;
  final Set<int> selected;

  /// 未读起点：用消息时间找，不要拿索引跨越载入历史后的列表。
  final int? unreadStartAt;
  final GlobalKey? unreadAnchorKey;
  final void Function(int index)? onToggleSelected;
  final void Function(int index)? onStartSelection;

  @override
  Widget build(BuildContext context) {
    final EdgeInsets effectivePadding =
        padding ??
        EdgeInsets.fromLTRB(
          0,
          MediaQuery.of(context).padding.top + topInset,
          0,
          20,
        );

    final Widget list = ListView.builder(
      controller: controller,
      padding: effectivePadding,
      itemCount: messages.length,
      itemBuilder: (BuildContext context, int i) {
        final Message m = messages[i];
        final bool mine = m.role == 'user';
        final bool typing =
            !mine && busy && waitingFirstToken && m.content.isEmpty;
        final bool showName =
            !mine && (i == 0 || messages[i - 1].role != 'assistant');
        final bool showTime =
            i == 0 ||
            m.at.difference(messages[i - 1].at).inMinutes >= 5;
        final double gap;
        if (i == 0) {
          gap = 0;
        } else if (messages[i - 1].role == m.role) {
          gap = 4;
        } else {
          gap = 14;
        }

        final String? b64 = m.imageBase64;
        final Widget? image = b64 == null
            ? null
            : _MessageImage(
                key: ValueKey<String>(b64),
                base64: b64,
                width: mine ? 170 : 260,
                onTap: () => onOpenImage(b64),
              );
        final bool isLast = i == messages.length - 1;
        final bool showCaret =
            isLast && busy && !waitingFirstToken && m.role == 'assistant';

        final bool picked = selectionMode && selected.contains(i);
        final ({String id, String title})? game = parseGameMessage(m.content);
        // 卡片要能点，就不能走可选文本的气泡（它会把点击吃掉）。
        if (game != null && onOpenGame != null) {
          return Padding(
            padding: EdgeInsets.only(top: gap),
            child: _GameCard(
              title: game.title,
              onTap: () => onOpenGame!(game.id),
            ),
          );
        }
        Widget bubble = MessageBubble(
          content: m.content,
          mine: mine,
          mark: selectionMode ? _SelectionMark(picked: picked) : null,
          showName: showName,
          image: image,
          typing: typing,
          trailing: showCaret ? const StreamingCaret() : null,
          avatarBase64: avatarBase64,
          userAvatarBase64: userAvatarBase64,
          glaze: glaze,
        );
        if (isLast) {
          bubble = TweenAnimationBuilder<double>(
            key: ValueKey<Message>(messages.last),
            tween: Tween<double>(begin: .6, end: 1),
            duration: AppDurations.entrance,
            curve: Curves.easeOutCubic,
            builder: (BuildContext context, double v, Widget? child) {
              return Opacity(
                opacity: v,
                child: Transform.translate(
                  offset: Offset(0, 6 * (1 - v)),
                  child: child,
                ),
              );
            },
            child: bubble,
          );
        }

        if (selectionMode || onStartSelection != null) {
          final bool picked = selected.contains(i);
          // 多选时气泡里的可选文本会把点击吃掉（它在监听自己的选择手势），
          // 所以先把内容让出去，让这一层拿点击——这时候本来也不需要选字。
          final Widget content = selectionMode ? IgnorePointer(child: bubble) : bubble;
          bubble = GestureDetector(
            behavior: HitTestBehavior.opaque,
            onLongPress: () {
              if (selectionMode) {
                onToggleSelected?.call(i);
              } else {
                onStartSelection?.call(i);
              }
            },
            onTap: selectionMode ? () => onToggleSelected?.call(i) : null,
            child: Stack(
              children: <Widget>[
                if (picked)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: ColoredBox(
                        color: AppPalette.primary.withValues(alpha: .10),
                      ),
                    ),
                  ),
                content,
              ],
            ),
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            if (unreadStartAt != null && m.at.millisecondsSinceEpoch == unreadStartAt)
              Container(
                key: unreadAnchorKey,
                margin: const EdgeInsets.only(bottom: AppSpacing.s),
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.s),
                decoration: BoxDecoration(
                  color: AppPalette.danger.withValues(alpha: .1),
                  borderRadius: BorderRadius.circular(AppRadii.s),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    Container(
                      key: const ValueKey<String>('chat-unread-dot'),
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: AppPalette.danger,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.s),
                    Text(
                      '离开时他来找过你，从这句开始',
                      key: const ValueKey<String>('chat-first-unread'),
                      style: AppType.caption.copyWith(color: AppPalette.danger),
                    ),
                  ],
                ),
              ),
            if (showTime)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Center(
                  child: Text(
                    _timeLabel(m.at),
                    key: ValueKey<String>('time-$i'),
                    style: AppType.caption.copyWith(color: AppPalette.text3),
                  ),
                ),
              ),
            Padding(
              padding: EdgeInsets.only(top: gap),
              child: bubble,
            ),
          ],
        );
      },
    );

    // 多选时把桌面滚动条变成"抓不住"的：电脑上那条 thumb 只有几像素宽，
    // 划一条消息过去就抓住了，一拖直接跳到很早的地方，勾好的全废。
    // 这里只关掉它的命中测试（interactive: false），条还看得见、滚轮和拖动照旧能滚。
    if (!selectionMode) return list;
    return ScrollConfiguration(
      behavior: const _GrablessScrollBehavior(),
      child: list,
    );
  }
}

/// 聊天里的作品卡片：一个标题加一行「点开玩」，点了直接进游戏。
class _GameCard extends StatelessWidget {
  const _GameCard({required this.title, required this.onTap});

  final String title;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Material(
        color: AppPalette.surfaceAlt,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          key: const ValueKey<String>('game-card'),
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(Icons.sports_esports_outlined, size: 20, color: AppPalette.primary),
                const SizedBox(width: 10),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(title, style: AppType.body, maxLines: 1, overflow: TextOverflow.ellipsis),
                      const SizedBox(height: 2),
                      Text(
                        '点开玩 ›',
                        style: AppType.caption.copyWith(color: AppPalette.text3),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 多选时的勾选圈，占头像那一格（26px）。
///
/// 选中的是实心金圈 + 白勾，没选的是空心圈；两种都 26px，
/// 所以进多选那一刻气泡不会因为「头像换成了圈」而跳一下。
class _SelectionMark extends StatelessWidget {
  const _SelectionMark({required this.picked});

  final bool picked;

  @override
  Widget build(BuildContext context) {
    if (!picked) {
      return const Icon(
        Icons.radio_button_unchecked,
        size: 24,
        color: AppPalette.text3,
      );
    }
    return Container(
      width: 26,
      height: 26,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: AppPalette.primary,
      ),
      child: Icon(Icons.check_rounded, size: 17, color: AppPalette.ink),
    );
  }
}

/// Decodes its base64 image exactly once, then reuses the bytes on rebuild.
class _MessageImage extends StatefulWidget {
  const _MessageImage({
    super.key,
    required this.base64,
    required this.width,
    required this.onTap,
  });

  final String base64;
  final double width;
  final VoidCallback onTap;

  @override
  State<_MessageImage> createState() => _MessageImageState();
}

class _MessageImageState extends State<_MessageImage> {
  late Uint8List _bytes;

  @override
  void initState() {
    super.initState();
    _bytes = base64Decode(widget.base64);
  }

  @override
  void didUpdateWidget(_MessageImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.base64 != oldWidget.base64) {
      _bytes = base64Decode(widget.base64);
    }
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: widget.onTap,
      child: Image.memory(
        _bytes,
        width: widget.width,
        fit: BoxFit.contain,
      ),
    );
  }
}

/// 滚动条照常显示，但不接受拖动——多选时用，免得手一滑就跳走。
class _GrablessScrollBehavior extends MaterialScrollBehavior {
  const _GrablessScrollBehavior();

  @override
  Widget buildScrollbar(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    return Scrollbar(
      controller: details.controller,
      interactive: false,
      child: child,
    );
  }
}
