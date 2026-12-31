import 'package:flutter/material.dart';

import '../scene/scene_stage.dart' show SceneMood;
import 'avatar_mark.dart';
import 'surfaces.dart';
import 'tokens.dart';

/// Chat header: the fish avatar, name + live status line, a mood dot and the
/// cluster of secondary actions.
///
/// The widget is a [PreferredSizeWidget] so it can be dropped straight into
/// `Scaffold.appBar`. [height] is the **content** height; the build adds the
/// status-bar inset itself because `extendBodyBehindAppBar` scaffolding does
/// not do it for a custom app bar.
class ChatAppBar extends StatelessWidget implements PreferredSizeWidget {
  const ChatAppBar({
    super.key,
    required this.title,
    this.showIdentity = true,
    required this.status,
    required this.mood,
    this.avatarBase64,
    required this.onFootprints,
    required this.onComfy,
    this.onGames,
    this.onConsole,
    this.comfyOnline,
    required this.onNewChat,
    required this.onSettings,
    this.onMultiSelect,
    this.onHistory,
    this.onReplies,
    this.onVideoDownloads,
    this.onSelfJournal,
  });

  static const double height = 68;

  final String title;
  final String status;
  final SceneMood mood;
  final String? avatarBase64;

  /// 是否显示左上角的头像和名字。
  ///
  /// 手机上的聊天页传 false：空状态的大莲已经在画面中央，
  /// 顶栏再放一颗头像、再写一遍名字，两处挨着很挤。
  final bool showIdentity;
  final VoidCallback onFootprints;
  final VoidCallback onComfy;

  /// 他的作品（小游戏）。没做过也不影响：点进去是「还没有」。
  final VoidCallback? onGames;

  /// 指挥台（电脑上的 DSH）。没配工具箱地址时为 null，按钮直接不出现。
  final VoidCallback? onConsole;

  /// Null while unknown; true when ComfyUI answers (dot on the draw button).
  final bool? comfyOnline;

  final VoidCallback onNewChat;
  final VoidCallback onSettings;

  /// 进多选：勾几条，一次复制成一段文本（报问题时贴给我）。
  final VoidCallback? onMultiSelect;

  /// 历史会话：翻回以前那几段接着聊。
  final VoidCallback? onHistory;
  final VoidCallback? onReplies;
  final VoidCallback? onVideoDownloads;
  final VoidCallback? onSelfJournal;

  // 68 is the **content** height. Scaffold's `primary: true` path adds the
  // status-bar inset on top, so this widget must stay `primary`.
  @override
  Size get preferredSize => const Size.fromHeight(height);

  Color _moodColor() {
    switch (mood) {
      case SceneMood.idle:
        return AppPalette.primary;
      case SceneMood.listening:
        return AppPalette.accent;
      case SceneMood.thinking:
        return AppPalette.warm;
      case SceneMood.speaking:
        return AppPalette.primary;
      case SceneMood.away:
        return AppPalette.text3;
    }
  }

