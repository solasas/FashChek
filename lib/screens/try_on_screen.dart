import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../services/history_store.dart';
import '../services/image_exporter.dart';
import '../services/photo_cleaner.dart';
import '../services/settings_store.dart';
import '../services/temporary_photos.dart';
import '../services/try_on_service.dart';
import '../widgets/choice_row.dart';
import '../widgets/content_width.dart';
import '../widgets/generate_bar.dart';
import '../widgets/photo_tile.dart';
import '../widgets/result_view.dart';
import 'history_screen.dart';
import 'settings_screen.dart';

/// Returns a photo that is ready to upload, or null if the user cancelled.
typedef PickPhoto = Future<Uint8List?> Function(ImageSource source);

const _maxPhotoSide = 1536.0;

Future<Uint8List?> _pickWithImagePicker(ImageSource source) async {
  try {
    final file = await ImagePicker().pickImage(
      source: source,
      maxWidth: _maxPhotoSide,
      maxHeight: _maxPhotoSide,
      requestFullMetadata: false, // no photo library permission prompt
    );
    return file == null ? null : await cleanPhoto(await file.readAsBytes());
  } finally {
    await deletePickedCopies();
  }
}

enum _Slot { person, garment }

/// What went wrong and what the user can do about it.
typedef _Problem = ({
  String message,
  String retryLabel,
  VoidCallback retry,
  bool isError,
  bool offerSettings,
});

class TryOnScreen extends StatefulWidget {
  const TryOnScreen({
    super.key,
    required this.service,
    required this.settings,
    required this.history,
    required this.exporter,
    PickPhoto? pickPhoto,
  }) : pickPhoto = pickPhoto ?? _pickWithImagePicker;

  final TryOnService service;
  final SettingsStore settings;
  final HistoryStore history;
  final ImageExporter exporter;
  final PickPhoto pickPhoto;

  @override
  State<TryOnScreen> createState() => _TryOnScreenState();
}

class _TryOnScreenState extends State<TryOnScreen> {
  final _photos = <_Slot, Uint8List>{};
  final _resultKey = GlobalKey();
  final _scroll = ScrollController();
  _Slot? _loading; // the photo being prepared
  var _category = GarmentCategory.dress;
  var _photoType = GarmentPhotoType.wornBySomeone;
  var _busy = false;
  TryOnProgress? _progress;
  TryOnCancellation? _cancellation;
  Uint8List? _result;
  _Problem? _problem;

  @override
  void initState() {
    super.initState();
    if (!kIsWeb && Platform.isAndroid) _recoverLostPhoto();
  }

