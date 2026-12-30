import 'dart:async';

import 'package:flutter/material.dart';

import '../settings/uninstall_cleanup.dart';
import 'tokens.dart';

/// 从现有设置页进入；打开和切换选项都只是检查，不触发删除。
class ModelCleanupPage extends StatefulWidget {
  const ModelCleanupPage({super.key, UninstallCleanupProcess? process})
    : _process = process;

  final UninstallCleanupProcess? _process;

  @override
  State<ModelCleanupPage> createState() => _ModelCleanupPageState();
}

class _ModelCleanupPageState extends State<ModelCleanupPage> {
  late final UninstallCleanupProcess _process =
      widget._process ?? createUninstallCleanupProcess();
  ModelCleanupInventory? _inventory;
  ModelCleanupReport? _report;
  final Set<String> _selected = <String>{};
  bool _selectionInitialized = false;
  bool _busy = false;
  String _error = '';

  @override
  void initState() {
    super.initState();
    unawaited(_inspect());
  }

  Future<void> _inspect() async {
    if (_busy || !mounted) return;
    setState(() {
      _busy = true;
      _error = '';
      _report = null;
    });
    await _loadInventory();
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _loadInventory() async {
    try {
      final ModelCleanupInventory value = await _process.inspect();
      final Set<String> selectable = value.selectableEntries
          .map((ModelCleanupEntry entry) => entry.kind.name)
          .toSet();
      if (!mounted) return;
      setState(() {
        _inventory = value;
        if (!_selectionInitialized) {
          _selected.addAll(selectable);
          _selectionInitialized = true;
        } else {
          _selected.removeWhere((String kind) => !selectable.contains(kind));
        }
      });
    } catch (error) {
      if (mounted) setState(() => _error = '检查模型目录失败：$error');
    }
  }

  Future<void> _confirmAndDelete() async {
    if (_busy) return;
    final ModelCleanupInventory? inventory = _inventory;
    if (inventory == null || !inventory.supported) return;
    final List<ModelCleanupEntry> chosen = inventory.selectableEntries
        .where((ModelCleanupEntry entry) => _selected.contains(entry.kind.name))
        .toList(growable: false);
    if (chosen.isEmpty) return;
    final Map<String, String> confirmed = Map<String, String>.unmodifiable(
      <String, String>{
        for (final ModelCleanupEntry entry in chosen)
          entry.kind.name: entry.path!,
      },
    );

    final bool? accepted = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: const Text('确认清理这些模型？'),
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const Text(
                  '模型文件、目录内子文件和未完成的 .part 删除后不能由本页面恢复；'
                  '以后使用对应本机功能需要重新下载。只处理下列精确目录。',
                ),
                const SizedBox(height: 12),
                for (final ModelCleanupEntry entry in chosen) ...<Widget>[
                  Text(
                    '${entry.kind.label} · ${entry.fileCount} 个文件 · ${entry.sizeLabel}',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  SelectableText(entry.path!),
                  const SizedBox(height: 10),
                ],
              ],
            ),
          ),
          actions: <Widget>[
            TextButton(
              key: const ValueKey('model-cleanup-keep'),
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('保留'),
            ),
            FilledButton(
              key: const ValueKey('model-cleanup-confirm'),
              style: FilledButton.styleFrom(backgroundColor: AppPalette.danger),
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('确认清理'),
            ),
          ],
        );
      },
    );
    if (accepted != true || !mounted || _busy) return;

    setState(() {
      _busy = true;
      _error = '';
      _report = null;
    });
    try {
      final ModelCleanupReport result = await _process.cleanup(
        confirmedDirectories: confirmed,
        confirmOwnedModels: true,
        confirmDirectoriesExact: true,
      );
      if (!mounted) return;
      setState(() => _report = result);
      // 报告本身已经逐项复核；这里只读刷新，绝不自动再删。
      await _loadInventory();
    } catch (error) {
      if (mounted) setState(() => _error = '清理未正常结束：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ModelCleanupInventory? inventory = _inventory;
    return Scaffold(
      appBar: AppBar(
        title: const Text('卸载前清理'),
        actions: <Widget>[
          IconButton(
            key: const ValueKey('model-cleanup-refresh'),
            tooltip: '重新检查',
            onPressed: _busy ? null : _inspect,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 36),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Text(
                    '只清理 Moss 下载的模型目录及其中文件、子目录和 .part。'
                    '不会动聊天、Key、设置、API 提供商、人设、作品、Moss 视频或系统相册；'
                    '你另存到别处的副本也不能在这里确认。',
                    style: AppType.bodySmall.copyWith(color: AppPalette.text2),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '请先等待模型下载与生成结束。当前页面没有全部引擎的忙碌状态，'
                    '不能替你证明它们已停止；这里也不会在卸载时自动进行系统级清理。',
                    style: AppType.caption.copyWith(color: AppPalette.warm),
                  ),
                  const SizedBox(height: 16),
                  if (_busy && inventory == null)
                    const Center(child: CircularProgressIndicator())
                  else if (inventory == null)
                    Text(
                      _error.isEmpty ? '还没有目录检查结果。' : _error,
                      style: AppType.bodySmall.copyWith(
                        color: AppPalette.danger,
                      ),
                    )
                  else if (!inventory.supported)
                    Text(
                      inventory.supportReason,
                      key: const ValueKey('model-cleanup-unsupported'),
                      style: AppType.bodySmall.copyWith(color: AppPalette.warm),
                    )
                  else
                    _inventoryList(inventory),
                  if (_error.isNotEmpty && inventory != null) ...<Widget>[
                    const SizedBox(height: 10),
                    Text(
                      _error,
                      style: AppType.caption.copyWith(color: AppPalette.danger),
                    ),
                  ],
                  if (_report case final ModelCleanupReport report) ...<Widget>[
                    const SizedBox(height: 18),
                    _ReportView(report: report),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _inventoryList(ModelCleanupInventory inventory) {
    final bool canDelete =
        !_busy &&
        inventory.selectableEntries.any(
          (ModelCleanupEntry entry) => _selected.contains(entry.kind.name),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text('已下载的模型', style: AppType.title),
        const SizedBox(height: 6),
        if (inventory.selectableEntries.isEmpty)
          Text(
            '没有发现可清理的模型文件。空目录和未下载的模型不会算作清理成功。',
            style: AppType.bodySmall.copyWith(color: AppPalette.text3),
          ),
        for (final ModelCleanupEntry entry in inventory.entries)
          _EntryTile(
            key: ValueKey<String>('model-cleanup-row-${entry.kind.name}'),
            entry: entry,
            selected: _selected.contains(entry.kind.name),
            enabled: !_busy,
            onChanged: (bool selected) {
              setState(() {
                if (selected) {
                  _selected.add(entry.kind.name);
                } else {
                  _selected.remove(entry.kind.name);
                }
              });
            },
          ),
        const SizedBox(height: 12),
        FilledButton.icon(
          key: const ValueKey('model-cleanup-delete'),
          onPressed: canDelete ? _confirmAndDelete : null,
          style: FilledButton.styleFrom(backgroundColor: AppPalette.danger),
          icon: _busy
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.delete_outline, size: 18),
          label: Text(_busy ? '正在检查或清理…' : '清除所选'),
        ),
      ],
    );
  }
}

class _EntryTile extends StatelessWidget {
  const _EntryTile({
    super.key,
    required this.entry,
    required this.selected,
    required this.enabled,
    required this.onChanged,
  });

  final ModelCleanupEntry entry;
  final bool selected;
  final bool enabled;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final String detail = switch (entry.state) {
      ModelCleanupEntryState.absent => '没有这个目录，未创建它',
      ModelCleanupEntryState.empty => '目录中没有模型文件',
      ModelCleanupEntryState.present =>
        '${entry.fileCount} 个文件 · ${entry.sizeLabel}；包括实际存在的嵌套文件和 .part',
      ModelCleanupEntryState.blocked => '有阻断项，不能清理',
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (entry.selectable)
            Checkbox(
              key: ValueKey<String>('model-cleanup-select-${entry.kind.name}'),
              value: selected,
              onChanged: enabled
                  ? (bool? value) => onChanged(value ?? false)
                  : null,
            )
          else
            const Padding(
              padding: EdgeInsets.all(12),
              child: Icon(Icons.folder_off_outlined, size: 20),
            ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(entry.kind.label, style: AppType.bodySmall),
                Text(
                  detail,
                  style: AppType.caption.copyWith(color: AppPalette.text2),
                ),
                Text(entry.path ?? '无法定位这类模型的目录', style: AppType.caption),
                for (final String problem in entry.problems)
                  Text(
                    problem,
                    style: AppType.caption.copyWith(color: AppPalette.danger),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ReportView extends StatelessWidget {
  const _ReportView({required this.report});

  final ModelCleanupReport report;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('model-cleanup-report'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppPalette.surfaceAlt,
        border: Border.all(
          color: report.completelyRemoved
              ? AppPalette.primary
              : AppPalette.danger,
        ),
        borderRadius: BorderRadius.circular(AppRadii.m),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            report.completelyRemoved
                ? '所选模型目录已全部移除，并已重新检查。'
                : '清理未完成，没有把它算作成功。',
            style: AppType.subtitle.copyWith(
              color: report.completelyRemoved
                  ? AppPalette.primary
                  : AppPalette.danger,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '逐项核实已消失 ${report.deletedFileCount} 个文件，'
            '按删除前实测大小合计 ${report.deletedSizeLabel}。未核实暂不宣称完成；'
            '如有残余，可点右上角重新检查后再决定。',
            style: AppType.caption,
          ),
          for (final ModelCleanupResultEntry entry
              in report.entries) ...<Widget>[
            const SizedBox(height: 10),
            Text(entry.kind.label, style: AppType.bodySmall),
            Text(entry.path ?? '目录定位失败', style: AppType.caption),
            Text(
              entry.fullyRemoved ? '复核：目录及文件均已不存在' : '复核：仍有内容、阻断项或证据不足',
              style: AppType.caption.copyWith(
                color: entry.fullyRemoved
                    ? AppPalette.primary
                    : AppPalette.danger,
              ),
            ),
            for (final String problem in entry.problems)
              Text(
                problem,
                style: AppType.caption.copyWith(color: AppPalette.danger),
              ),
            for (final String path in entry.remainingPaths)
              SelectableText('保留路径：$path', style: AppType.caption),
          ],
          for (final String problem in report.problems)
            Text(
              problem,
              style: AppType.caption.copyWith(color: AppPalette.danger),
            ),
        ],
      ),
    );
  }
}
