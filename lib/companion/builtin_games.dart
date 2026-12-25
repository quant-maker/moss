/// 内置作品：不是他写的，是 App 自带的。
///
/// 为什么单独一套：内置作品不进 `shared_preferences`（几十 KB 的 HTML 塞进去
/// 每次读写都要序列化一遍），而是走 Flutter asset；也不出现在「改版」流程里，
/// 他只能读，不能覆盖。
///
/// 两种形态：
/// · `dir` 为空：单个 HTML 文件（自己写的那个射击游戏）
/// · 给了 `dir`：一整个目录，入口是 `dir + entry`，游戏自己的 JS/CSS/字体
///   按相对路径在同目录下找。这类游戏必须是**真文件**，不能拼成字符串塞进
///   srcdoc——相对路径会全部失效。
library;

import 'package:flutter/services.dart' show rootBundle;

class BuiltinGame {
  const BuiltinGame({
    required this.id,
    required this.title,
    required this.note,
    this.asset = '',
    this.dir = '',
    this.entry = 'index.html',
    this.landscapeHint = false,
  });

  final String id;
  final String title;

  /// 列表里那一行小字。
  final String note;

  /// 单文件形态的 Flutter asset 路径。
  final String asset;

  /// 目录形态的 asset 目录（以 / 结尾）。
  final String dir;

  /// 目录形态的入口文件名。
  final String entry;

  /// 手机上横屏才看得全（第一人称射击、竞速这些）。
  final bool landscapeHint;

  /// 整页目录里的入口，例如 `assets/games/fable/games/saltline/index.html`。
  String? get entryAsset => dir.isEmpty ? null : '$dir$entry';
}

const List<BuiltinGame> kBuiltinGames = <BuiltinGame>[
  BuiltinGame(
    id: 'builtin:tofu_dodge',
    title: '豆腐别跑',
    note: '原创 2.5D · 豆腐躲刀 / 厨师落刀 · 本地AI · 42 秒双视角小局',
    dir: 'assets/games/tofu_dodge/',
    entry: 'index.html',
  ),
  BuiltinGame(
    id: 'builtin:dust_breach',
    title: '荒漠突围',
    note: '第一人称射击 · 不限时 · 5 种武器 · 可开无敌 · 建议横屏',
    asset: 'assets/games/dust_breach.html',
    landscapeHint: true,
  ),
  BuiltinGame(
    id: 'builtin:fable.saltline',
    title: '盐线',
    note: '射击 · 3D · 离线可玩 · @felixrieseberg',
    dir: 'assets/games/fable/games/saltline/',
    entry: 'index.html',
    landscapeHint: true,
  ),
  BuiltinGame(
    id: 'builtin:fable.what-the-water-keeps',
    title: '水所收藏',
    note: '冒险 · 3D · 治愈 · @kevin_t_ngo',
    dir: 'assets/games/fable/games/_mirror/what-the-water-keeps/',
    entry: 'index.html',
  ),
  BuiltinGame(
    id: 'builtin:fable.lanternfall',
    title: '灯落',
    note: '动作 · 3D · 离线可玩 · @loktar00',
    dir: 'assets/games/fable/games/_mirror/lanternfall/',
    entry: 'index.html',
    landscapeHint: true,
  ),
  BuiltinGame(
    id: 'builtin:fable.emberdeep',
    title: '余烬深渊',
    note: '探索 · 3D · 多人联机 · @DNDNoob',
    dir: 'assets/games/fable/games/emberdeep/',
    entry: 'index.html',
    landscapeHint: true,
  ),
  BuiltinGame(
    id: 'builtin:fable.sternenjaeger',
    title: '星辰猎手',
    note: '射击 · 太空 · 离线可玩 · @oldzitterhand',
    dir: 'assets/games/fable/games/sternenjaeger/',
    entry: 'index.html',
    landscapeHint: true,
  ),
  BuiltinGame(
    id: 'builtin:fable.shuttlestrike',
    title: '羽球对决',
    note: '体育 · 体感 · 离线可玩 · @fedifianto',
    dir: 'assets/games/fable/games/shuttlestrike/',
    entry: 'index.html',
    landscapeHint: true,
  ),
  BuiltinGame(
    id: 'builtin:fable.daedalus',
    title: '代达罗斯',
    note: '解谜 · 神话 · 离线可玩 · @S77FFY',
    dir: 'assets/games/fable/games/daedalus/',
    entry: 'index.html',
  ),
  BuiltinGame(
    id: 'builtin:fable.universo',
    title: '宇宙临时工',
    note: '休闲 · 移动端 · 离线可玩 · @masugus',
    dir: 'assets/games/fable/games/fivemin/',
    entry: 'index.html',
  ),
  BuiltinGame(
    id: 'builtin:fable.jimao',
    title: '几猫 3A 大作',
    note: '射击 · 3D · 离线可玩 · @Fangshuming-star',
    dir: 'assets/games/fable/games/webshoot/',
    entry: 'index.html',
    landscapeHint: true,
  ),
  BuiltinGame(
    id: 'builtin:fable.dawnward',
    title: '破晓',
    note: '动作 · 3D · 离线可玩 · @GavinLOrio',
    dir: 'assets/games/fable/games/randomgame/',
    entry: 'index.html',
    landscapeHint: true,
  ),
  BuiltinGame(
    id: 'builtin:fable.aquila',
    title: '鹰旗',
    note: '开放世界 · 3D · 离线可玩 · @GavinLOrio',
    dir: 'assets/games/fable/games/randomgame/',
    entry: 'aquila.html',
    landscapeHint: true,
  ),
  BuiltinGame(
    id: 'builtin:fable.apex-circuit',
    title: '顶点赛道',
    note: '竞速 · 3D · 离线可玩 · @Adnanabbas17',
    dir: 'assets/games/fable/games/gametest/',
    entry: 'index.html',
    landscapeHint: true,
  ),
  BuiltinGame(
    id: 'builtin:fable.tuktuk',
    title: '突突车：让开老板',
    note: '竞速 · 休闲 · 离线可玩 · @basemazab',
    dir: 'assets/games/fable/games/tuktuk/',
    entry: 'index.html',
    landscapeHint: true,
  ),
  BuiltinGame(
    id: 'builtin:fable.pathogen-defence',
    title: '病原体防线',
    note: '策略 · 塔防 · 离线可玩 · @DraftRelic275',
    dir: 'assets/games/fable/games/towerdefence/',
    entry: 'index.html',
  ),
];

BuiltinGame? builtinGameById(String id) {
  for (final BuiltinGame game in kBuiltinGames) {
    if (game.id == id) return game;
  }
  return null;
}

/// 读内置作品的单文件 HTML。asset 丢了就返回空串，调用方按「打不开」处理，
/// 不要假装它能玩。
Future<String> loadBuiltinHtml(String id) async {
  final BuiltinGame? game = builtinGameById(id);
  if (game == null || game.asset.isEmpty) return '';
  try {
    return await rootBundle.loadString(game.asset);
  } catch (_) {
    return '';
  }
}

/// 目录形态的内置作品：交出一个可以在 iframe / WebView 里直接打开的 asset 路径。
/// web 是相对路径（`assets/assets/...`），安卓由 WebView 的 loadFlutterAsset 解析。
String? loadBuiltinEntry(String id) {
  final BuiltinGame? game = builtinGameById(id);
  if (game == null) return null;
  return game.entryAsset;
}
