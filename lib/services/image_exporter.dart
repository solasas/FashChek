import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:gal/gal.dart';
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
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile.fromData(png, mimeType: 'image/png')],
        fileNameOverrides: ['${_name()}.png'],
        sharePositionOrigin: origin,
      ),
    );
  }

  static String _name() => 'fashchek-${DateTime.now().millisecondsSinceEpoch}';
}
