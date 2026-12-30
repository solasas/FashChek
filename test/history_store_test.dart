import 'dart:io';
import 'dart:typed_data';

import 'package:fashchek/services/history_store.dart';
import 'package:fashchek/services/try_on_service.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List bytes(int value) => Uint8List.fromList([value, value]);

void main() {
  late Directory parent;
  late HistoryStore store;

  setUp(() async {
    parent = await Directory.systemTemp.createTemp('history_test');
    store = HistoryStore(parent: () async => parent);
  });
  tearDown(() => parent.delete(recursive: true));

  Future<HistoryEntry> add(
    int value, [
    GarmentCategory category = GarmentCategory.dress,
  ]) => store.add(
    person: bytes(value),
    result: bytes(value + 100),
    category: category,
  );
  Directory folder() => Directory('${parent.path}/history');
  Future<List<String>> ids() async => [
    for (final e in await store.list()) e.id,
  ];

  test('is empty at first', () async {
    expect(await store.list(), isEmpty);
  });

  test('keeps the images, category and time', () async {
    final before = DateTime.now();
    for (final category in GarmentCategory.values) {
      await add(1, category);
    }
    // A new store, as after restarting the app.
    final entries = await HistoryStore(parent: () async => parent).list();
    expect(entries.map((e) => e.category), GarmentCategory.values.reversed);
    for (final e in entries) {
      expect(await e.person.readAsBytes(), bytes(1));
      expect(await e.result.readAsBytes(), bytes(101));
      expect(e.createdAt.isBefore(before), false);
    }
  });

  test('lists the newest first', () async {
    final added = [for (var i = 0; i < 3; i++) (await add(i)).id];
    expect(await ids(), added.reversed);
  });

  test('entries saved at the same moment stay separate', () async {
    await Future.wait([for (var i = 0; i < 5; i++) add(i)]);
    final people = {
      for (final e in await store.list()) (await e.person.readAsBytes()).first,
    };
    expect(people, {0, 1, 2, 3, 4});
  });

  test('delete removes the files of that entry only', () async {
    final first = await add(1);
    final second = await add(2);
    await store.delete(first);
    expect(await ids(), [second.id]);
    expect(await first.person.exists(), false);
    expect(await first.result.exists(), false);
    expect(await second.result.readAsBytes(), bytes(102));
    await store.delete(first); // already gone: not an error
  });

  test('delete all leaves nothing behind but the folder itself', () async {
    await add(1);
    await add(2);
    await Directory('${folder().path}/damaged').create();
    await File('${folder().path}/stray').writeAsString('x');
    await store.deleteAll();
    expect(await store.list(), isEmpty);
    // The folder carries the "no backup" mark on iOS.
    expect(await folder().exists(), true);
    expect(await folder().list().toList(), isEmpty);
    await add(3);
    expect(await store.list(), hasLength(1));
  });

  test('a damaged entry does not hide the others', () async {
    final good = await add(1);
    final badJson = await add(2);
    await File('${badJson.result.parent.path}/entry.json').writeAsString('{');
    final noImage = await add(3);
    await noImage.result.delete();
    expect(await ids(), [good.id]);
  });

  test('cleans up an entry that was only half saved', () async {
    final half = Directory('${folder().path}/.new-123');
    await half.create(recursive: true);
    await File('${half.path}/person').writeAsBytes(bytes(1));
    expect(await store.list(), isEmpty);
    expect(await half.exists(), false);
  });

  test('listing while saving does not disturb the new entry', () async {
    final saving = [for (var i = 0; i < 5; i++) add(i)];
    final listing = [for (var i = 0; i < 5; i++) store.list()];
    await Future.wait(saving);
    await Future.wait(listing);
    expect(await store.list(), hasLength(5));
  });

  test('a failed save is reported', () async {
    await File('${parent.path}/history').writeAsString('in the way');
    await expectLater(add(1), throwsA(isA<FileSystemException>()));
  });
}
