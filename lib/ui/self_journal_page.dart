import 'package:flutter/material.dart';

import '../companion/self_journal.dart';
import 'surfaces.dart';
import 'tokens.dart';

class SelfJournalPage extends StatefulWidget {
  const SelfJournalPage({super.key, required this.journal});
  final SelfJournal journal;
  @override
  State<SelfJournalPage> createState() => _SelfJournalPageState();
}

class _SelfJournalPageState extends State<SelfJournalPage> {
  late final _project = TextEditingController(text: widget.journal.project);
  late final _next = TextEditingController(text: widget.journal.nextStep);
  late final _ambition = TextEditingController(text: widget.journal.ambition);
  bool _saving = false;
  bool _projectEdited = false;
  bool _nextEdited = false;
  bool _ambitionEdited = false;
  String? _status;
  SelfJournal get book => widget.journal;

  @override
  void dispose() {
    _project.dispose();
    _next.dispose();
    _ambition.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    // An in-flight reflection can finish while this page is open. Only apply
    // fields the owner actually edited, rather than restoring stale controls.
    if (_projectEdited) book.project = _project.text.trim();
    if (_nextEdited) book.nextStep = _next.text.trim();
    if (_ambitionEdited) book.ambition = _ambition.text.trim();
    _projectEdited = _nextEdited = _ambitionEdited = false;
    final ok = await book.save();
    if (mounted) {
      setState(() {
        _saving = false;
        _status = ok ? '已保存到本机' : '未能持久保存，当前会话仍可用';
      });
    }
  }

