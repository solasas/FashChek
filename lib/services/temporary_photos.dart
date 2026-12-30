import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Names image_picker gives its files: a random id on Android, for the photo
/// or for a folder with the photo in it, and a fixed prefix otherwise.
final _pickerName = RegExp(
  r'^(scaled_|image_picker_|[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12})',
  caseSensitive: false,
);

/// Deletes every copy image_picker left in the app's temporary folder.
///
/// On Android it returns a smaller copy of a gallery photo, but also leaves
/// the full-size one behind, with the place where it was taken. The original
/// in the gallery is not affected.
Future<void> deletePickedCopies({Directory? folder}) async {
  try {
    final parent = folder ?? await getTemporaryDirectory();
    await for (final item in parent.list(followLinks: false)) {
      final name = item.uri.pathSegments.lastWhere((part) => part.isNotEmpty);
      if (_pickerName.hasMatch(name)) await item.delete(recursive: true);
    }
  } on Exception {
    // The system clears temporary files by itself later.
  }
}
