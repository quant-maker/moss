import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ui/tokens.dart';
import 'local_llm_models.dart';
import 'soul_context_models.dart';
import 'soul_draft_composer.dart';
import 'soul_draft_context.dart';

typedef SoulLocalDraftGenerator =
    Future<String> Function(SoulDraftContext context, String instruction);

typedef SoulLocalModelPreparation =
    Future<LocalLlmInspection> Function({LocalLlmProgressCallback? onProgress});

Future<String> defaultSoulLocalDraftGenerator(
  SoulDraftContext context,
  String instruction,
) => composeLocalSoulDraft(context, instruction: instruction);

/// Owner-driven drafting from one explicitly selected visible fragment.
///
/// The panel has no send action, accessibility gesture, contact lookup or online
/// fallback. Model preparation is also only started by its explicit button.
class SoulDraftPanel extends StatefulWidget {
  const SoulDraftPanel({
    super.key,
    required this.snapshot,
    required this.isArchivedOwnerSaved,
    this.clearRevision = 0,
    this.interactionEnabled = true,
    this.generate = defaultSoulLocalDraftGenerator,
    this.prepareLocal = LocalLlmModels.ensure,
  });

  final SoulContextSnapshot? snapshot;

  /// Distinguishes owner-saved evidence from a currently readable capture.
  final bool isArchivedOwnerSaved;

  /// Increment only for the page's explicit whole-fragment clear action.
  final int clearRevision;

  /// The parent capture/gateway operation must not be bypassed by local work.
  final bool interactionEnabled;

  final SoulLocalDraftGenerator generate;
  final SoulLocalModelPreparation prepareLocal;

  @override
  State<SoulDraftPanel> createState() => _SoulDraftPanelState();
}

class _SoulDraftPanelState extends State<SoulDraftPanel> {
  final TextEditingController _instruction = TextEditingController();
  final TextEditingController _draft = TextEditingController();

  int? _counterpartIndex;
  int? _ownerStyleExampleIndex;
  final Set<int> _additionalCounterpartIndices = <int>{};
  int _generationSerial = 0;
  bool _generating = false;
  bool _useCurrentDraft = false;
  bool _draftStale = false;
  String _error = '';
  String _notice = '';

  bool _localBusy = false;
  LocalLlmInspection? _localInspection;
  LocalLlmPreparationProgress? _localProgress;

