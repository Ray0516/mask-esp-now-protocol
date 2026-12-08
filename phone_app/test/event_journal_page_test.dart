import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vita_air_manager/event_journal.dart';
import 'package:vita_air_manager/event_journal_page.dart';

class PageStorage implements EventStorage {
  @override
  Future<String?> read() async => null;
  @override
  Future<void> write(String value) async {}
}

void main() {
  testWidgets('journal filters events and opens saved telemetry details', (
    tester,
  ) async {
    final journal = EventJournal(storage: PageStorage());
    await journal.ready;
    journal.record(
      kind: 'connection',
      title: '管理器已連線',
      name: 'Manager',
      manager: 'AA',
    );
    journal.observe({
      'id': 123,
      'name': 'MASK-A01',
      'paired': true,
      'online': true,
      'light_raw': 2,
      'activity_level': 4,
      'co2_ppm': 846,
      'tvoc_ppb': 127,
      'temp_humid_score': 2,
      'worn': 1,
    }, 'AA');
    await tester.pumpWidget(
      MaterialApp(home: EventJournalPage(journal: journal)),
    );
    await tester.pumpAndSettle();
    expect(find.text('管理器已連線'), findsOneWidget);
    await tester.tap(find.text('異常'));
    await tester.pumpAndSettle();
    expect(find.text('管理器已連線'), findsNothing);
    expect(find.text('首次觀測：紅燈'), findsNothing);
    expect(find.text('活動等級：撞擊'), findsOneWidget);
    await tester.tap(find.text('燈號'));
    await tester.pumpAndSettle();
    expect(find.text('首次觀測：紅燈'), findsOneWidget);
    await tester.tap(find.text('首次觀測：紅燈'));
    await tester.pumpAndSettle();
    expect(find.text('846 ppm'), findsOneWidget);
    expect(find.text('127 ppb'), findsOneWidget);
    expect(find.text('撞擊（4）'), findsOneWidget);
    expect(find.text('已配戴'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await journal.flush();
  });

  testWidgets('empty journal updates live when an event arrives', (
    tester,
  ) async {
    final journal = EventJournal(storage: PageStorage());
    await journal.ready;
    await tester.pumpWidget(
      MaterialApp(home: EventJournalPage(journal: journal)),
    );
    expect(find.text('尚無事件記錄'), findsOneWidget);
    journal.record(
      kind: 'offline',
      title: '面罩離線',
      name: 'A very long mask name',
      manager: 'AA',
      abnormal: true,
    );
    await tester.pumpAndSettle();
    expect(find.text('尚無事件記錄'), findsNothing);
    expect(find.text('面罩離線'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await journal.flush();
  });

  testWidgets('orange journal entry displays orange and opens raw snapshot', (
    tester,
  ) async {
    final journal = EventJournal(storage: PageStorage());
    await journal.ready;
    journal.observe({
      'id': 456,
      'name': 'MASK-03',
      'paired': true,
      'online': true,
      'light_raw': 3,
      'co2_ppm': 800,
    }, 'AA');
    await tester.pumpWidget(
      MaterialApp(home: EventJournalPage(journal: journal)),
    );
    await tester.pumpAndSettle();
    expect(find.text('首次觀測：橘燈'), findsOneWidget);
    final icon = tester.widget<Icon>(find.byIcon(Icons.circle));
    expect(icon.color, const Color(0xFFE2843A));
    await tester.tap(find.text('首次觀測：橘燈'));
    await tester.pumpAndSettle();
    expect(find.text('橘燈'), findsOneWidget);
    expect(find.text('800 ppm'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await journal.flush();
  });
}
