import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import 'try_on_service.dart';

/// One saved try-on: the person's photo and the generated image.
class HistoryEntry {
  const HistoryEntry({
    required this.id,
    required this.createdAt,
    required this.category,
    required this.person,
    required this.result,
  });

  final String id;
  final DateTime createdAt;
  final GarmentCategory category;
  final File person;
  final File result;
}

/// Keeps past results in the app's private storage. Nothing is uploaded.
///
/// Each entry is a folder of its own, so a damaged one cannot affect the rest.
/// The "history" folder is excluded from backups in AppDelegate.swift (iOS)
/// and AndroidManifest.xml (Android); keep the name the same in all of them.
class HistoryStore {
  HistoryStore({Future<Directory> Function()? parent})
    : _parent = parent ?? getApplicationSupportDirectory;

  static const _unfinished = '.new-';

  final Future<Directory> Function() _parent;
  final _writing = <String>{};

  Future<Directory> _root() async =>
      Directory('${(await _parent()).path}/history').create(recursive: true);

  Future<HistoryEntry> add({
    required Uint8List person,
    required Uint8List result,
    required GarmentCategory category,
  }) async {
    final root = await _root();
    final createdAt = DateTime.now();
    var number = createdAt.microsecondsSinceEpoch;
    while (_writing.contains('$number') ||
        await Directory('${root.path}/$number').exists()) {
      number++;
    }
    final id = '$number';
    _writing.add(id);

    // Written under another name first, so a half-saved entry never shows up.
    final folder = Directory('${root.path}/$_unfinished$id');
    try {
      await folder.create();
      await File('${folder.path}/person').writeAsBytes(person);
      await File('${folder.path}/result').writeAsBytes(result);
      await File('${folder.path}/entry.json').writeAsString(
        jsonEncode({
          'createdAt': createdAt.toIso8601String(),
          'category': category.name,
        }),
      );
      final saved = await folder.rename('${root.path}/$id');
      return _entry(saved, id, createdAt, category);
    } on Object {
      await _remove(folder);
      rethrow;
    } finally {
      _writing.remove(id);
    }
  }

  /// All entries, newest first. Entries that cannot be read are left out.
  Future<List<HistoryEntry>> list() async {
    final entries = <HistoryEntry>[];
    await for (final folder in (await _root()).list()) {
      if (folder is! Directory) continue;
      final name = _name(folder);
      if (name.startsWith(_unfinished)) {
        // Left behind if the app was closed while saving.
        if (!_writing.contains(name.substring(_unfinished.length))) {
          await _remove(folder);
        }
        continue;
      }
      try {
        final json =
            jsonDecode(await File('${folder.path}/entry.json').readAsString())
                as Map;
        final entry = _entry(
          folder,
          name,
          DateTime.parse(json['createdAt'] as String),
          GarmentCategory.values.byName(json['category'] as String),
        );
        if (await entry.result.exists() && await entry.person.exists()) {
          entries.add(entry);
        }
      } on Object {
        continue;
      }
    }
    return entries..sort((a, b) => b.id.compareTo(a.id));
  }

  /// Deletes the entry's images for good. Does nothing if it is already gone.
  Future<void> delete(HistoryEntry entry) async =>
      _remove(Directory('${(await _root()).path}/${entry.id}'));

  /// Deletes everything, damaged entries included.
  Future<void> deleteAll() async {
    // The folder itself stays: on iOS it carries the "no backup" mark.
    final contents = await (await _root()).list().toList();
    for (final item in contents) {
      await _remove(item);
    }
  }

  static HistoryEntry _entry(
    Directory folder,
    String id,
    DateTime createdAt,
    GarmentCategory category,
  ) => HistoryEntry(
    id: id,
    createdAt: createdAt,
    category: category,
    person: File('${folder.path}/person'),
    result: File('${folder.path}/result'),
  );

  static String _name(FileSystemEntity item) =>
      item.uri.pathSegments.lastWhere((part) => part.isNotEmpty);

  static Future<void> _remove(FileSystemEntity item) async {
    if (await FileSystemEntity.type(item.path) !=
        FileSystemEntityType.notFound) {
      await item.delete(recursive: true);
    }
  }
}
