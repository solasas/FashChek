import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:fashchek/services/history_store.dart';
import 'package:fashchek/services/image_exporter.dart';
import 'package:fashchek/services/try_on_service.dart';

/// A valid 1x1 image.
final png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGA'
  'WjR9awAAAABJRU5ErkJggg==',
);

/// History without files, because widget tests cannot wait for real ones.
class FakeHistory implements HistoryStore {
  final entries = <HistoryEntry>[];
  final added =
      <({Uint8List person, Uint8List result, GarmentCategory category})>[];
  Exception? failure;

  @override
  Future<HistoryEntry> add({
    required Uint8List person,
    required Uint8List result,
    required GarmentCategory category,
  }) async {
    if (failure case final failure?) throw failure;
    added.add((person: person, result: result, category: category));
    final entry = HistoryEntry(
      id: '${added.length}',
      createdAt: DateTime.now(),
      category: category,
      person: File('/none/person'),
      result: File('/none/result'),
    );
    entries.insert(0, entry);
    return entry;
  }

  @override
  Future<List<HistoryEntry>> list() async => List.of(entries);

  @override
  Future<void> delete(HistoryEntry entry) async => entries.remove(entry);

  @override
  Future<void> deleteAll() async => entries.clear();
}

class FakeExporter implements ImageExporter {
  final saved = <Uint8List>[];
  final shared = <Uint8List>[];
  Rect? origin;
  int clears = 0;
  Exception? failure;

  @override
  Future<void> saveToGallery(Uint8List image) async {
    if (failure case final failure?) throw failure;
    saved.add(image);
  }

  @override
  Future<void> clearSharedCopies() async => clears++;

  @override
  Future<void> share(Uint8List image, {Rect? origin}) async {
    shared.add(image);
    this.origin = origin;
  }
}