  @override
  void dispose() {
    _cancellation?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  void _fail(
    String message, {
    required VoidCallback retry,
    String retryLabel = 'Try again',
    bool isError = true,
    bool offerSettings = false,
  }) {
    if (!mounted) return;
    setState(
      () => _problem = (
        message: message,
        retryLabel: retryLabel,
        retry: retry,
        isError: isError,
        offerSettings: offerSettings,
      ),
    );
    // The message is at the top, which may be out of view on a small phone.
    if (_scroll.hasClients) {
      unawaited(
        _scroll.animateTo(
          0,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        ),
      );
    }
  }

  /// Android may close the app while the camera is open. The photo is then
  /// handed over on the next start, without saying which one it was.
  Future<void> _recoverLostPhoto() async {
    try {
      final Uint8List bytes;
      try {
        final file = (await ImagePicker().retrieveLostData()).file;
        if (file == null) return;
        bytes = await cleanPhoto(await file.readAsBytes());
      } finally {
        await deletePickedCopies();
      }
      if (!mounted) return;
      final slot = await showDialog<_Slot>(
        context: context,
        builder: (context) => SimpleDialog(
          title: const Text('Use your last photo as'),
          children: [
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, _Slot.person),
              child: const Text('Person photo'),
            ),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, _Slot.garment),
              child: const Text('Clothing photo'),
            ),
          ],
        ),
      );
      if (slot != null && mounted) _setPhoto(slot, bytes);
    } on Exception {
      // Nothing to recover; the user can pick the photo again.
    }
  }

  void _setPhoto(_Slot slot, Uint8List bytes) => setState(() {
    _photos[slot] = bytes;
    _result = null;
    _problem = null;
  });

  Future<void> _pick(_Slot slot) async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      isScrollControlled: true, // as tall as large text needs
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.photo_library_outlined),
                title: const Text('Choose from gallery'),
                onTap: () => Navigator.pop(context, ImageSource.gallery),
              ),
              ListTile(
                leading: const Icon(Icons.photo_camera_outlined),
                title: const Text('Take a photo'),
                onTap: () => Navigator.pop(context, ImageSource.camera),
              ),
            ],
          ),
        ),
      ),
    );
    if (source == null || !mounted) return;
    setState(() => _loading = slot);
    try {
      final bytes = await widget.pickPhoto(source);
      if (bytes != null && mounted) _setPhoto(slot, bytes);
    } on PlatformException catch (e) {
      final denied = e.code.contains('access');
      _fail(
        denied
            ? 'Access was denied. Allow it for FashChek in the system '
                  'settings.'
            : 'Could not get a photo from there.',
        retry: () => _pick(slot),
      );
    } on Exception {
      _fail(
        'That photo could not be read. It may be damaged or in an unsupported '
        'format.',
        retryLabel: 'Choose another photo',
        retry: () => _pick(slot),
      );
    } finally {
      if (mounted) setState(() => _loading = null);
    }
  }

  /// True once the user has agreed to uploads, asking them if needed.
  Future<bool> _ensureConsent() async {
    if (await widget.settings.hasConsent()) return true;
    if (!mounted) return false;
    final agreed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Upload photos?'),
        content: const Text(
          'To create the image, both photos are uploaded to '
          'fashn-ai/fashn-vton-1.5, a public Hugging Face Space run by a '
          'third party. We do not know how long it keeps them or who can see '
          'them.\n\n'
          'Only use a photo of an adult: yourself, or someone who has agreed '
          'to this.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Agree and upload'),
          ),
        ],
      ),
    );
    if (agreed != true) return false;
    await widget.settings.saveConsent();
    return true;
  }

  Future<void> _generate() async {
    final person = _photos[_Slot.person];
    final garment = _photos[_Slot.garment];
    final category = _category;
    if (_busy || person == null || garment == null) return;
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      if (!await _ensureConsent()) return;
      final token = await widget.settings.readToken();
      if (!mounted) return;
      final cancellation = _cancellation = TryOnCancellation();
      final result = await widget.service.generate(
        person: person,
        garment: garment,
        category: category,
        photoType: _photoType,
        token: token,
        cancellation: cancellation,
        onProgress: (progress) {
          if (mounted) setState(() => _progress = progress);
        },
      );
      // Kept even if the user has left this screen: it cost GPU quota.
      unawaited(_remember(person, result, category));
      if (!mounted) return;
      setState(() => _result = result);
      // The image has no height until it is decoded, so scroll after that.
      unawaited(
        precacheImage(MemoryImage(result), context).then((_) {
          WidgetsBinding.instance.addPostFrameCallback((_) => _showResult());
        }),
      );
    } on TryOnException catch (e) {
      _fail(
        e.message,
        retry: _generate,
        isError: e.error != TryOnError.cancelled,
        offerSettings:
            e.error == TryOnError.invalidToken ||
            e.error == TryOnError.quotaUsedUp,
      );
    } on PlatformException {
      _fail("Could not use this device's secure storage.", retry: _generate);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _progress = null;
          _cancellation = null;
        });
      }
    }
  }

  Future<void> _remember(
    Uint8List person,
    Uint8List result,
    GarmentCategory category,
  ) async {
    try {
      await widget.history.add(
        person: person,
        result: result,
        category: category,
      );
    } on Exception {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('This result could not be added to the history.'),
        ),
      );
    }
  }

  void _openHistory() => Navigator.push(
    context,
    MaterialPageRoute<void>(
      builder: (_) =>
          HistoryScreen(history: widget.history, exporter: widget.exporter),
    ),
  );

  void _openSettings() => Navigator.push(
    context,
    MaterialPageRoute<void>(
      builder: (_) => SettingsScreen(settings: widget.settings),
    ),
  );

  void _showResult() {
    if (!mounted) return;
    final target = _resultKey.currentContext;
    if (target == null) return;
    unawaited(
      Scrollable.ensureVisible(
        target,
        duration: const Duration(milliseconds: 300),
      ),
    );
  }

  /// What the user still has to do before generating.
  String? get _hint {
    final garment = _category.label.toLowerCase();
    return switch ((_photos[_Slot.person], _photos[_Slot.garment])) {
      (null, null) => 'Add a photo of a person and one of the $garment',
      (null, _) => 'Now add a photo of a person',
      (_, null) => 'Now add a photo of the $garment',
      _ => null,
    };
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;
    final problem = _problem;
    final locked = _busy || _loading != null;
    final hint = _hint;

    return Scaffold(
      appBar: AppBar(
        title: const Text('FashChek'),
        actions: [
          IconButton(
            tooltip: 'History',
            icon: const Icon(Icons.history),
            onPressed: _openHistory,
          ),
          IconButton(
            tooltip: 'Settings',
            icon: const Icon(Icons.settings_outlined),
            onPressed: _openSettings,
          ),
        ],
      ),
      bottomNavigationBar: GenerateBar(
        hint: hint,
        progress: _progress,
        onGenerate: hint == null && !locked ? _generate : null,
        onCancel: () => _cancellation?.cancel(),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          controller: _scroll,
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          child: ContentWidth(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (problem != null) ...[
                  _ProblemCard(problem: problem, onOpenSettings: _openSettings),
                  const SizedBox(height: 16),
                ],
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: _tile(
                        _Slot.person,
                        'Person photo',
                        Icons.person_outline,
                        locked,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _tile(
                        _Slot.garment,
                        '${_category.label} photo',
                        Icons.checkroom,
                        locked,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                ChoiceRow<GarmentCategory>(
                  title: 'Type of clothing',
                  options: {
                    for (final category in GarmentCategory.values)
                      category: category.label,
                  },
                  selected: _category,
                  onChanged: locked
                      ? null
                      : (value) => setState(() => _category = value),
                ),
                const SizedBox(height: 20),
                ChoiceRow<GarmentPhotoType>(
                  title:
                      'What does the ${_category.label.toLowerCase()} photo '
                      'show?',
                  options: {
                    GarmentPhotoType.wornBySomeone: 'Worn by someone',
                    GarmentPhotoType.dressOnly: '${_category.label} only',
                  },
                  selected: _photoType,
                  onChanged: locked
                      ? null
                      : (value) => setState(() => _photoType = value),
                ),
                if (result != null) ...[
                  const SizedBox(height: 28),
                  Text(
                    'Result',
                    key: _resultKey,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 12),
                  ResultView(
                    // A new result starts with the slider in the middle again.
                    key: ObjectKey(result),
                    before: MemoryImage(_photos[_Slot.person]!),
                    after: MemoryImage(result),
                    readResult: () async => result,
                    exporter: widget.exporter,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _tile(_Slot slot, String label, IconData icon, bool locked) =>
      PhotoTile(
        label: label,
        icon: icon,
        photo: _photos[slot],
        loading: _loading == slot,
        onTap: locked ? null : () => _pick(slot),
      );
}

class _ProblemCard extends StatelessWidget {
  const _ProblemCard({required this.problem, required this.onOpenSettings});

  final _Problem problem;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final (background, foreground) = problem.isError
        ? (colors.errorContainer, colors.onErrorContainer)
        : (colors.secondaryContainer, colors.onSecondaryContainer);
    return Card(
      color: background,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  problem.isError ? Icons.error_outline : Icons.info_outline,
                  color: foreground,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      problem.message,
                      style: TextStyle(color: foreground),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Wrap(
              alignment: WrapAlignment.end,
              children: [
                if (problem.offerSettings)
                  TextButton(
                    onPressed: onOpenSettings,
                    style: TextButton.styleFrom(foregroundColor: foreground),
                    child: const Text('Open Settings'),
                  ),
                TextButton.icon(
                  onPressed: problem.retry,
                  style: TextButton.styleFrom(foregroundColor: foreground),
                  icon: const Icon(Icons.refresh),
                  label: Text(problem.retryLabel),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
