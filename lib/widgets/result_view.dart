import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../services/image_exporter.dart';
import 'before_after.dart';

enum _Export { save, share }

/// A result with its before/after slider, "Save" and "Share".
class ResultView extends StatefulWidget {
  const ResultView({
    super.key,
    required this.before,
    required this.after,
    required this.readResult,
    required this.exporter,
  });

  final ImageProvider before;
  final ImageProvider after;

  /// Provides the full result when it is saved or shared.
  final Future<Uint8List> Function() readResult;
  final ImageExporter exporter;

  @override
  State<ResultView> createState() => _ResultViewState();
}

class _ResultViewState extends State<ResultView> {
  final _shareKey = GlobalKey();
  _Export? _running;

  Future<void> _export(
    _Export kind,
    Future<void> Function(Uint8List image) action, {
    String? done,
  }) async {
    setState(() => _running = kind);
    String? message;
    try {
      await action(await widget.readResult());
      message = done;
    } on ExportException catch (e) {
      message = e.message;
    } on Exception {
      message = 'That did not work. Try again.';
    }
    if (!mounted) return;
    setState(() => _running = null);
    if (message != null) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _save() => _export(
    _Export.save,
    widget.exporter.saveToGallery,
    done: 'Saved to your gallery',
  );

  Future<void> _share() {
    final box = _shareKey.currentContext?.findRenderObject() as RenderBox?;
    final origin = box == null
        ? null
        : box.localToGlobal(Offset.zero) & box.size;
    return _export(
      _Export.share,
      (image) => widget.exporter.share(image, origin: origin),
    );
  }

  Widget _icon(_Export kind, IconData icon) => _running == kind
      ? const SizedBox.square(
          dimension: 18,
          child: CircularProgressIndicator(strokeWidth: 2),
        )
      : Icon(icon);

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      BeforeAfter(before: widget.before, after: widget.after),
      const SizedBox(height: 8),
      Text(
        'AI-generated. The real fit may differ.',
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
      const SizedBox(height: 12),
      Row(
        children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: _running != null ? null : _save,
              icon: _icon(_Export.save, Icons.download),
              label: const Text('Save'),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: OutlinedButton.icon(
              key: _shareKey,
              onPressed: _running != null ? null : _share,
              icon: _icon(_Export.share, Icons.share_outlined),
              label: const Text('Share'),
            ),
          ),
        ],
      ),
    ],
  );
}
