import 'package:flutter/material.dart';

import '../services/try_on_service.dart';
import 'content_width.dart';

/// The bar at the bottom of the main screen. It is always visible, so on a
/// small phone neither the button nor the progress is ever scrolled away.
class GenerateBar extends StatelessWidget {
  const GenerateBar({
    super.key,
    required this.hint,
    required this.progress,
    required this.onGenerate,
    required this.onCancel,
  });

  /// What is still missing before generating, if anything.
  final String? hint;

  /// Set while an attempt is running.
  final TryOnProgress? progress;
  final VoidCallback? onGenerate;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final progress = this.progress;
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainer,
      child: SafeArea(
        top: false,
        child: ContentWidth(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: progress == null
                ? _idle(context)
                : _Running(progress: progress, onCancel: onCancel),
          ),
        ),
      ),
    );
  }

  Widget _idle(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (hint case final hint?) ...[
          Text(
            hint,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
        ],
        FilledButton(onPressed: onGenerate, child: const Text('Generate')),
      ],
    );
  }
}

class _Running extends StatelessWidget {
  const _Running({required this.progress, required this.onCancel});

  final TryOnProgress progress;
  final VoidCallback onCancel;

  static (String, String?) _describe(TryOnProgress progress) {
    switch (progress.stage) {
      case TryOnStage.checking:
        return ('Checking the connection', null);
      case TryOnStage.uploading:
        return ('Uploading photos', null);
      case TryOnStage.queued:
        final ahead = progress.ahead ?? 0;
        if (ahead == 0) return ('Waiting for a free GPU', null);
        final minutes = ((progress.wait?.inSeconds ?? 0) / 60).ceil();
        return (
          'In the queue',
          '$ahead ahead of you.'
              '${minutes > 0 ? ' About $minutes min to go.' : ''}',
        );
      case TryOnStage.generating:
        return (
          'Creating your image',
          'This can take a minute or more. Keep the app open.',
        );
      case TryOnStage.downloading:
        return ('Downloading the result', null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (title, detail) = _describe(progress);
    final step = progress.stage.index + 1;
    final text = Semantics(
      liveRegion: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: theme.textTheme.titleMedium),
          Text(
            detail ?? 'Step $step of ${TryOnStage.values.length}',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
    final cancel = OutlinedButton(
      onPressed: onCancel,
      child: const Text('Cancel'),
    );
    // With large text there is no room for the button next to the message.
    final sideBySide = MediaQuery.textScalerOf(context).scale(10) <= 13;

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.5,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LinearProgressIndicator(borderRadius: BorderRadius.circular(2)),
          const SizedBox(height: 12),
          if (sideBySide)
            Row(
              children: [
                Expanded(child: text),
                const SizedBox(width: 12),
                cancel,
              ],
            )
          else ...[
            Flexible(child: SingleChildScrollView(child: text)),
            const SizedBox(height: 8),
            cancel,
          ],
        ],
      ),
    );
  }
}