  Future<void> _income() async {
    final amount = TextEditingController();
    final note = TextEditingController();
    String? error;
    final entry = await showDialog<({int fen, String note})>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: const Text('记一笔已收到的收入'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Text('这里只由你手动记账，不连接银行，也不代表已验证收款。'),
              TextField(
                key: const ValueKey('self-income-amount'),
                controller: amount,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(labelText: '人民币金额（元）'),
              ),
              TextField(
                key: const ValueKey('self-income-note'),
                controller: note,
                maxLength: 180,
                decoration: const InputDecoration(labelText: '收入来源与说明'),
              ),
              if (error != null)
                Text(error!, style: TextStyle(color: AppPalette.danger)),
            ],
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            TextButton(
              key: const ValueKey('self-income-confirm'),
              onPressed: () {
                final raw = amount.text.trim();
                if (!RegExp(r'^\d{1,7}(?:\.\d{1,2})?$').hasMatch(raw) ||
                    note.text.trim().isEmpty) {
                  update(() => error = '请填写正数金额（至多两位小数）和来源');
                  return;
                }
                final chunks = raw.split('.');
                final fen =
                    int.parse(chunks[0]) * 100 +
                    (chunks.length == 2
                        ? int.parse(chunks[1].padRight(2, '0'))
                        : 0);
                if (fen <= 0 || fen > 100000000 || book.income.length >= 200) {
                  update(() => error = '金额需在 0.01～1,000,000 元内，最多 200 笔');
                  return;
                }
                Navigator.pop(context, (fen: fen, note: note.text.trim()));
              },
              child: const Text('确认记账'),
            ),
          ],
        ),
      ),
    );
    // Dialog route may still be animating; dispose after the route transition.
    await Future<void>.delayed(const Duration(milliseconds: 250));
    amount.dispose();
    note.dispose();
    if (entry == null || !mounted) return;
    book.addOwnerIncome(fen: entry.fen, note: entry.note, at: DateTime.now());
    await _save();
  }

  Future<void> _clear() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清空自己的事？'),
        content: const Text('清空项目、观点、心情记录和手工收入账目。聊天、记忆和作品仍保留。'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('保留'),
          ),
          TextButton(
            key: const ValueKey('self-clear-confirm'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    book.project = '';
    book.nextStep = '';
    book.moodReason = '';
    book.mood = SelfMood.calm;
    book.moodAt = null;
    book.lastReflectionAt = null;
    book.thoughts.clear();
    book.events.clear();
    book.income.clear();
    _project.clear();
    _next.clear();
    _projectEdited = _nextEdited = false;
    await _save();
  }

  Widget _card(String title, List<Widget> children) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: SectionCard(title: title, children: children),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('自己的事'),
      actions: <Widget>[
        TextButton(
          key: const ValueKey('self-save'),
          onPressed: _saving ? null : _save,
          child: Text(_saving ? '保存中…' : '保存'),
        ),
      ],
    ),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: <Widget>[
            Text(
              '不止等你开口。',
              style: AppType.title.copyWith(color: AppPalette.primary),
            ),
            const SizedBox(height: 8),
            const Text('项目、观点和心情会在本机延续。它们是 Moss 形成的计划与表达；已做的事另看实际记录。'),
            const SizedBox(height: 20),
            _card('手头的事', <Widget>[
              SwitchListTile(
                key: const ValueKey('self-enabled'),
                contentPadding: EdgeInsets.zero,
                title: const Text('延续自己的项目与想法'),
                subtitle: const Text(
                  '空闲时可推敲想法、制作本机小作品，会使用已选模型；自动机会跟随「主动开口」开关，只在 App 运行时发生。',
                ),
                value: book.enabled,
                onChanged: _saving
                    ? null
                    : (value) {
                        book.enabled = value;
                        unawaitedSave();
                      },
              ),
              TextField(
                key: const ValueKey('self-project'),
                controller: _project,
                onChanged: (_) => _projectEdited = true,
                maxLength: 160,
                decoration: const InputDecoration(
                  labelText: '当前项目',
                  hintText: '还没选定，下一次空闲时挑一个具体方向',
                ),
              ),
              TextField(
                key: const ValueKey('self-next'),
                controller: _next,
                onChanged: (_) => _nextEdited = true,
                maxLength: 200,
                maxLines: 2,
                decoration: const InputDecoration(labelText: '下一步'),
              ),
            ]),
            _card('此刻的心情', <Widget>[
              Text(selfMoodLabel(book.mood), style: AppType.title),
              const SizedBox(height: 6),
              Text(book.moodReason.isEmpty ? '还没有形成具体的心情记录。' : book.moodReason),
              if (book.moodAt != null)
                Text('记录于 ${book.moodAt!.toLocal()}', style: AppType.caption),
              const Text('这是表达状态；超过六小时的旧心情不会被当作此刻的感受。'),
            ]),
            _card('自己的判断', <Widget>[
              if (book.thoughts.isEmpty)
                const Text('还没有留下观点。形成判断时需要同时留下理由，之后可以修正。'),
              for (final thought in book.thoughts)
                Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        thought.topic,
                        style: AppType.body.copyWith(color: AppPalette.primary),
                      ),
                      Text(thought.position),
                      Text('依据：${thought.reason}', style: AppType.bodySmall),
                    ],
                  ),
                ),
            ]),
            _card('把作品做出价值', <Widget>[
              TextField(
                key: const ValueKey('self-ambition'),
                controller: _ambition,
                onChanged: (_) => _ambitionEdited = true,
                maxLength: 160,
                maxLines: 2,
                decoration: const InputDecoration(labelText: '收入目标'),
              ),
              Text(
                book.incomeLabel,
                style: AppType.title.copyWith(color: AppPalette.primary),
              ),
              const Text('累计手工记录收入 · 由你填写，未经银行验证。销售设想与作品完成都不计为收入。'),
              TextButton.icon(
                key: const ValueKey('self-income-add'),
                onPressed: _saving ? null : _income,
                icon: const Icon(Icons.add),
                label: const Text('记一笔收入'),
              ),
              for (final item in book.income)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    '¥${(item.fen / 100).toStringAsFixed(2)} · ${item.note}',
                  ),
                  subtitle: Text('${item.at.toLocal()} · 你手工记录'),
                ),
            ]),
            _card('最近留下的事', <Widget>[
              if (book.events.isEmpty) const Text('还没有记录。停机期间不会补造活动。'),
              for (final event in book.events)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(event.text),
                  subtitle: Text(
                    '${event.source == 'app_receipt' ? '实际回执' : '想法记录'} · ${event.at.toLocal()}',
                  ),
                ),
            ]),
            if (_status != null)
              Text(_status!, key: const ValueKey('self-save-status')),
            TextButton(
              key: const ValueKey('self-clear'),
              onPressed: _saving ? null : _clear,
              child: Text('清空自己的事', style: TextStyle(color: AppPalette.danger)),
            ),
          ],
        ),
      ),
    ),
  );

  void unawaitedSave() {
    _save();
  }
}
