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
import '../services/try_on_service.dart';
import '../widgets/result_view.dart';
import 'history_screen.dart';
import 'settings_screen.dart';

/// Returns a photo that is ready to upload, or null if the user cancelled.
typedef PickPhoto = Future<Uint8List?> Function(ImageSource source);

const _maxPhotoSide = 1536.0;

Future<Uint8List?> _pickWithImagePicker(ImageSource source) async {
  final file = await ImagePicker().pickImage(
    source: source,
    maxWidth: _maxPhotoSide,
    maxHeight: _maxPhotoSide,
    requestFullMetadata: false, // no photo library permission prompt
  );
  return file == null ? null : _takePhoto(file);
}

/// Cleans a picked photo and deletes the temporary copy image_picker made of
/// it. The original in the gallery is not affected.
Future<Uint8List> _takePhoto(XFile copy) async {
  try {
    return await cleanPhoto(await copy.readAsBytes());
  } finally {
    try {
      await File(copy.path).delete();
    } on FileSystemException {
      // The system clears temporary files by itself later.
    }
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
  }

  /// Android may close the app while the camera is open. The photo is then
  /// handed over on the next start, without saying which one it was.
  Future<void> _recoverLostPhoto() async {
    try {
      final file = (await ImagePicker().retrieveLostData()).file;
      if (file == null) return;
      final bytes = await _takePhoto(file);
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
      builder: (context) => SafeArea(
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
    );
    if (source == null) return;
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

  static String _describeProgress(TryOnProgress progress) {
    switch (progress.stage) {
      case TryOnStage.checking:
        return 'Checking the connection…';
      case TryOnStage.uploading:
        return 'Uploading photos…';
      case TryOnStage.queued:
        final ahead = progress.ahead ?? 0;
        if (ahead == 0) return 'Waiting for a free GPU…';
        final minutes = ((progress.wait?.inSeconds ?? 0) / 60).ceil();
        return 'In the queue with $ahead ahead of you.'
            '${minutes > 0 ? ' About $minutes min to go.' : ''}'
            ' It stops by itself after 5 minutes.';
      case TryOnStage.generating:
        return 'Generating. This can take a minute or more, so keep the app '
            'open.';
      case TryOnStage.downloading:
        return 'Downloading the result…';
    }
  }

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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ready = _photos.length == _Slot.values.length;
    final result = _result;
    final progress = _progress;
    final problem = _problem;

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
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: _PhotoTile(
                      label: 'Person photo',
                      icon: Icons.person_outline,
                      photo: _photos[_Slot.person],
                      onTap: _busy ? null : () => _pick(_Slot.person),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _PhotoTile(
                      label: '${_category.label} photo',
                      icon: Icons.checkroom,
                      photo: _photos[_Slot.garment],
                      onTap: _busy ? null : () => _pick(_Slot.garment),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              Text('Type of clothing', style: theme.textTheme.titleSmall),
              const SizedBox(height: 8),
              SegmentedButton<GarmentCategory>(
                segments: [
                  for (final category in GarmentCategory.values)
                    ButtonSegment(value: category, label: Text(category.label)),
                ],
                selected: {_category},
                onSelectionChanged: _busy
                    ? null
                    : (value) => setState(() => _category = value.first),
              ),
              const SizedBox(height: 20),
              Text(
                'What does the ${_category.label.toLowerCase()} photo show?',
                style: theme.textTheme.titleSmall,
              ),
              const SizedBox(height: 8),
              SegmentedButton<GarmentPhotoType>(
                segments: [
                  const ButtonSegment(
                    value: GarmentPhotoType.wornBySomeone,
                    label: Text('Worn by someone'),
                  ),
                  ButtonSegment(
                    value: GarmentPhotoType.dressOnly,
                    label: Text('${_category.label} only'),
                  ),
                ],
                selected: {_photoType},
                onSelectionChanged: _busy
                    ? null
                    : (value) => setState(() => _photoType = value.first),
              ),
              const SizedBox(height: 20),
              FilledButton(
                onPressed: ready && !_busy ? _generate : null,
                child: const Text('Generate'),
              ),
              if (progress != null) ...[
                const SizedBox(height: 16),
                const LinearProgressIndicator(),
                const SizedBox(height: 8),
                Text(_describeProgress(progress), textAlign: TextAlign.center),
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: () => _cancellation?.cancel(),
                  child: const Text('Cancel'),
                ),
              ],
              if (problem != null) ...[
                const SizedBox(height: 16),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    problem.message,
                    style: problem.isError
                        ? TextStyle(color: theme.colorScheme.error)
                        : null,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: problem.retry,
                      icon: const Icon(Icons.refresh),
                      label: Text(problem.retryLabel),
                    ),
                    if (problem.offerSettings)
                      TextButton(
                        onPressed: _openSettings,
                        child: const Text('Open Settings'),
                      ),
                  ],
                ),
              ],
              if (result != null) ...[
                const SizedBox(height: 24),
                Text(
                  'Result',
                  key: _resultKey,
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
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
    );
  }
}

class _PhotoTile extends StatelessWidget {
  const _PhotoTile({
    required this.label,
    required this.icon,
    required this.photo,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final Uint8List? photo;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final photo = this.photo;
    final colors = Theme.of(context).colorScheme;
    return Column(
      children: [
        AspectRatio(
          aspectRatio: 3 / 4,
          child: Material(
            color: colors.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(12),
            clipBehavior: Clip.antiAlias,
            child: Semantics(
              button: true,
              label: photo == null ? 'Add $label' : 'Change $label',
              excludeSemantics: true,
              onTap: onTap,
              child: InkWell(
                onTap: onTap,
                child: photo == null
                    ? Icon(icon, size: 48, color: colors.onSurfaceVariant)
                    : Ink.image(image: MemoryImage(photo), fit: BoxFit.contain),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(label),
      ],
    );
  }
}
