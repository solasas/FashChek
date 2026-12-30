import 'package:flutter/material.dart';

import '../services/history_store.dart';
import '../services/image_exporter.dart';
import '../widgets/content_width.dart';
import '../widgets/empty_state.dart';
import '../widgets/result_view.dart';

class HistoryScreen extends StatefulWidget {
  const HistoryScreen({
    super.key,
    required this.history,
    required this.exporter,
  });

  final HistoryStore history;
  final ImageExporter exporter;

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  List<HistoryEntry>? _entries; // null while loading
  var _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    List<HistoryEntry> entries;
    var failed = false;
    try {
      entries = await widget.history.list();
    } on Exception {
      entries = const [];
      failed = true;
    }
    if (!mounted) return;
    setState(() {
      _entries = entries;
      _failed = failed;
    });
  }

  Future<void> _deleteAll() async {
    if (!await _confirmDelete(
      context,
      title: 'Delete all history?',
      message:
          'Every try-on in the history is deleted from this phone. This '
          'cannot be undone. Images you saved to your gallery stay there.',
      action: 'Delete all',
    )) {
      return;
    }
    try {
      await widget.history.deleteAll();
      await widget.exporter.clearSharedCopies();
    } on Exception {
      if (mounted) _say(context, 'Some items could not be deleted.');
    }
    await _load();
  }

  Future<void> _open(HistoryEntry entry) async {
    final deleted = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => _EntryScreen(
          entry: entry,
          history: widget.history,
          exporter: widget.exporter,
        ),
      ),
    );
    if (deleted == true) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final entries = _entries;
    return Scaffold(
      appBar: AppBar(
        title: const Text('History'),
        actions: [
          if (entries != null && entries.isNotEmpty)
            TextButton(onPressed: _deleteAll, child: const Text('Delete all')),
        ],
      ),
      body: SafeArea(
        child: switch (entries) {
          null => const Center(child: CircularProgressIndicator()),
          [] when _failed => EmptyState(
            icon: Icons.error_outline,
            title: 'The history could not be read',
            message: 'Your images may still be there.',
            action: FilledButton.tonal(
              onPressed: _load,
              child: const Text('Try again'),
            ),
          ),
          [] => EmptyState(
            icon: Icons.checkroom,
            title: 'Nothing here yet',
            message:
                'Your results are added here by themselves, only on this '
                'phone.',
            action: FilledButton.tonal(
              onPressed: () => Navigator.pop(context),
              child: const Text('Create an image'),
            ),
          ),
          _ => CustomScrollView(
            slivers: [
              const SliverPadding(
                padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
                sliver: SliverToBoxAdapter(
                  child: Text('Stored only on this phone.'),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.all(16),
                sliver: SliverGrid.builder(
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 200,
                    childAspectRatio: 0.62,
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 12,
                  ),
                  itemCount: entries.length,
                  itemBuilder: (context, i) => _EntryTile(
                    key: ValueKey(entries[i].id),
                    entry: entries[i],
                    onTap: () => _open(entries[i]),
                  ),
                ),
              ),
            ],
          ),
        },
      ),
    );
  }
}

class _EntryTile extends StatelessWidget {
  const _EntryTile({super.key, required this.entry, required this.onTap});

  final HistoryEntry entry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final title = _describe(context, entry);
    return Semantics(
      button: true,
      label: title,
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        // Makes the caption tappable too, not only the image.
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Material(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(16),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: onTap,
                  child: Ink.image(
                    // Decoded at tile size, so a long history uses little memory.
                    image: ResizeImage(FileImage(entry.result), width: 400),
                    fit: BoxFit.cover,
                    onImageError: (_, _) {},
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
          ],
        ),
      ),
    );
  }
}

class _EntryScreen extends StatelessWidget {
  const _EntryScreen({
    required this.entry,
    required this.history,
    required this.exporter,
  });

  final HistoryEntry entry;
  final HistoryStore history;
  final ImageExporter exporter;

  Future<void> _delete(BuildContext context) async {
    if (!await _confirmDelete(
      context,
      title: 'Delete this try-on?',
      message: 'It is deleted from this phone. This cannot be undone.',
      action: 'Delete',
    )) {
      return;
    }
    try {
      await history.delete(entry);
      if (context.mounted) Navigator.pop(context, true);
    } on Exception {
      if (context.mounted) _say(context, 'It could not be deleted.');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(entry.category.label),
      actions: [
        IconButton(
          tooltip: 'Delete',
          icon: const Icon(Icons.delete_outline),
          onPressed: () => _delete(context),
        ),
      ],
    ),
    body: SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: ContentWidth(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(_describe(context, entry)),
              const SizedBox(height: 8),
              ResultView(
                before: FileImage(entry.person),
                after: FileImage(entry.result),
                readResult: entry.result.readAsBytes,
                exporter: exporter,
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

String _describe(BuildContext context, HistoryEntry entry) {
  final format = MaterialLocalizations.of(context);
  final time = TimeOfDay.fromDateTime(entry.createdAt).format(context);
  return '${entry.category.label}, '
      '${format.formatMediumDate(entry.createdAt)}, $time';
}

void _say(BuildContext context, String message) => ScaffoldMessenger.of(
  context,
).showSnackBar(SnackBar(content: Text(message)));

Future<bool> _confirmDelete(
  BuildContext context, {
  required String title,
  required String message,
  required String action,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;
