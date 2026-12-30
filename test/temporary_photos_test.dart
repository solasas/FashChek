import 'dart:io';

import 'package:fashchek/services/temporary_photos.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory folder;
  setUp(() async => folder = await Directory.systemTemp.createTemp('picked'));
  tearDown(() => folder.delete(recursive: true));

  Future<void> create(String path) =>
      File('${folder.path}/$path').create(recursive: true);

  test('deletes all copies of picked photos and nothing else', () async {
    const id = '3f2b8c1e-9a4d-4e6f-8b7a-0c1d2e3f4a5b';
    await create('$id/IMG_1.jpg'); // full size, from the gallery
    await create('scaled_IMG_1.jpg');
    await create('${id}123456.jpg'); // from the camera
    await create('image_picker_${id.toUpperCase()}.jpg'); // iOS
    await create('shared/fashchek-1.png');
    await create('other.txt');

    await deletePickedCopies(folder: folder);

    final left = [
      for (final item in folder.listSync()) item.path.split('/').last,
    ];
    expect(left, unorderedEquals(['shared', 'other.txt']));
  });

  test('a missing folder is not a problem', () async {
    await deletePickedCopies(folder: Directory('${folder.path}/none'));
  });
}
