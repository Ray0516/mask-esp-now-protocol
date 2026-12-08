import 'package:flutter_test/flutter_test.dart';
import 'package:vita_air_manager/event_journal.dart';
import 'package:vita_air_manager/main.dart';

class _MemoryStorage implements EventStorage {
  String? data;
  @override
  Future<String?> read() async => data;
  @override
  Future<void> write(String value) async => data = value;
}

Map<String, dynamic> _mask(int light, {bool online = true}) => {
  'id': 123,
  'slot': 0,
  'name': 'MASK-01',
  'paired': true,
  'online': online,
  'light_raw': light,
  'co2_ppm': 800,
};

void main() {
  test('SPP code 3 displays orange; code 2 stays red; unknown stays gray', () {
    final mask = MaskData.fromJson(_mask(3));
    expect(mask.light, 3);
    expect(mask.lightColor, orange);
    expect(MaskData.fromJson(_mask(2)).lightColor, red);
    expect(MaskData.fromJson(_mask(1)).lightColor, yellow);
    expect(MaskData.fromJson(_mask(0)).lightColor, green);
    expect(
      MaskData.fromJson(_mask(255)).lightColor,
      MaskData.fromJson(_mask(254)).lightColor,
    );
    expect(
      MaskData.fromJson(_mask(3, online: false)).lightColor,
      MaskData.fromJson(_mask(255)).lightColor,
    );
    expect(lightLabel(3), '橘燈');
    expect(lightLabel(255), '燈號未知');
    expect(isAlertLight(3), true);
    expect(isAlertLight(255), false);
    expect(isAlertLight(null), false);
  });

  test(
    'yellow/orange/red transitions persist once each with raw code 3',
    () async {
      final storage = _MemoryStorage();
      final journal = EventJournal(storage: storage);
      await journal.ready;
      for (final light in [0, 1, 3, 3, 2, 0]) {
        journal.observe(_mask(light), 'AA');
      }
      expect(journal.entries.map((e) => e.title).toList(), [
        '紅燈 → 綠燈',
        '橘燈 → 紅燈',
        '黃燈 → 橘燈',
        '綠燈 → 黃燈',
      ]);
      final orangeEvent = journal.entries.firstWhere((e) => e.toLight == 3);
      expect(orangeEvent.snapshot['light_raw'], 3);
      expect(orangeEvent.abnormal, true);
      await journal.flush();
      final restored = EventJournal(storage: storage);
      await restored.ready;
      expect(restored.entries.where((e) => e.toLight == 3).length, 1);
    },
  );

  test('first orange observation and orange recovery are handled', () async {
    final journal = EventJournal(storage: _MemoryStorage());
    await journal.ready;
    journal.observe(_mask(3), 'AA');
    journal.observe(_mask(3), 'AA');
    expect(journal.entries.length, 1);
    expect(journal.entries.first.title, '首次觀測：橘燈');
    journal.observe(_mask(3, online: false), 'AA');
    journal.observe(_mask(3), 'AA');
    expect(journal.entries.first.kind, 'online');
    expect(journal.entries.first.abnormal, true);
    await journal.flush();
  });
}
