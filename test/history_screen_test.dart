import 'dart:io';
import 'dart:typed_data';

import 'package:fashchek/screens/history_screen.dart';
import 'package:fashchek/services/history_store.dart';
import 'package:fashchek/services/image_exporter.dart';
import 'package:fashchek/services/try_on_service.dart';
import 'package:fashchek/widgets/before_after.dart';
import 'package:fashchek/widgets/result_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

void main() {
  late FakeHistory history;
  late FakeExporter exporter;

  Future<void> show(WidgetTester tester, Widget child) async {
    await tester.pumpWidget(MaterialApp(home: child));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  HistoryEntry entry(int day, GarmentCategory category) => HistoryEntry(
    id: '$day',
    createdAt: DateTime(2026, 12, day, 9, 30),
    category: category,
    person: File('/none/person'),
    result: File('/none/result'),
  );

  setUp(() {
    exporter = FakeExporter();
    history = FakeHistory()
      ..entries.addAll([
        entry(30, GarmentCategory.tops),
        entry(29, GarmentCategory.dress),
      ]);
  });

  Widget screen() => HistoryScreen(history: history, exporter: exporter);

  testWidgets('lists the entries', (tester) async {
    await show(tester, screen());
    expect(find.textContaining('Top, '), findsOneWidget);
    expect(find.textContaining('Dress, '), findsOneWidget);
    expect(find.text('Stored only on this phone.'), findsOneWidget);
  });

  testWidgets('says so when there is nothing', (tester) async {
    history.entries.clear();
    await show(tester, screen());
    expect(find.textContaining('Nothing here yet'), findsOneWidget);
    expect(find.text('Delete all'), findsNothing);
  });

  testWidgets('deletes one entry, but only after confirming', (tester) async {
    await show(tester, screen());
    await tap(tester, find.textContaining('Top, '));
    await tap(tester, find.byTooltip('Delete'));
    await tap(tester, find.text('Cancel'));
    expect(history.entries, hasLength(2));

    await tap(tester, find.byTooltip('Delete'));
    await tap(tester, find.widgetWithText(FilledButton, 'Delete'));
    expect(history.entries.single.category, GarmentCategory.dress);
    expect(find.textContaining('Top, '), findsNothing);
    expect(find.textContaining('Dress, '), findsOneWidget);
  });

  testWidgets('deletes all, but only after confirming', (tester) async {
    await show(tester, screen());
    await tap(tester, find.text('Delete all'));
    await tap(tester, find.text('Cancel'));
    expect(history.entries, hasLength(2));

    await tap(tester, find.text('Delete all'));
    await tap(tester, find.widgetWithText(FilledButton, 'Delete all'));
    expect(history.entries, isEmpty);
    expect(find.textContaining('Nothing here yet'), findsOneWidget);
    expect(exporter.clears, 1); // shared copies are gone too
  });

  group('result', () {
    final image = Uint8List.fromList([1, 2, 3]);
    Widget result() => Scaffold(
      body: SingleChildScrollView(
        child: SizedBox(
          width: 300,
          child: ResultView(
            before: MemoryImage(png),
            after: MemoryImage(png),
            readResult: () async => image,
            exporter: exporter,
          ),
        ),
      ),
    );

    testWidgets('can be saved and shared', (tester) async {
      await show(tester, result());
      await tap(tester, find.text('Save'));
      expect(exporter.saved, [image]);
      expect(find.text('Saved to your gallery'), findsOneWidget);
      await tap(tester, find.text('Share'));
      expect(exporter.shared, [image]);
      expect(exporter.origin, isA<Rect>());
    });

    testWidgets('explains why saving failed', (tester) async {
      exporter.failure = const ExportException('Access was denied.');
      await show(tester, result());
      await tap(tester, find.text('Save'));
      expect(find.text('Access was denied.'), findsOneWidget);
      expect(find.text('Saved to your gallery'), findsNothing);
    });
  });

  testWidgets('the slider moves between before and after', (tester) async {
    await show(
      tester,
      Scaffold(
        body: Center(
          child: SizedBox(
            width: 300,
            height: 300,
            child: BeforeAfter(
              before: MemoryImage(png),
              after: MemoryImage(png),
            ),
          ),
        ),
      ),
    );
    double line() => tester.getCenter(find.byIcon(Icons.compare_arrows)).dx;
    final box = tester.getRect(find.byType(BeforeAfter));
    expect(line(), closeTo(box.center.dx, 1));
    expect(find.text('Before'), findsOneWidget);
    expect(find.text('After'), findsOneWidget);

    await tester.dragFrom(
      box.topCenter + const Offset(0, 20),
      const Offset(-400, 0),
    );
    await tester.pumpAndSettle();
    expect(line(), closeTo(box.left, 1));
    expect(find.text('Before'), findsNothing);

    await tester.dragFrom(
      box.topLeft + const Offset(5, 20),
      const Offset(400, 0),
    );
    await tester.pumpAndSettle();
    expect(line(), closeTo(box.right, 1));
    expect(find.text('After'), findsNothing);
  });
}
