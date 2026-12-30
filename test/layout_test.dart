import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:fashchek/main.dart';
import 'package:fashchek/services/history_store.dart';
import 'package:fashchek/services/settings_store.dart';
import 'package:fashchek/services/try_on_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

/// Answers whatever the test wants, and reports a long queue meanwhile.
class _Service extends TryOnService {
  Completer<Uint8List> next = Completer();

  @override
  Future<Uint8List> generate({
    required Uint8List person,
    required Uint8List garment,
    required GarmentPhotoType photoType,
    GarmentCategory category = GarmentCategory.dress,
    String? token,
    TryOnCancellation? cancellation,
    void Function(TryOnProgress progress)? onProgress,
  }) {
    onProgress?.call((
      stage: TryOnStage.queued,
      ahead: 12,
      wait: const Duration(minutes: 4),
    ));
    return next.future;
  }
}

void main() {
  const screens = {
    'small phone': Size(320, 568),
    'common phone': Size(360, 740),
    'small phone, landscape': Size(568, 320),
    'tablet': Size(800, 1280),
  };

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  /// A layout that does not fit throws, which fails the test by itself.
  Future<void> check(WidgetTester tester, {bool contrast = true}) async {
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    if (contrast) {
      await expectLater(tester, meetsGuideline(textContrastGuideline));
    }
  }

  for (final MapEntry(key: name, value: size) in screens.entries) {
    for (final scale in [1.0, 2.0]) {
      for (final brightness in Brightness.values) {
        testWidgets('$name, text x$scale, ${brightness.name}', (tester) async {
          final semantics = tester.ensureSemantics();
          tester.view
            ..physicalSize = size
            ..devicePixelRatio = 1;
          tester.platformDispatcher
            ..textScaleFactorTestValue = scale
            ..platformBrightnessTestValue = brightness;
          addTearDown(tester.view.reset);
          addTearDown(tester.platformDispatcher.clearAllTestValues);

          FlutterSecureStorage.setMockInitialValues({'upload_consent': 'yes'});
          final service = _Service();
          final history = FakeHistory();
          await tester.pumpWidget(
            FashChekApp(
              service: service,
              settings: const SettingsStore(),
              history: history,
              exporter: FakeExporter(),
              pickPhoto: (_) async => png,
            ),
          );
          await tester.pumpAndSettle();
          expect(
            Theme.of(tester.element(find.byType(Scaffold))).brightness,
            brightness,
          );

          // Nothing picked yet: the hint and button are on screen right away.
          expect(find.textContaining('Add a photo of a person'), findsOne);
          expect(find.text('Generate').hitTestable(), findsOne);
          await check(tester);

          for (final icon in [Icons.person_outline, Icons.checkroom]) {
            await tap(tester, find.byIcon(icon));
            await tap(tester, find.text('Choose from gallery'));
          }

          // Running: progress and Cancel are visible without scrolling.
          await tester.tap(find.text('Generate'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));
          expect(find.text('In the queue').hitTestable(), findsOne);
          expect(find.textContaining('12 ahead'), findsOne);
          expect(find.text('Cancel').hitTestable(), findsOne);

          // Failed: the message is scrolled into view.
          service.next.completeError(
            const TryOnException(
              TryOnError.quotaUsedUp,
              'Your free GPU quota is used up. Try again later. Adding your '
              'Hugging Face token in Settings gives you more.',
            ),
          );
          await tester.pumpAndSettle();
          expect(find.byIcon(Icons.error_outline).hitTestable(), findsOne);
          await check(tester);

          // Done.
          service.next = Completer()..complete(png);
          await tap(tester, find.text('Try again'));
          await tester.ensureVisible(find.text('Save'));
          await tester.pumpAndSettle();
          expect(find.text('Share').hitTestable(), findsOne);

          // History with content, then empty.
          history.entries.add(
            HistoryEntry(
              id: '0',
              createdAt: DateTime(2026, 12, 30, 22, 45),
              category: GarmentCategory.bottoms,
              person: File('/none'),
              result: File('/none'),
            ),
          );
          await tap(tester, find.byTooltip('History'));
          await check(tester);
          await tap(tester, find.text('Delete all'));
          await check(tester);
          await tap(tester, find.widgetWithText(FilledButton, 'Delete all'));
          expect(find.text('Nothing here yet'), findsOne);
          await check(tester);
          await tap(tester, find.text('Create an image'));

          await tap(tester, find.byTooltip('Settings'));
          await check(tester);
          await tester.enterText(find.byType(TextField), 'wrong');
          await tap(tester, find.text('Save token'));
          await check(tester);
          await tester.enterText(find.byType(TextField), 'hf_abc');
          await tap(tester, find.text('Save token'));
          await tester.pumpAndSettle(const Duration(seconds: 5));
          // Back to the top, so that no button is measured half scrolled out.
          await tester.drag(
            find.byType(SingleChildScrollView),
            const Offset(0, 1000),
          );
          await tester.pumpAndSettle();
          await check(tester);
          semantics.dispose();
        });
      }
    }
  }
}
