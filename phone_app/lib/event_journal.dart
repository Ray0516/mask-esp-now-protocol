import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

abstract class EventStorage {
  Future<String?> read();
  Future<void> write(String value);
}

class PhoneEventStorage implements EventStorage {
  static const _channel = MethodChannel('vita_air/journal');

  @override
  Future<String?> read() => _channel.invokeMethod<String>('read');

  @override
  Future<void> write(String value) =>
      _channel.invokeMethod<void>('write', {'value': value});
}

class JournalEntry {
  JournalEntry({
    required this.time,
    required this.kind,
    required this.title,
    required this.name,
    required this.manager,
    required this.abnormal,
    required this.snapshot,
    this.fromLight,
    this.toLight,
    this.remoteId,
  });

  factory JournalEntry.fromJson(Map<String, dynamic> json) => JournalEntry(
    time: DateTime.parse(json['time'] as String),
    kind: json['kind'] as String,
    title: json['title'] as String,
    name: json['name'] as String,
    manager: json['manager'] as String,
    abnormal: json['abnormal'] as bool,
    snapshot: Map<String, dynamic>.from(json['snapshot'] as Map),
    fromLight: (json['from_light'] as num?)?.toInt(),
    toLight: (json['to_light'] as num?)?.toInt(),
    remoteId: json['remote_id'] as String?,
  );

  final DateTime time;
  final String kind;
  final String title;
  final String name;
  final String manager;
  final bool abnormal;
  final Map<String, dynamic> snapshot;
  final int? fromLight;
  final int? toLight;
  final String? remoteId;

  Map<String, dynamic> toJson() => {
    'time': time.toUtc().toIso8601String(),
    'kind': kind,
    'title': title,
    'name': name,
    'manager': manager,
    'abnormal': abnormal,
    'snapshot': snapshot,
    'from_light': fromLight,
    'to_light': toLight,
    if (remoteId != null) 'remote_id': remoteId,
  };
}

String lightLabel(int? value) => switch (value) {
  0 => '綠燈',
  1 => '黃燈',
  2 => '紅燈',
  3 => '橘燈',
  _ => '燈號未知',
};

bool isAlertLight(int? value) => value == 1 || value == 2 || value == 3;

// Only compares observations from one continuous manager connection.
// Slot numbers are presentation positions; identity is manager address + device ID.
class EventJournal extends ChangeNotifier {
  EventJournal({EventStorage? storage, DateTime Function()? clock})
    : _storage = storage ?? PhoneEventStorage(),
      _clock = clock ?? DateTime.now {
    ready = _load();
  }

  static const maxEntries = 2000;
  final EventStorage _storage;
  final DateTime Function() _clock;
  late final Future<void> ready;
  Future<void> _writes = Future<void>.value();
  List<JournalEntry> _entries = [];
  final Map<String, Map<String, dynamic>> _observations = {};
  final List<JournalEntry> _pending = [];
  bool _loaded = false;
  bool _disposed = false;
  bool _saving = false;
  bool _dirty = false;
  String? error;

  List<JournalEntry> get entries => List.unmodifiable(_entries);

  Future<void> _load() async {
    try {
      final raw = await _storage.read();
      if (raw != null && raw.isNotEmpty) {
        final data = jsonDecode(raw) as Map<String, dynamic>;
        if (data['version'] != 1) {
          throw const FormatException('Journal version');
        }
        _entries = (data['entries'] as List)
            .map(
              (row) =>
                  JournalEntry.fromJson(Map<String, dynamic>.from(row as Map)),
            )
            .toList();
      }
    } catch (_) {
      // Preserve the stored file if loading fails; do not overwrite history.
      error = '無法讀取事件記錄；新事件暫存於本次使用期間';
    }
    _loaded = true;
    _entries = [..._pending.reversed, ..._entries].take(maxEntries).toList();
    final changed = _pending.isNotEmpty;
    _pending.clear();
    if (changed && error == null) _save();
    _notify();
  }

  void resetObservations() => _observations.clear();
  void forget(String manager, int? id) => _observations.remove('$manager/$id');

  void record({
    required String kind,
    required String title,
    required String name,
    required String manager,
    bool abnormal = false,
    Map<String, dynamic> snapshot = const {},
    int? fromLight,
    int? toLight,
    String? remoteId,
    DateTime? time,
  }) {
    if (remoteId != null &&
            _entries.any((entry) => entry.remoteId == remoteId) ||
        remoteId != null &&
            _pending.any((entry) => entry.remoteId == remoteId)) {
      return;
    }
    final entry = JournalEntry(
      time: time ?? _clock(),
      kind: kind,
      title: title,
      name: name,
      manager: manager,
      abnormal: abnormal,
      snapshot: Map<String, dynamic>.from(snapshot),
      fromLight: fromLight,
      toLight: toLight,
      remoteId: remoteId,
    );
    if (!_loaded) {
      _pending.add(entry);
      if (_pending.length > maxEntries) _pending.removeAt(0);
      return;
    }
    _entries.insert(0, entry);
    if (_entries.length > maxEntries) _entries.removeLast();
    _save();
    _notify();
  }

  void observe(Map<String, dynamic> mask, String manager) {
    final id = (mask['id'] as num?)?.toInt();
    if (manager.isEmpty || id == null || id == 0) return;
    final key = '$manager/$id';
    if (mask['paired'] != true) {
      _observations.remove(key);
      return;
    }
    final previous = _observations[key];
    _observations[key] = Map<String, dynamic>.from(mask);
    final online = mask['online'] == true;
    final light = (mask['light_raw'] as num?)?.toInt();
    final name = mask['name'] as String? ?? '面罩';
    void add(String kind, String title, bool abnormal, {int? from, int? to}) {
      record(
        kind: kind,
        title: title,
        name: name,
        manager: manager,
        abnormal: abnormal,
        snapshot: mask,
        fromLight: from,
        toLight: to,
      );
    }

    if (previous == null) {
      if (!online) {
        add('offline', '首次觀測：面罩離線', true);
      } else if (isAlertLight(light)) {
        add('light', '首次觀測：${lightLabel(light)}', true, to: light);
      }
    } else if ((previous['online'] == true) != online) {
      add(
        online ? 'online' : 'offline',
        online ? '面罩恢復連線' : '面罩離線',
        !online || isAlertLight(light),
      );
    } else if (online) {
      final oldLight = (previous['light_raw'] as num?)?.toInt();
      if (oldLight != light) {
        add(
          'light',
          '${lightLabel(oldLight)} → ${lightLabel(light)}',
          light != 0,
          from: oldLight,
          to: light,
        );
      }
    }
    final activity =
        mask['activity'] ?? mask['activity_level'] ?? mask['motion_level'];
    final oldActivity =
        previous?['activity'] ??
        previous?['activity_level'] ??
        previous?['motion_level'];
    if (online &&
        activity == 4 &&
        (previous == null || previous['online'] != true || oldActivity != 4)) {
      add('impact', '活動等級：撞擊', true);
    }
  }

  void _save() {
    if (error != null) return;
    _dirty = true;
    if (_saving) return;
    _saving = true;
    // Coalesce bursts into the latest snapshot and serialize disk writes.
    _writes = _writes.then((_) async {
      while (_dirty && error == null) {
        _dirty = false;
        final value = jsonEncode({
          'version': 1,
          'entries': _entries.map((e) => e.toJson()).toList(),
        });
        try {
          await _storage.write(value);
        } catch (_) {
          error = '事件記錄儲存失敗；新事件暫存於本次使用期間';
          _notify();
        }
      }
      _saving = false;
    });
  }

  Future<void> flush() async {
    await ready;
    await _writes;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
