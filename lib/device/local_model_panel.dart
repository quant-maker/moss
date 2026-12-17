import 'package:flutter/material.dart';

import '../ui/tokens.dart';
import 'local_llm_models.dart';

/// Facts about one local draft, never a declaration that online inference occurred.
class LocalModelPanel extends StatelessWidget {
  const LocalModelPanel({
    super.key,
    required this.inspection,
    required this.libraryStatus,
    required this.downloading,
    required this.onDownload,
    this.progress,
  });

  final LocalLlmInspection? inspection;
  final String libraryStatus;
  final bool downloading;
  final VoidCallback? onDownload;
  final LocalLlmPreparationProgress? progress;

  bool get _libraryOk => libraryStatus == 'MNN 与 llm 原生库可以加载';

  @override
  Widget build(BuildContext context) {
    final LocalLlmInspection? model = inspection;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: AppSpacing.s),
      padding: const EdgeInsets.all(AppSpacing.s),
      decoration: BoxDecoration(
        color: AppPalette.surface,
        borderRadius: BorderRadius.circular(AppRadii.s),
        border: Border.all(color: AppPalette.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.offline_bolt_outlined, size: 17, color: AppPalette.primary),
              const SizedBox(width: AppSpacing.s),
              Expanded(
                child: Text(
                  '本机起草 · 只处理文字，不处理图片内容',
                  style: AppType.caption.copyWith(color: AppPalette.text2),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.s),
          if (model == null)
            Text('正在检查本机模型与原生库…', key: const ValueKey('local-model-loading'))
          else if (!model.supported)
            Text(model.supportReason, key: const ValueKey('local-model-unsupported'))
          else ...[
            Text(
              '${model.model.displayName} · ${model.model.quantization}',
              key: const ValueKey('local-model-name'),
              style: AppType.caption.copyWith(color: AppPalette.text2),
            ),
            if (!model.ready) ...[
              const SizedBox(height: AppSpacing.s),
              Text(
                '还要准备约 ${model.requiredSizeLabel}。已完整保留 ${model.presentSizeLabel}，不会重复下载这些完整文件。',
                style: AppType.caption.copyWith(color: AppPalette.text2),
              ),
              const SizedBox(height: AppSpacing.s),
              if (model.problems.isNotEmpty)
                Text(
                  model.problems.last,
                  style: AppType.caption.copyWith(color: AppPalette.danger),
                ),
              const SizedBox(height: AppSpacing.s),
              OutlinedButton.icon(
                key: const ValueKey('local-model-download'),
                onPressed: downloading ? null : onDownload,
                icon: const Icon(Icons.download_outlined, size: 17),
                label: const Text('下载或补齐本机模型'),
              ),
            ] else
              Text(
                '文件已齐备 ${model.presentSizeLabel}\n${_libraryOk ? '原生库也可以加载' : '原生库还没有准备好'}',
                key: const ValueKey('local-model-ready'),
                style: AppType.caption.copyWith(
                  color: _libraryOk ? AppPalette.primary : AppPalette.text2,
                ),
              ),
          ],
          if (libraryStatus.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              libraryStatus,
              key: const ValueKey('local-library-status'),
              style: AppType.caption.copyWith(
                color: _libraryOk ? AppPalette.text3 : AppPalette.danger,
              ),
            ),
          ],
          if (progress != null && downloading) ...[
            const SizedBox(height: AppSpacing.s),
            LinearProgressIndicator(
              key: const ValueKey('local-model-progress'),
              value: progress!.fraction <= 0 ? null : progress!.fraction,
            ),
            const SizedBox(height: 4),
            Text(
              '${progress!.fileName ?? '本机模型'} · '
              '${(progress!.completedBytes / 1000000).toStringAsFixed(1)} / '
              '${(progress!.totalBytes / 1000000).toStringAsFixed(1)} MB'
              '${progress!.source == null ? '' : ' · ${progress!.source!.host}'}',
              style: AppType.caption.copyWith(color: AppPalette.text3),
            ),
          ],
        ],
      ),
    );
  }
}