  @override
  Widget build(BuildContext context) {
    // 手机（<=480dp）上一次只露一个「更多」，平板/桌面维持原样。
    final bool compact = MediaQuery.sizeOf(context).width < 480;
    return Padding(
      padding: EdgeInsets.only(top: MediaQuery.of(context).padding.top),
      child: SizedBox(
        height: height,
        child: Row(
          children: <Widget>[
            SizedBox(width: compact ? AppSpacing.m : AppSpacing.l),
            // 空状态那颗大莲已经在画面中间了，顶栏再来一颗会和它叠在一起。
            // 需要的话（比如以后做平板布局）仍可以把它打开。
            if (showIdentity) ...<Widget>[
              AvatarMark(
                size: compact ? 30 : 34,
                glow: true,
                imageBase64: avatarBase64,
              ),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: Row(
                children: <Widget>[
                  Flexible(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        if (showIdentity)
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppType.title.copyWith(
                              color: AppPalette.text1,
                            ),
                          ),
                        Text(
                          status,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppType.caption.copyWith(
                            color: AppPalette.text3,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.s),
                  StatusDot(
                    color: _moodColor(),
                    pulse: mood == SceneMood.thinking,
                    glow: mood != SceneMood.away,
                  ),
                ],
              ),
            ),
            // 窄屏（手机）上不再摆一排图标：六个键挤在 360dp 里，
            // 每个都点不准。留一个「更多」，其余收进菜单。
            if (compact)
              _MoreMenu(
                onFootprints: onFootprints,
                onComfy: onComfy,
                onGames: onGames,
                onConsole: onConsole,
                onMultiSelect: onMultiSelect,
                onNewChat: onNewChat,
                onReplies: onReplies,
                onVideoDownloads: onVideoDownloads,
                onSettings: onSettings,
                comfyOnline: comfyOnline,
                onHistory: onHistory,
                onSelfJournal: onSelfJournal,
              )
            else ...<Widget>[
              if (onSelfJournal != null)
                _ActionIcon(
                  icon: Icons.spa_outlined,
                  tooltip: '自己的事',
                  onPressed: onSelfJournal!,
                ),
              // Accent (red) is reserved for transient states — recording,
              // thinking, errors. Primary actions use gold.
              _ActionIcon(
                icon: Icons.auto_stories_outlined,
                tooltip: '他的足迹',
                onPressed: onFootprints,
              ),
              const SizedBox(width: 4),
              _ActionIcon(
                icon: Icons.draw_rounded,
                tooltip: '画画（ComfyUI）',
                onPressed: onComfy,
                badgeColor: comfyOnline == null
                    ? null
                    : (comfyOnline! ? AppPalette.mint : AppPalette.danger),
              ),
              if (onGames != null) ...<Widget>[
                const SizedBox(width: 4),
                _ActionIcon(
                  icon: Icons.sports_esports_outlined,
                  tooltip: '他的作品',
                  onPressed: onGames!,
                ),
              ],
              if (onConsole != null) ...<Widget>[
                const SizedBox(width: 4),
                _ActionIcon(
                  icon: Icons.terminal_rounded,
                  tooltip: '指挥台（电脑上的 DSH）',
                  onPressed: onConsole!,
                ),
              ],
              if (onMultiSelect != null) ...<Widget>[
                const SizedBox(width: 4),
                _ActionIcon(
                  icon: Icons.checklist_rounded,
                  tooltip: '多选复制',
                  onPressed: onMultiSelect!,
                ),
              ],
              if (onHistory != null) ...<Widget>[
                const SizedBox(width: 4),
                _ActionIcon(
                  icon: Icons.history_rounded,
                  tooltip: '历史会话',
                  onPressed: onHistory!,
                ),
              ],
              const SizedBox(width: 4),
              _ActionIcon(
                icon: Icons.add_rounded,
                tooltip: '新会话',
                onPressed: onNewChat,
                accent: true,
              ),
              const SizedBox(width: 4),
              _ActionIcon(
                icon: Icons.settings_rounded,
                tooltip: '设置',
                onPressed: onSettings,
              ),
            ],
            const SizedBox(width: AppSpacing.l),
          ],
        ),
      ),
    );
  }
}

/// A 36px circular header action. [accent] marks the single gold-tinted
/// primary action; the rest stay ghost so the cluster reads quietly.
class _ActionIcon extends StatelessWidget {
  const _ActionIcon({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.accent = false,
    this.badgeColor,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool accent;

  /// Small dot in the corner; null hides it.
  final Color? badgeColor;

  @override
  Widget build(BuildContext context) {
    Widget button = IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(
        icon,
        size: 19,
        color: accent ? AppPalette.primary : AppPalette.text2,
      ),
      style:
          IconButton.styleFrom(
            fixedSize: const Size(36, 36),
            minimumSize: const Size(36, 36),
            padding: EdgeInsets.zero,
            backgroundColor: accent
                ? AppPalette.primary.withValues(alpha: .16)
                : Colors.white.withValues(alpha: .05),
            hoverColor: Colors.white.withValues(alpha: .12),
            highlightColor: Colors.white.withValues(alpha: .16),
            shape: const CircleBorder(),
          ).copyWith(
            side: WidgetStatePropertyAll<BorderSide>(
              BorderSide(
                color: accent
                    ? AppPalette.primary.withValues(alpha: .38)
                    : Colors.white.withValues(alpha: .08),
              ),
            ),
          ),
    );
    final Color? dot = badgeColor;
    if (dot == null) return button;
    return Stack(
      clipBehavior: Clip.none,
      children: <Widget>[
        button,
        Positioned(
          right: 1,
          bottom: 1,
          child: Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: dot,
              shape: BoxShape.circle,
              border: Border.all(color: AppPalette.surface, width: 1.5),
            ),
          ),
        ),
      ],
    );
  }
}

