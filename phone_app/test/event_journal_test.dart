import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:vita_air_manager/event_journal.dart';

class MemoryStorage implements EventStorage {
  String? value;
  bool failWrite = false;
  int writes = 0;
  Completer<String?>? pendingRead;
  @override
  Future<String?> read() async =>
      pendingRead == null ? value : await pendingRead!.future;
  @override
  Future<void> write(String next) async {
    if (failWrite) throw StateError('disk full');
    writes++;
    value = next;
  }
}

Map<String, dynamic> mask({
  int light = 0,
  bool online = true,
  int activity = 0,
  int id = 123,
  int slot = 0,
}) => {
  'id': id,
  'slot': slot,
  'name': 'MASK-A01',
  'paired': true,
  'online': online,
  'light_raw': light,
  'activity_level': activity,
  'co2_ppm': 846,
  'tvoc_ppb': 127,
  'temp_humid_score': 2,
  'worn': 1,
};

void main() {
  test(
    'repeated frames create no duplicates; each light transition saves its snapshot',
    () async {
      final journal = EventJournal(storage: MemoryStorage());
      await journal.ready;
      journal.observe(mask(), 'AA');
      journal.observe(mask(), 'AA');
      journal.observe(mask(light: 1), 'AA');
      journal.observe(mask(light: 1), 'AA');
      journal.observe(mask(light: 2), 'AA');
      journal.observe(mask(), 'AA');
      expect(journal.entries.map((e) => e.title), [
        '紅燈 → 綠燈',
        '黃燈 → 紅燈',
        '綠燈 → 黃燈',
      ]);
      expect(journal.entries.first.abnormal, false);
      expect(journal.entries.last.snapshot['co2_ppm'], 846);
      await journal.flush();
    },
  );

  test(
    'offline and recovery do not fabricate light transitions from stale data',
    () async {
      final journal = EventJournal(storage: MemoryStorage());
      await journal.ready;
      journal.observe(mask(), 'AA');
      journal.observe(mask(online: false), 'AA');
      journal.observe(mask(online: false), 'AA');
      journal.observe(mask(light: 2), 'AA');
      expect(journal.entries.map((e) => e.kind), ['online', 'offline']);
      journal.resetObservations();
      journal.observe(mask(), 'AA');
      expect(journal.entries.length, 2);
      await journal.flush();
    },
  );

  test(
    'identity uses manager and device ID, not slot; impact records once per episode',
    () async {
      final journal = EventJournal(storage: MemoryStorage());
      await journal.ready;
      journal.observe(mask(), 'AA');
      journal.observe(mask(light: 1, slot: 7, activity: 4), 'AA');
      journal.observe(mask(light: 1, slot: 7, activity: 4), 'AA');
      expect(journal.entries.map((e) => e.kind), ['impact', 'light']);
      journal.observe(mask(light: 1), 'BB');
      expect(journal.entries.first.title, '首次觀測：黃燈');
      journal.forget('AA', 123);
      journal.observe(mask(), 'AA');
      expect(journal.entries.length, 3);
      await journal.flush();
    },
  );

  test(
    'history survives restart with original names and sensor snapshot',
    () async {
      final storage = MemoryStorage();
      final journal = EventJournal(
        storage: storage,
        clock: () => DateTime.utc(2026, 10, 1, 8),
      );
      await journal.ready;
      journal.observe(mask(light: 1), 'AA');
      await journal.flush();
      final restarted = EventJournal(storage: storage);
      await restarted.ready;
      expect(restarted.entries.single.name, 'MASK-A01');
      expect(restarted.entries.single.snapshot['worn'], 1);
      expect(restarted.entries.single.time, DateTime.utc(2026, 10, 1, 8));
      restarted.observe(mask(), 'AA');
      expect(
        restarted.entries.length,
        1,
      ); // New session has no comparison baseline.
    },
  );

  test('event arriving during load is merged with saved history', () async {
    final storage = MemoryStorage();
    final first = EventJournal(storage: storage);
    await first.ready;
    first.observe(mask(light: 1), 'AA');
    await first.flush();
    final saved = storage.value;
    storage.pendingRead = Completer<String?>();
    final second = EventJournal(storage: storage);
    second.observe(mask(light: 2), 'AA');
    storage.pendingRead!.complete(saved);
    await second.flush();
    expect(second.entries.map((e) => e.toLight), [2, 1]);
    expect((jsonDecode(storage.value!)['entries'] as List).length, 2);
  });

  test('bounded history and serialized writes retain the latest event', () async {
    final storage = MemoryStorage();
    final journal = EventJournal(storage: storage);
    await journal.ready;
    // Seed history directly to exercise pruning without 2,000 disk writes.
    journal.observe(mask(), 'AA');
    journal.observe(mask(light: 1), 'AA');
    journal.observe(mask(light: 2), 'AA');
    await journal.flush();
    expect(jsonDecode(storage.value!)['entries'][0]['to_light'], 2);
    final data = jsonDecode(storage.value!) as Map<String, dynamic>;
    data['entries'] = List.filled(
      EventJournal.maxEntries + 1,
      data['entries'][0],
    );
    storage.value = jsonEncode(data);
    final restarted = EventJournal(storage: storage);
    await restarted.ready;
    expect(restarted.entries.length, EventJournal.maxEntries);
    restarted.observe(mask(light: 1), 'BB');
    await restarted.flush();
    expect(restarted.entries.length, EventJournal.maxEntries);
    expect(jsonDecode(storage.value!)['entries'][0]['to_light'], 1);
  });

  test(
    'failed load preserves stored content; failed write stays visible',
    () async {
      final storage = MemoryStorage()..value = '{broken';
      final journal = EventJournal(storage: storage);
      await journal.ready;
      journal.observe(mask(light: 2), 'AA');
      await journal.flush();
      expect(storage.value, '{broken');
      expect(journal.error, isNotNull);
      expect(journal.entries.length, 1);
      final failingStorage = MemoryStorage()..failWrite = true;
      final failing = EventJournal(storage: failingStorage);
      await failing.ready;
      failing.observe(mask(light: 1), 'AA');
      await failing.flush();
      expect(failing.error, isNotNull);
      expect(failing.entries.length, 1);
    },
  );
}
