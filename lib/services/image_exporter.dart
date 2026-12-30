import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:gal/gal.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'photo_cleaner.dart';

/// A failure with a message that can be shown to the user as it is.
class ExportException implements Exception {
  const ExportException(this.message);
  final String message;
}

/// Sends a result out of the app: to the phone's gallery or the share sheet.
///
/// The Space returns WebP, which not every app accepts, so it goes out as PNG.
class ImageExporter {
  const ImageExporter();

  Future<void> saveToGallery(Uint8List image) async {
    final png = await cleanPhoto(image);
    try {
      await Gal.putImageBytes(png, name: _name());
    } on GalException catch (e) {
      throw ExportException(switch (e.type) {
        GalExceptionType.permissionDenied =>
          'Access was denied. Allow FashChek to add photos in the system '
              'settings.',
        GalExceptionType.notEnoughSpace =>
          'There is not enough free space on this phone.',
        _ => 'Could not save the image.',
      });
    }
  }

  /// [origin] is where the share sheet points to on an iPad.
  Future<void> share(Uint8List image, {Rect? origin}) async {
    final png = await cleanPhoto(image);
    await clearSharedCopies();
    final folder = await Directory(
      '${(await getTemporaryDirectory()).path}/$_ownFolder',
    ).create(recursive: true);
    final file = await File('${folder.path}/${_name()}.png').writeAsBytes(png);
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path, mimeType: 'image/png')],
        sharePositionOrigin: origin,
      ),
    );
  }

  static const _ownFolder = 'shared';
  static const _pluginFolder = 'share_plus'; // its own copy, on Android

  /// Deletes the temporary copies made for sharing. They have to outlive
  /// [share], because the receiving app may still be reading them.
  Future<void> clearSharedCopies() async {
    try {
      final parent = await getTemporaryDirectory();
      for (final name in const [_ownFolder, _pluginFolder]) {
        final folder = Directory('${parent.path}/$name');
        if (await folder.exists()) await folder.delete(recursive: true);
      }
    } on Exception {
      // The system clears temporary files by itself later.
    }
  }

  static String _name() => 'fashchek-${DateTime.now().millisecondsSinceEpoch}';
}