  @override
  void didUpdateWidget(covariant SoulDraftPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.clearRevision != oldWidget.clearRevision) {
      _clearExplicitlyRemovedFragment();
      return;
    }
    final String before = _sourceIdentity(
      oldWidget.snapshot,
      oldWidget.isArchivedOwnerSaved,
    );
    final String after = _sourceIdentity(
      widget.snapshot,
      widget.isArchivedOwnerSaved,
    );
    if (before != after) _sourceChanged();
  }

  @override
  void dispose() {
    _generationSerial++;
    _instruction.dispose();
    _draft.dispose();
    super.dispose();
  }

  /// capturedAt is deliberately absent: it is a read timestamp, not a frame or
  /// message identity. A JSON round trip that only updates that timestamp keeps
  /// the same selected nodes. Any real session/node/source metadata change does
  /// not inherit the old roles.
  static String _sourceIdentity(
    SoulContextSnapshot? snapshot,
    bool isArchivedOwnerSaved,
  ) {
    if (snapshot == null) return 'no-visible-fragment';
    return jsonEncode(<String, Object?>{
      'archive': isArchivedOwnerSaved,
      'source': snapshot.source,
      'sourceVersion': snapshot.sourceVersion,
      'expectedSession': snapshot.expectedSession,
      'ok': snapshot.ok,
      'granted': snapshot.granted,
      'capturing': snapshot.capturing,
      'active': snapshot.active,
      'error': snapshot.error,
      'truncated': snapshot.truncated,
      'nodes': <Map<String, Object?>>[
        for (final SoulVisibleNode node in snapshot.nodes) node.toMap(),
      ],
    });
  }

  String get _identity =>
      _sourceIdentity(widget.snapshot, widget.isArchivedOwnerSaved);

  bool get _sourceUsable {
    final SoulContextSnapshot? snapshot = widget.snapshot;
    if (snapshot == null) return false;
    return widget.isArchivedOwnerSaved || snapshot.isReadable;
  }

  List<int> get _textCandidateIndices {
    final List<SoulVisibleNode> nodes =
        widget.snapshot?.nodes ?? const <SoulVisibleNode>[];
    return <int>[
      for (var index = 0; index < nodes.length; index++)
        if (nodes[index].kind == SoulVisibleNode.kindText &&
            nodes[index].text.isNotEmpty)
          index,
    ];
  }

  bool get _canGenerate =>
      widget.interactionEnabled &&
      !_localBusy &&
      !_generating &&
      _sourceUsable &&
      _counterpartIndex != null &&
      _textCandidateIndices.contains(_counterpartIndex);

  void _clearExplicitlyRemovedFragment() {
    _generationSerial++;
    _counterpartIndex = null;
    _additionalCounterpartIndices.clear();
    _ownerStyleExampleIndex = null;
    _generating = false;
    _useCurrentDraft = false;
    _instruction.clear();
    _draft.clear();
    _draftStale = false;
    _error = '';
    _notice = '这段 SOUL 的本地界面草稿与角色选择也已清掉。';
  }

  void _sourceChanged() {
    _generationSerial++;
    _counterpartIndex = null;
    _additionalCounterpartIndices.clear();
    _ownerStyleExampleIndex = null;
    _generating = false;
    _useCurrentDraft = false;
    _draftStale = _draft.text.isNotEmpty;
    _error = '';
    _notice = _draftStale
        ? '可见片段或会话已变化，旧角色已取消。原草稿只作为本地旧编辑保留，不是当前片段的新生成结果。'
        : '可见片段或会话已变化，请重新明确选择对方原话。';
  }

  void _selectionChanged() {
    _generationSerial++;
    _generating = false;
    _useCurrentDraft = false;
    _draftStale = _draft.text.isNotEmpty;
    _error = '';
    _notice = _draftStale ? '角色选择已变化；原草稿保留为本地旧编辑，未发送。' : '';
  }

  Future<void> _chooseStatement({required bool counterpart}) async {
    if (!widget.interactionEnabled || !_sourceUsable) return;
    final List<int> candidates = _textCandidateIndices;
    if (candidates.isEmpty) return;
    final String openingIdentity = _identity;
    final int? selected = await showModalBottomSheet<int>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 420),
          child: ListView(
            shrinkWrap: true,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.all(AppSpacing.m),
                child: Text(
                  counterpart ? '由主人选择对方原话' : '由主人选择本人风格例句',
                  style: AppType.subtitle,
                ),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: AppSpacing.m),
                child: Text(
                  '这是主人对所选文字的角色断言，不是 SOUL 或系统确认了说话人。'
                  '仅列出非空文字节点，不猜姓名、位置、控件或附件。',
                  style: AppType.caption,
                ),
              ),
              const SizedBox(height: AppSpacing.s),
              for (final int index in candidates)
                ListTile(
                  key: ValueKey<String>(
                    'soul-${counterpart ? 'counterpart' : 'style'}-candidate-$index',
                  ),
                  title: Text(widget.snapshot!.nodes[index].text),
                  subtitle: Text('原可见节点 index $index'),
                  onTap: () => Navigator.of(sheetContext).pop(index),
                ),
            ],
          ),
        ),
      ),
    );
    if (selected == null || !mounted || openingIdentity != _identity) return;
    if (!_textCandidateIndices.contains(selected)) return;
    if (_additionalCounterpartIndices.contains(selected)) {
      setState(() => _error = '同一节点已经在额外原话中，请先清除或另选。');
      return;
    }
    if (counterpart
        ? _ownerStyleExampleIndex == selected
        : _counterpartIndex == selected) {
      setState(() {
        _error = '同一节点不能同时作为对方原话和本人风格例句；请先清除或另选一个节点。';
      });
      return;
    }
    _selectionChanged();
    setState(() {
      if (counterpart) {
        _counterpartIndex = selected;
      } else {
        _ownerStyleExampleIndex = selected;
      }
    });
  }

  Future<void> _chooseRelatedStatements() async {
    if (!widget.interactionEnabled || !_sourceUsable) return;
    if (_counterpartIndex == null) {
      setState(() => _error = '请先选定要回应的主原话，再添加相关原话。');
      return;
    }
    final List<int> candidates = <int>[
      for (final int index in _textCandidateIndices)
        if (index != _counterpartIndex && index != _ownerStyleExampleIndex)
          index,
    ];
    if (candidates.isEmpty) {
      setState(() => _notice = '没有可供额外选择的相关原话。');
      return;
    }

    final Set<int> selected = Set<int>.of(_additionalCounterpartIndices);
    final String openingIdentity = _identity;
    final List<int>? chosen = (await showModalBottomSheet<Set<int>>(
      context: context,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) => SafeArea(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 430),
            child: ListView(
              shrinkWrap: true,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.all(AppSpacing.m),
                  child: Text('同一片段中额外带上哪些原话？', style: AppType.subtitle),
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: AppSpacing.m),
                  child: Text(
                    '你明确选择的文字才会进入本机起草。节点顺序不等于已核实的聊天时间线，未选节点不会自动补入。',
                    style: AppType.caption,
                  ),
                ),
                for (final int index in candidates)
                  Builder(
                    builder: (context) {
                      final bool roleConflict =
                          index == _counterpartIndex ||
                          index == _ownerStyleExampleIndex;
                      final bool atLimit =
                          !selected.contains(index) && selected.length >= 8;
                      return CheckboxListTile(
                        key: ValueKey<String>('soul-related-candidate-$index'),
                        value: selected.contains(index),
                        enabled: !roleConflict && !atLimit,
                        controlAffinity: ListTileControlAffinity.leading,
                        title: Text(widget.snapshot!.nodes[index].text),
                        subtitle: Text(
                          roleConflict ? '已在主原话或风格例句中选择' : '可见节点 index $index',
                        ),
                        onChanged: (bool? checked) {
                          setSheetState(() {
                            if (checked == true) {
                              selected.add(index);
                            } else {
                              selected.remove(index);
                            }
                          });
                        },
                      );
                    },
                  ),
                Padding(
                  padding: const EdgeInsets.all(AppSpacing.m),
                  child: Text(
                    '已选 ${selected.length} / 8 段；这段由主人选择，不是全量读取。',
                    style: AppType.caption,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.m,
                    0,
                    AppSpacing.m,
                    AppSpacing.m,
                  ),
                  child: FilledButton(
                    key: const ValueKey<String>('soul-related-confirm'),
                    onPressed: () =>
                        Navigator.of(sheetContext).pop(Set<int>.from(selected)),
                    child: const Text('连同这些原话一起起草'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ))?.toList(growable: false);

    if (chosen == null || !mounted || openingIdentity != _identity) return;
    if (chosen.length > SoulDraftContext.maxAdditionalCounterpartStatements ||
        chosen.any(
          (index) =>
              !_textCandidateIndices.contains(index) ||
              index == _counterpartIndex ||
              index == _ownerStyleExampleIndex,
        )) {
      setState(() => _error = '额外原话的选择已失效或发生冲突，请重新明确选择。');
      return;
    }
    _selectionChanged();
    setState(() {
      _additionalCounterpartIndices
        ..clear()
        ..addAll(chosen);
    });
  }

  void _clearRelatedStatements() {
    if (_additionalCounterpartIndices.isEmpty) return;
    _selectionChanged();
    setState(_additionalCounterpartIndices.clear);
  }

  void _clearSelections() {
    _selectionChanged();
    setState(() {
      _counterpartIndex = null;
      _additionalCounterpartIndices.clear();
      _ownerStyleExampleIndex = null;
    });
  }

  void _clearOwnerStyle() {
    if (_ownerStyleExampleIndex == null) return;
    _selectionChanged();
    setState(() => _ownerStyleExampleIndex = null);
  }

  Future<bool> _confirmReplacingDraft() async {
    if (_draft.text.isEmpty) return true;
    return await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            key: const ValueKey<String>('soul-replace-draft-dialog'),
            title: const Text('替换现有草稿？'),
            content: const Text('下方已有文字，可能包含你的手改。只有确认后，新结果才会替换它。'),
            actions: <Widget>[
              TextButton(
                key: const ValueKey<String>('soul-replace-draft-cancel'),
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('保留现有草稿'),
              ),
              FilledButton(
                key: const ValueKey<String>('soul-replace-draft-confirm'),
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('替换草稿'),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _generate() async {
    if (!_canGenerate) return;
    if (!await _confirmReplacingDraft() || !mounted || !_canGenerate) return;

    final SoulContextSnapshot snapshot = widget.snapshot!;
    SoulDraftContext context;
    try {
      context = SoulDraftContext.fromSnapshot(
        snapshot,
        counterpartIndex: _counterpartIndex,
        additionalCounterpartIndices: _additionalCounterpartIndices.toList(
          growable: false,
        ),
        ownerStyleExampleIndex: _ownerStyleExampleIndex,
        useCurrentDraft: _useCurrentDraft && _draft.text.trim().isNotEmpty,
        localDraftBeforeEdit: _useCurrentDraft && _draft.text.trim().isNotEmpty
            ? _draft.text
            : null,
        isArchivedOwnerSaved: widget.isArchivedOwnerSaved,
      );
    } catch (error) {
      setState(() => _error = '$error');
      return;
    }

    final int serial = ++_generationSerial;
    final String identity = _identity;
    final String instruction = _instruction.text;
    setState(() {
      _generating = true;
      _error = '';
      _notice = '';
    });
    try {
      final String generated = await widget.generate(context, instruction);
      if (!mounted || serial != _generationSerial || identity != _identity) {
        return;
      }
      if (generated.isEmpty) throw StateError('本机模型没有返回可用草稿。');
      setState(() {
        _draft.text = generated;
        _useCurrentDraft = false;
        _draftStale = false;
        _notice = '起草结果已填入，可继续编辑；已复制或已发送都不是这里的默认动作。';
      });
    } catch (error) {
      if (mounted && serial == _generationSerial && identity == _identity) {
        setState(() {
          _error = '$error';
          _notice = '';
        });
      }
    } finally {
      if (mounted && serial == _generationSerial) {
        setState(() => _generating = false);
      }
    }
  }

  Future<void> _prepareModel() async {
    if (_localBusy || _generating || !widget.interactionEnabled) return;
    setState(() {
      _localBusy = true;
      _localProgress = null;
      _error = '';
    });
    try {
      final LocalLlmInspection inspection = await widget.prepareLocal(
        onProgress: _modelPreparationProgress,
      );
      if (!mounted) return;
      setState(() => _localInspection = inspection);
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) {
        setState(() {
          _localBusy = false;
          _localProgress = null;
        });
      }
    }
  }

  void _modelPreparationProgress(LocalLlmPreparationProgress progress) {
    if (mounted) setState(() => _localProgress = progress);
  }

  Future<void> _copyDraft() async {
    if (_draft.text.trim().isEmpty) return;
    try {
      await Clipboard.setData(ClipboardData(text: _draft.text));
      if (mounted) {
        setState(() {
          _notice = '已复制，没有发送。请由你手动回到 SOUL 核对收件人与内容。';
          _error = '';
        });
      }
    } catch (error) {
      if (mounted) setState(() => _error = '草稿复制失败：$error');
    }
  }

  String get _modelStatus {
    final LocalLlmInspection? inspection = _localInspection;
    if (_localBusy) return '正在按主人这次点击检查或补齐本机 Qwen 文字模型…';
    if (inspection == null) return '尚未检查本机模型；不会在打开面板时自动下载。';
    if (!inspection.supported) return inspection.supportReason;
    if (!inspection.ready) {
      return '${inspection.model.displayName} 尚未齐备；不会改用在线模型。';
    }
    return '${inspection.model.displayName} 文件已齐备；这不代表真实 native 生成已经验证。';
  }

  Widget _selectionPreview({
    required int? index,
    required String label,
    required String previewKey,
  }) {
    if (index == null || !_textCandidateIndices.contains(index)) {
      return Text(label == '对方原话' ? '尚未选择对方原话' : '未选择本人风格例句（可选）');
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          '$label · 主人指定的 owner_assertion（不是 SOUL 身份确认）',
          style: AppType.caption.copyWith(color: AppPalette.primary),
        ),
        const SizedBox(height: AppSpacing.xs),
        SelectableText(
          widget.snapshot!.nodes[index].text,
          key: ValueKey<String>(previewKey),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final List<int> candidates = _textCandidateIndices;
    final bool hasSelection =
        _counterpartIndex != null ||
        _ownerStyleExampleIndex != null ||
        _additionalCounterpartIndices.isNotEmpty;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: AppSpacing.m),
      padding: const EdgeInsets.all(AppSpacing.m),
      decoration: BoxDecoration(
        color: AppPalette.surfaceAlt,
        borderRadius: BorderRadius.circular(AppRadii.m),
        border: Border.all(color: AppPalette.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text('可见片段 → 本机 Qwen → 可编辑草稿', style: AppType.subtitle),
          const SizedBox(height: AppSpacing.xs),
          Text(
            widget.snapshot == null
                ? '当前没有可用于起草的可见片段。'
                : widget.isArchivedOwnerSaved
                ? '使用主人保存的旧读取，不冒充当前 SOUL 状态。'
                : '只使用当前可见文字片段，不是完整 SOUL 历史。',
            style: AppType.caption.copyWith(color: AppPalette.text2),
          ),
          const SizedBox(height: AppSpacing.s),
          if (!_sourceUsable)
            Text(
              '没有有效来源时不能起草；已有文字只会作为明确标旧的本地编辑保留。',
              style: AppType.caption.copyWith(color: AppPalette.text2),
            )
          else if (candidates.isEmpty)
            Text(
              '找不到可作为原话的非空文字节点；UI 控件和附件提示不会成为候选。',
              key: const ValueKey<String>('soul-no-text-candidates'),
              style: AppType.caption.copyWith(color: AppPalette.text2),
            )
          else ...<Widget>[
            Wrap(
              spacing: AppSpacing.s,
              runSpacing: AppSpacing.s,
              children: <Widget>[
                OutlinedButton(
                  key: const ValueKey<String>('soul-choose-counterpart'),
                  onPressed: widget.interactionEnabled
                      ? () => _chooseStatement(counterpart: true)
                      : null,
                  child: const Text('选择对方原话'),
                ),
                OutlinedButton(
                  key: const ValueKey<String>('soul-choose-style'),
                  onPressed: widget.interactionEnabled
                      ? () => _chooseStatement(counterpart: false)
                      : null,
                  child: const Text('选择本人风格例句（可选）'),
                ),
                if (_counterpartIndex != null && candidates.isNotEmpty)
                  OutlinedButton(
                    key: const ValueKey<String>('soul-choose-related'),
                    onPressed: widget.interactionEnabled && !_generating
                        ? _chooseRelatedStatements
                        : null,
                    child: const Text('添加相关原话（可多选）'),
                  ),
                if (hasSelection)
                  TextButton(
                    key: const ValueKey<String>('soul-selection-clear'),
                    onPressed: _clearSelections,
                    child: const Text('清除角色选择'),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.s),
            _selectionPreview(
              index: _counterpartIndex,
              label: '对方原话',
              previewKey: 'soul-counterpart-preview',
            ),
            const SizedBox(height: AppSpacing.s),
            _selectionPreview(
              index: _ownerStyleExampleIndex,
              label: '本人风格例句',
              previewKey: 'soul-owner-style-preview',
            ),
            if (_additionalCounterpartIndices.isNotEmpty) ...<Widget>[
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.s),
                child: Text(
                  '已附 ${_additionalCounterpartIndices.length} 段相关原话；这不代表完整聊天历史。',
                  key: const ValueKey<String>('soul-related-summary'),
                  style: AppType.caption,
                ),
              ),
              for (final int index
                  in _additionalCounterpartIndices.toList()..sort())
                _selectionPreview(
                  index: index,
                  label: '附加原话',
                  previewKey: 'soul-related-preview-$index',
                ),
              TextButton(
                key: const ValueKey<String>('soul-related-clear'),
                onPressed: _clearRelatedStatements,
                child: const Text('清除附加原话'),
              ),
            ],
            if (_ownerStyleExampleIndex != null)
              TextButton(
                key: const ValueKey<String>('soul-owner-style-clear'),
                onPressed: _clearOwnerStyle,
                child: const Text('取消本人风格例句'),
              ),
          ],
          const SizedBox(height: AppSpacing.s),
          TextField(
            key: const ValueKey<String>('soul-draft-instruction'),
            controller: _instruction,
            enabled: widget.interactionEnabled && !_generating,
            maxLength: 1000,
            decoration: const InputDecoration(
              labelText: '你的起草要求',
              hintText: '由你输入；不会塞入网上材料或其它 App 内容',
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          Wrap(
            spacing: AppSpacing.s,
            runSpacing: AppSpacing.s,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              FilledButton(
                key: const ValueKey<String>('soul-generate'),
                onPressed: _canGenerate ? _generate : null,
                child: Text(_generating ? '本机起草中…' : '起草'),
              ),
              OutlinedButton(
                key: const ValueKey<String>('soul-model-prepare'),
                onPressed:
                    _localBusy || _generating || !widget.interactionEnabled
                    ? null
                    : _prepareModel,
                child: const Text('检查/下载本机模型'),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.s),
          Text(
            _modelStatus,
            key: const ValueKey<String>('soul-model-status'),
            style: AppType.caption.copyWith(color: AppPalette.text2),
          ),
          if (_localProgress != null && _localBusy) ...<Widget>[
            const SizedBox(height: AppSpacing.s),
            LinearProgressIndicator(
              value: _localProgress!.fraction <= 0
                  ? null
                  : _localProgress!.fraction,
            ),
          ],
          const SizedBox(height: AppSpacing.s),
          TextField(
            key: const ValueKey<String>('soul-draft-editor'),
            controller: _draft,
            enabled: widget.interactionEnabled && !_generating,
            minLines: 3,
            maxLines: 8,
            maxLength: 4000,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: '可编辑草稿（只属于本地编辑，不自动发送）',
              hintText: '生成后可以改；已有文字时，再起草会先确认',
            ),
          ),
          if (_draft.text.trim().isNotEmpty)
            CheckboxListTile(
              key: const ValueKey<String>('soul-use-current-draft'),
              value: _useCurrentDraft,
              enabled:
                  widget.interactionEnabled &&
                  !_generating &&
                  _sourceUsable &&
                  _counterpartIndex != null,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text('用当前草稿继续修改'),
              subtitle: const Text('这只是本机编辑材料，不是对方原话，也不表示已经发出或对方已经收到。'),
              onChanged: (bool? checked) {
                if (checked == null) return;
                _selectionChanged();
                setState(() => _useCurrentDraft = checked);
              },
            ),
          if (_draftStale && _draft.text.isNotEmpty)
            Text(
              '已过期：这是旧来源/旧角色选择留下的本地编辑，不能当作当前片段的新生成结果。',
              key: const ValueKey<String>('soul-draft-stale'),
              style: AppType.caption.copyWith(color: AppPalette.warm),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              key: const ValueKey<String>('soul-copy-draft'),
              onPressed: _draft.text.trim().isEmpty ? null : _copyDraft,
              icon: const Icon(Icons.copy_outlined),
              label: const Text('复制草稿（不发送）'),
            ),
          ),
          if (_notice.isNotEmpty) ...<Widget>[
            const SizedBox(height: AppSpacing.s),
            Text(
              _notice,
              key: const ValueKey<String>('soul-draft-notice'),
              style: AppType.caption.copyWith(color: AppPalette.primary),
            ),
          ],
          if (_error.isNotEmpty) ...<Widget>[
            const SizedBox(height: AppSpacing.s),
            Text(
              _error,
              key: const ValueKey<String>('soul-draft-error'),
              style: AppType.caption.copyWith(color: AppPalette.danger),
            ),
          ],
        ],
      ),
    );
  }
}
