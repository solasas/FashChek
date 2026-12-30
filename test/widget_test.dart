import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:fashchek/main.dart';
import 'package:fashchek/screens/try_on_screen.dart';
import 'package:fashchek/services/settings_store.dart';
import 'package:fashchek/services/try_on_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

class FakeService extends TryOnService {
  Uint8List result = png;

  /// Replaces the immediate success when set.
  Future<Uint8List> Function(TryOnCancellation cancellation)? outcome;
  final calls =
      <({GarmentPhotoType type, GarmentCategory category, String? token})>[];

  @override
  Future<Uint8List> generate({
    required Uint8List person,
    required Uint8List garment,
    required GarmentPhotoType photoType,
    GarmentCategory category = GarmentCategory.dress,
    String? token,
    TryOnCancellation? cancellation,
    void Function(TryOnProgress progress)? onProgress,
  }) async {
    calls.add((type: photoType, category: category, token: token));
    final next = outcome;
    if (next == null) return result;
    onProgress?.call((stage: TryOnStage.queued, ahead: 4, wait: null));
    return next(cancellation!);
  }
}

void main() {
  late FakeService service;
  late FakeHistory history;
  const settings = SettingsStore();

  Future<void> start(WidgetTester tester, {PickPhoto? pick}) async {
    FlutterSecureStorage.setMockInitialValues({});
    service = FakeService();
    history = FakeHistory();
    await tester.pumpWidget(
      FashChekApp(
        service: service,
        settings: settings,
        history: history,
        exporter: FakeExporter(),
        pickPhoto: pick ?? (_) async => png,
      ),
    );
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> addPhotos(WidgetTester tester) async {
    for (final icon in [Icons.person_outline, Icons.checkroom]) {
      await tap(tester, find.byIcon(icon));
      await tap(tester, find.text('Choose from gallery'));
    }
  }

  testWidgets('Generate needs both photos', (tester) async {
    await start(tester);
    await tap(tester, find.text('Generate'));
    expect(find.byType(AlertDialog), findsNothing);
    expect(service.calls, isEmpty);
  });

  testWidgets('declining consent uploads nothing', (tester) async {
    await start(tester);
    await addPhotos(tester);
    await tap(tester, find.text('Generate'));
    expect(find.textContaining('public Hugging Face Space'), findsOneWidget);
    await tap(tester, find.text('Cancel'));
    expect(service.calls, isEmpty);
    expect(await settings.hasConsent(), false);
  });

  testWidgets('asks for consent once, then shows the result', (tester) async {
    await start(tester);
    await addPhotos(tester);
    await tap(tester, find.text('Dress only'));
    await tap(tester, find.text('Generate'));
    await tap(tester, find.text('Agree and upload'));
    expect(service.calls.single.type, GarmentPhotoType.dressOnly);
    expect(find.text('Result'), findsOneWidget);

    await tap(tester, find.text('Generate'));
    expect(find.byType(AlertDialog), findsNothing);
    expect(service.calls, hasLength(2));
  });

  testWidgets('scrolls to the result once it is decoded', (tester) async {
    await start(tester);
    service.result = (await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder).drawColor(Colors.red, BlendMode.src);
      final image = await recorder.endRecording().toImage(200, 300);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      return data!.buffer.asUint8List();
    }))!;
    await settings.saveConsent();
    await addPhotos(tester);
    await tester.ensureVisible(find.text('Generate'));
    await tester.tap(find.text('Generate'));
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();
    final top = tester.getTopLeft(find.byType(SingleChildScrollView)).dy;
    expect(tester.getTopLeft(find.text('Result')).dy, closeTo(top, 1));
  });

  testWidgets('shows a failure, and retries only when asked', (tester) async {
    await start(tester);
    await settings.saveConsent();
    await addPhotos(tester);
    service.outcome = (_) async =>
        throw const TryOnException(TryOnError.quotaUsedUp, 'Quota is used up');
    await tap(tester, find.text('Generate'));
    expect(find.text('Quota is used up'), findsOneWidget);
    expect(find.text('Open Settings'), findsOneWidget);
    await tester.pump(const Duration(minutes: 10));
    expect(service.calls, hasLength(1));

    service.outcome = null;
    await tap(tester, find.text('Try again'));
    expect(service.calls, hasLength(2));
    expect(find.text('Quota is used up'), findsNothing);
    expect(find.text('Result'), findsOneWidget);
  });

  testWidgets('shows the queue and can be cancelled', (tester) async {
    await start(tester);
    await settings.saveConsent();
    await addPhotos(tester);
    final stopped = Completer<Uint8List>();
    service.outcome = (cancellation) {
      unawaited(
        cancellation.whenCancelled.then(
          (_) => stopped.completeError(
            const TryOnException(TryOnError.cancelled, 'Cancelled.'),
          ),
        ),
      );
      return stopped.future;
    };
    await tester.ensureVisible(find.text('Generate'));
    await tester.tap(find.text('Generate'));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('4 ahead of you'), findsOneWidget);
    await tester.ensureVisible(find.text('Cancel'));
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Cancelled.'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    expect(find.text('Open Settings'), findsNothing);
  });

  testWidgets('an unreadable photo can be replaced', (tester) async {
    await start(tester, pick: (_) async => throw Exception('bad image'));
    await tap(tester, find.byIcon(Icons.person_outline));
    await tap(tester, find.text('Choose from gallery'));
    expect(find.textContaining('could not be read'), findsOneWidget);
    await tap(tester, find.text('Choose another photo'));
    expect(find.text('Choose from gallery'), findsOneWidget);
  });

  testWidgets('sends the chosen type and adds the result to the history', (
    tester,
  ) async {
    await start(tester);
    await settings.saveConsent();
    await addPhotos(tester);
    await tap(tester, find.text('Bottoms'));
    expect(find.text('Bottoms photo'), findsOneWidget);
    expect(find.text('Bottoms only'), findsOneWidget);
    await tap(tester, find.text('Generate'));
    expect(service.calls.single.category, GarmentCategory.bottoms);
    final saved = history.added.single;
    expect(saved.category, GarmentCategory.bottoms);
    expect(saved.person, png);
    expect(saved.result, png);

    await tap(tester, find.byTooltip('History'));
    expect(find.textContaining('Bottoms, '), findsOneWidget);
  });

  testWidgets('still shows the result if the history fails', (tester) async {
    await start(tester);
    history.failure = Exception('disk full');
    await settings.saveConsent();
    await addPhotos(tester);
    await tap(tester, find.text('Generate'));
    expect(find.text('Result'), findsOneWidget);
    expect(find.textContaining('could not be added'), findsOneWidget);
  });

  testWidgets('a failed attempt is not added to the history', (tester) async {
    await start(tester);
    await settings.saveConsent();
    await addPhotos(tester);
    service.outcome = (_) async =>
        throw const TryOnException(TryOnError.other, 'No luck');
    await tap(tester, find.text('Generate'));
    expect(find.text('No luck'), findsOneWidget);
    expect(history.added, isEmpty);
  });

  testWidgets('saves, hides and deletes the token', (tester) async {
    await start(tester);
    await tap(tester, find.byTooltip('Settings'));
    await tester.enterText(find.byType(TextField), 'not a token');
    await tap(tester, find.text('Save token'));
    expect(await settings.readToken(), isNull);

    await tester.enterText(find.byType(TextField), ' hf_abc123 ');
    await tap(tester, find.text('Save token'));
    expect(await settings.readToken(), 'hf_abc123');
    expect(find.text('hf_abc123'), findsNothing);

    await tap(tester, find.text('Delete'));
    expect(await settings.readToken(), isNull);
  });
}
