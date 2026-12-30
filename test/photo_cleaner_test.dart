import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:fashchek/services/photo_cleaner.dart';
import 'package:flutter_test/flutter_test.dart';

/// 16x24 JPEG with EXIF orientation 6 (rotate 90 degrees) and a GPS position.
final jpegWithLocation = base64Decode(
  '/9j/4QBwRXhpZgAATU0AKgAAAAgAAgESAAMAAAABAAYAAIglAAQAAAABAAAAJgAAAAAAAgAB'
  'AAIAAAACTgAAAAACAAUAAAADAAAAUAAAAAAAAAAAAAAAAAAAAAAAAAAMAAAAAQAAACIAAAAB'
  'AAAAOAAAAAH/wAARCAAYABADASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQF'
  'BgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0Kx'
  'wRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlq'
  'c3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT'
  '1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQF'
  'BgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHB'
  'CSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hp'
  'anN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK'
  '0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9sAQwACAgICAgIDAgIDBQMDAwUGBQUFBQYI'
  'BgYGBgYICggICAgICAoKCgoKCgoKDAwMDAwMDg4ODg4PDw8PDw8PDw8P/9sAQwECAgIEBAQH'
  'BAQHEAsJCxAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQ'
  'EBAQ/90ABAAB/9oADAMBAAIRAxEAPwD9eviB4stPBPhK/wDEN3OtsIAqRyOjSKJZDtTKoCcE'
  'n0+vFJ8PvFlp428JWPiG0uFuRMGSSREaNTLGdr4VwDwfbHpxXlP7VVzDZ/BPV7q4bbHHcWIJ'
  'xn79yiLwP9phSfsqXMN58FNKurc7o3ub4A4xylw6N/48pFX7DT2uvby/4cr2mnJbz8z/0P0w'
  '/ab8KeIvGvwY1jw54VsX1LU7i40944IyoZlhvIZHI3ED5UUk89qT9mPwp4i8E/BrSfDniuxf'
  'TdSt7nUXkgkKllWa8mkQnaSPmRgRz3r6Dg/1o/Gif/Wn8K39s/Zez6XuRy+9c//Z',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('removes metadata and applies the rotation', () async {
    expect(latin1.decode(jpegWithLocation), contains('Exif'));

    final cleaned = await cleanPhoto(jpegWithLocation);
    final text = latin1.decode(cleaned);
    expect(text.substring(1, 4), 'PNG');
    for (final marker in ['Exif', 'eXIf', 'tEXt', 'iTXt', 'zTXt']) {
      expect(text, isNot(contains(marker)));
    }

    final codec = await ui.instantiateImageCodec(cleaned);
    final image = (await codec.getNextFrame()).image;
    expect([image.width, image.height], [24, 16]);
  });

  test('rejects a file that is not an image', () {
    expect(cleanPhoto(Uint8List(20)), throwsException);
  });
}
