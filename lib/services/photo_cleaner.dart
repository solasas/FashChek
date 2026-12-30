import 'dart:typed_data';
import 'dart:ui' as ui;

/// Re-encodes a photo as PNG from its pixels alone.
///
/// This removes all metadata, such as the GPS location, before the photo can
/// be uploaded. It also applies the camera's rotation and converts formats the
/// Space does not accept. Throws if the file cannot be decoded.
Future<Uint8List> cleanPhoto(Uint8List original) async {
  final codec = await ui.instantiateImageCodec(original);
  try {
    final image = (await codec.getNextFrame()).image;
    try {
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      if (png == null) throw const FormatException('Could not encode photo');
      return png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
    } finally {
      image.dispose();
    }
  } finally {
    codec.dispose();
  }
}
