import 'dart:async';

import 'package:flutter/material.dart';

import 'screens/try_on_screen.dart';
import 'services/history_store.dart';
import 'services/image_exporter.dart';
import 'services/settings_store.dart';
import 'services/try_on_service.dart';
import 'theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  unawaited(const ImageExporter().clearSharedCopies());
  runApp(
    FashChekApp(
      service: TryOnService(),
      settings: const SettingsStore(),
      history: HistoryStore(),
    ),
  );
}

class FashChekApp extends StatelessWidget {
  const FashChekApp({
    super.key,
    required this.service,
    required this.settings,
    required this.history,
    this.exporter = const ImageExporter(),
    this.pickPhoto,
  });

  final TryOnService service;
  final SettingsStore settings;
  final HistoryStore history;
  final ImageExporter exporter;
  final PickPhoto? pickPhoto;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'FashChek',
      theme: appTheme(Brightness.light),
      darkTheme: appTheme(Brightness.dark),
      home: TryOnScreen(
        service: service,
        settings: settings,
        history: history,
        exporter: exporter,
        pickPhoto: pickPhoto,
      ),
    );
  }
}