/// 手机上的「更多」：六个入口收进一个菜单，点一下就能到。
class _MoreMenu extends StatelessWidget {
  const _MoreMenu({
    required this.onFootprints,
    required this.onComfy,
    required this.onGames,
    required this.onConsole,
    required this.onMultiSelect,
    required this.onNewChat,
    required this.onSettings,
    required this.comfyOnline,
    this.onHistory,
    this.onReplies,
    this.onVideoDownloads,
    this.onSelfJournal,
  });

  final VoidCallback onFootprints;
  final VoidCallback onComfy;
  final VoidCallback? onGames;
  final VoidCallback? onConsole;
  final VoidCallback? onMultiSelect;
  final VoidCallback onNewChat;
  final VoidCallback onSettings;
  final bool? comfyOnline;
  final VoidCallback? onHistory;
  final VoidCallback? onReplies;
  final VoidCallback? onVideoDownloads;
  final VoidCallback? onSelfJournal;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      key: const ValueKey<String>('more-menu'),
      tooltip: '更多',
      icon: Icon(Icons.more_horiz_rounded, color: AppPalette.text2),
      color: AppPalette.surfaceHi,
      onSelected: (String value) {
        switch (value) {
          case 'self':
            onSelfJournal?.call();
          case 'footprints':
            onFootprints();
          case 'comfy':
            onComfy();
          case 'games':
            onGames?.call();
          case 'console':
            onConsole?.call();
          case 'multi':
            onMultiSelect?.call();
          case 'history':
            onHistory?.call();
          case 'replies':
            onReplies?.call();
          case 'videoDownloads':
            onVideoDownloads?.call();
          case 'new':
            onNewChat();
          case 'settings':
            onSettings();
        }
      },
      itemBuilder: (BuildContext context) => <PopupMenuEntry<String>>[
        if (onSelfJournal != null)
          PopupMenuItem<String>(
            key: const ValueKey('chat-self-journal'),
            value: 'self',
            child: _MenuRow(icon: Icons.spa_outlined, label: '自己的事'),
          ),
        if (onReplies != null)
          PopupMenuItem<String>(
            value: 'replies',
            child: _MenuRow(icon: Icons.chat_bubble_outline, label: '手机行动'),
          ),
        if (onVideoDownloads != null)
          PopupMenuItem<String>(
            key: const ValueKey<String>('chat-video-downloads'),
            value: 'videoDownloads',
            child: _MenuRow(
              icon: Icons.download_for_offline_outlined,
              label: '下载视频',
            ),
          ),
        PopupMenuItem<String>(
          value: 'footprints',
          child: _MenuRow(icon: Icons.auto_stories_outlined, label: '他的足迹'),
        ),
        PopupMenuItem<String>(
          value: 'comfy',
          child: _MenuRow(
            icon: Icons.draw_rounded,
            label: '画画',
            dot: comfyOnline == null
                ? null
                : (comfyOnline! ? AppPalette.mint : AppPalette.danger),
          ),
        ),
        if (onGames != null)
          PopupMenuItem<String>(
            value: 'games',
            child: _MenuRow(icon: Icons.sports_esports_outlined, label: '他的作品'),
          ),
        if (onConsole != null)
          PopupMenuItem<String>(
            value: 'console',
            child: _MenuRow(icon: Icons.terminal_rounded, label: '指挥台'),
          ),
        if (onMultiSelect != null)
          PopupMenuItem<String>(
            value: 'multi',
            child: _MenuRow(icon: Icons.checklist_rounded, label: '多选复制'),
          ),
        if (onHistory != null)
          PopupMenuItem<String>(
            value: 'history',
            child: _MenuRow(icon: Icons.history_rounded, label: '历史会话'),
          ),
        const PopupMenuDivider(),
        PopupMenuItem<String>(
          value: 'new',
          child: _MenuRow(icon: Icons.add_rounded, label: '新会话'),
        ),
        PopupMenuItem<String>(
          value: 'settings',
          child: _MenuRow(icon: Icons.settings_rounded, label: '设置'),
        ),
      ],
    );
  }
}

class _MenuRow extends StatelessWidget {
  const _MenuRow({required this.icon, required this.label, this.dot});

  final IconData icon;
  final String label;
  final Color? dot;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        Icon(icon, size: 19, color: AppPalette.text2),
        const SizedBox(width: 12),
        Text(label, style: AppType.body.copyWith(color: AppPalette.text1)),
        if (dot != null) ...<Widget>[
          const SizedBox(width: 8),
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
          ),
        ],
      ],
    );
  }
}
