import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_icons.dart';
import 'app_notifications.dart';
import 'event_journal.dart';
import 'event_journal_page.dart';

const ink = Color(0xFF202020);
const muted = Color(0xFF747474);
const line = Color(0xFFE7E7E7);
const paper = Color(0xFFFFFFFF);
const green = Color(0xFF438B67);
const yellow = Color(0xFFD0A347);
const orange = Color(0xFFE2843A);
const red = Color(0xFFC93636);
const _phoneMaskOfflineTimeout = Duration(seconds: 60);

class _ReadingGrade {
  const _ReadingGrade(this.label, this.color);
  final String label;
  final Color color;
}

_ReadingGrade? _eco2Grade(int? ppm) {
  if (ppm == null || ppm < 400 || ppm >= 65535) return null;
  if (ppm <= 800) return const _ReadingGrade('良好', green);
  if (ppm <= 1000) return const _ReadingGrade('留意', yellow);
  if (ppm <= 1500) return const _ReadingGrade('偏高', orange);
  return const _ReadingGrade('很高', red);
}

_ReadingGrade? _tvocGrade(int? ppb) {
  if (ppb == null || ppb < 0 || ppb >= 65535) return null;
  // ENS160's UBA categories 1+2, 3, 4, 5 in ppb.
  if (ppb <= 220) return const _ReadingGrade('良好', green);
  if (ppb <= 650) return const _ReadingGrade('留意', yellow);
  if (ppb <= 2200) return const _ReadingGrade('偏高', orange);
  return const _ReadingGrade('很高', red);
}

_ReadingGrade? _scoreGrade(int? score) => switch (score) {
  0 => const _ReadingGrade('良好', green),
  1 => const _ReadingGrade('留意', yellow),
  2 => const _ReadingGrade('偏高', orange),
  3 => const _ReadingGrade('很高', red),
  _ => null,
};

void main() => runApp(const VitaAirApp());

class VitaAirApp extends StatelessWidget {
  const VitaAirApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Vita Air',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      useMaterial3: true,
      scaffoldBackgroundColor: paper,
      colorScheme: ColorScheme.fromSeed(
        seedColor: ink,
        primary: ink,
        surface: Colors.white,
        error: red,
      ),
      fontFamily: 'sans-serif',
      appBarTheme: const AppBarTheme(
        backgroundColor: paper,
        foregroundColor: ink,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        systemOverlayStyle: SystemUiOverlayStyle.dark,
      ),
    ),
    home: const ManagerHome(),
  );
}

class MaskData {
  MaskData(int index)
    : slot = index,
      paired = false,
      online = false,
      name = '面罩 ${(index + 1).toString().padLeft(2, '0')}',
      id = null,
      light = null,
      activity = null,
      co2 = null,
      tvoc = null,
      tempHumidScore = null,
      worn = null,
      ageMs = null,
      sequence = null;

  MaskData.fromJson(Map<String, dynamic> json, {bool? onlineOverride})
    : slot = (json['slot'] as num?)?.toInt() ?? 0,
      paired = json['paired'] == true,
      online = onlineOverride ?? (json['online'] == true),
      name = (json['name'] as String?)?.trim().isNotEmpty == true
          ? json['name'] as String
          : '面罩 ${(((json['slot'] as num?)?.toInt() ?? 0) + 1).toString().padLeft(2, '0')}',
      id = (json['id'] as num?)?.toInt(),
      light = (json['light_raw'] as num?)?.toInt(),
      activity =
          ((json['activity'] ?? json['activity_level'] ?? json['motion_level'])
                  as num?)
              ?.toInt(),
      co2 = (json['co2_ppm'] as num?)?.toInt(),
      tvoc = (json['tvoc_ppb'] as num?)?.toInt(),
      tempHumidScore = (json['temp_humid_score'] as num?)?.toInt(),
      worn = (json['worn'] as num?)?.toInt(),
      ageMs = (json['age_ms'] as num?)?.toInt(),
      sequence = (json['sequence'] as num?)?.toInt();

  final int slot;
  final bool paired;
  final bool online;
  final String name;
  final int? id;
  final int? light;
  final int? activity;
  final int? co2;
  final int? tvoc;
  final int? tempHumidScore;
  final int? worn;
  final int? ageMs;
  final int? sequence;

  bool get possibleDisconnect =>
      paired && online && ageMs != null && ageMs! > 5000;

  Color get lightColor => !online
      ? const Color(0xFFB7B8B2)
      : switch (light) {
          0 => green,
          1 => yellow,
          2 => red,
          3 => orange,
          _ => const Color(0xFFB7B8B2),
        };
}

class SppLink {
  static const _methods = MethodChannel('vita_air/spp');
  static const _events = EventChannel('vita_air/spp_events');
  final StreamController<Map<String, dynamic>> _controller =
      StreamController<Map<String, dynamic>>.broadcast();
  StreamSubscription<dynamic>? _nativeSub;

  Stream<Map<String, dynamic>> get events => _controller.stream;

  Future<List<Map<String, String>>> bondedDevices() async {
    final rows =
        await _methods.invokeListMethod<dynamic>('bondedDevices') ?? [];
    return rows
        .whereType<Map>()
        .map((row) => row.map((key, value) => MapEntry('$key', '$value')))
        .toList();
  }

  Future<void> openBluetoothSettings() =>
      _methods.invokeMethod<void>('openBluetoothSettings');

  Future<void> connect(String address) async {
    await _nativeSub?.cancel();
    _nativeSub = _events.receiveBroadcastStream().listen(
      (event) {
        if (event is String) {
          try {
            final decoded = jsonDecode(event);
            if (decoded is Map<String, dynamic>) _controller.add(decoded);
          } catch (_) {
            _controller.add({'type': 'error', 'message': '收到無效資料'});
          }
        } else if (event is Map) {
          _controller.add(event.map((key, value) => MapEntry('$key', value)));
        }
      },
      onError: (Object error) {
        _controller.add({'type': 'error', 'message': error.toString()});
      },
    );
    await _methods.invokeMethod<void>('connect', {'address': address});
  }

  Future<void> unpair(int slot, int deviceId) => _methods.invokeMethod<void>(
    'sendCommand',
    {'line': 'UNPAIR $slot $deviceId'},
  );

  Future<void> getAlertConfig() =>
      _methods.invokeMethod<void>('sendCommand', {'line': 'ALERTGET'});

  Future<void> syncHistory() async {
    final epochSeconds = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    await _methods.invokeMethod<void>('sendCommand', {
      'line': 'TIME $epochSeconds',
    });
    await _methods.invokeMethod<void>('sendCommand', {'line': 'HISTGET'});
  }

  Future<void> setAlertConfig({
    required bool enabled,
    required bool yellow,
    required bool orange,
    required bool red,
    required int durationMs,
    required int volume,
    required bool extended,
  }) => _methods.invokeMethod<void>('sendCommand', {
    'line': extended
        ? 'ALERTCFG2 ${enabled ? 1 : 0} ${yellow ? 1 : 0} ${orange ? 1 : 0} ${red ? 1 : 0} $durationMs $volume'
        : 'ALERTCFG ${enabled ? 1 : 0} ${yellow ? 1 : 0} ${red ? 1 : 0} $durationMs',
  });

  Future<void> testAlert(int light) =>
      _methods.invokeMethod<void>('sendCommand', {'line': 'ALERTTEST $light'});

  Future<void> setLoudFrequency(int hz) =>
      _methods.invokeMethod<void>('sendCommand', {'line': 'ALERTFREQ $hz'});
  Future<void> setLoudDuty(int percent) => _methods.invokeMethod<void>(
    'sendCommand',
    {'line': 'ALERTDUTY $percent'},
  );

  Future<void> disconnect() async {
    await _methods.invokeMethod<void>('disconnect');
  }
}

class ManagerHome extends StatefulWidget {
  const ManagerHome({super.key});

  @override
  State<ManagerHome> createState() => _ManagerHomeState();
}

class _ManagerHomeState extends State<ManagerHome> with WidgetsBindingObserver {
  static const _reconnectDelays = <Duration>[
    Duration(seconds: 2),
    Duration(seconds: 4),
    Duration(seconds: 8),
    Duration(seconds: 15),
    Duration(seconds: 30),
  ];

  final SppLink _link = SppLink();
  final EventJournal _journal = EventJournal();
  late final List<MaskData> _masks = List.generate(12, MaskData.new);
  late final StreamSubscription<Map<String, dynamic>> _stream;
  int _tab = 0;
  int _selected = 0;
  bool _connected = false;
  bool _connecting = false;
  bool _alertNotificationsEnabled = true;
  bool _alertConfigLoaded = false;
  bool _buzzerEnabled = true;
  bool _buzzerYellow = true;
  bool _buzzerOrange = true;
  bool _buzzerRed = true;
  int _buzzerDurationMs = 2000;
  int _buzzerVolume = 2;
  bool _buzzerExtended = false;
  int _buzzerLoudHz = 4000;
  bool _buzzerFrequencySupported = false;
  int _buzzerLoudDuty = 25;
  bool _buzzerDutySupported = false;
  DateTime? _lastManagerDataAt;
  bool _managerPossibleDisconnect = false;
  String? _managerName;
  String _managerAddress = '';
  bool _intentionalDisconnect = false;
  bool _autoReconnectEnabled = false;
  bool _reconnecting = false;
  bool _reconnectAttemptInFlight = false;
  int _reconnectAttempt = 0;
  Timer? _reconnectTimer;
  Timer? _maskFreshnessTimer;
  final Map<int, DateTime> _maskSampleTimes = {};
  final Map<int, Map<String, dynamic>> _latestMaskMessages = {};
  int? _historyBootId;
  int? _historyUptimeMs;
  DateTime? _historyAnchorTime;
  String? _lastDataError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _stream = _link.events.listen(_onMessage);
    _journal.addListener(_journalChanged);
    unawaited(_loadAlertNotificationPreference());
    _maskFreshnessTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => _refreshMaskFreshness(),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_connect(openBluetoothSettingsIfMissing: false));
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        !_connected &&
        !_connecting &&
        !_reconnecting) {
      unawaited(_connect(openBluetoothSettingsIfMissing: false));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _reconnectTimer?.cancel();
    _maskFreshnessTimer?.cancel();
    _autoReconnectEnabled = false;
    _stream.cancel();
    _link.disconnect();
    _journal.removeListener(_journalChanged);
    _journal.dispose();
    super.dispose();
  }

  void _onMessage(Map<String, dynamic> message) {
    if (!mounted) return;
    if (message['type'] != 'status' && message['type'] != 'error') {
      _lastManagerDataAt = DateTime.now();
      if (_managerPossibleDisconnect) {
        setState(() => _managerPossibleDisconnect = false);
      }
    }
    if (message['type'] == 'status') {
      final connected = message['connected'] == true;
      final wasConnected = _connected;
      final statusMessage = message['message'] as String? ?? '';
      var shouldReconnect = false;
      if (wasConnected && !connected) {
        _journal.record(
          kind: 'connection',
          title: _intentionalDisconnect ? '已中斷管理器連線' : '管理器藍牙連線中斷',
          name: _managerName ?? 'VitaAir-Manager',
          manager: _managerAddress,
          abnormal: !_intentionalDisconnect,
        );
      }
      if (!wasConnected && connected) {
        _journal.record(
          kind: 'connection',
          title: '管理器已連線',
          name: _managerName ?? 'VitaAir-Manager',
          manager: _managerAddress,
        );
      }
      if (connected) {
        _lastManagerDataAt = DateTime.now();
        _managerPossibleDisconnect = false;
        _reconnectTimer?.cancel();
        _reconnectTimer = null;
        _reconnectAttemptInFlight = false;
        _reconnectAttempt = 0;
        if (!_intentionalDisconnect) _autoReconnectEnabled = true;
        _reconnecting = false;
        _intentionalDisconnect = false;
        unawaited(_link.syncHistory().catchError((_) {}));
      } else if (!wasConnected &&
          _reconnectAttemptInFlight &&
          statusMessage != '已中斷連線') {
        // A retry attempt failed. The synthetic closeSocket status emitted
        // before each attempt is ignored above; the actual failure schedules
        // the next bounded-backoff attempt.
        _reconnectAttemptInFlight = false;
        shouldReconnect = _autoReconnectEnabled && !_intentionalDisconnect;
      } else if (wasConnected && !_intentionalDisconnect) {
        shouldReconnect = _autoReconnectEnabled;
      }
      if (!connected) _journal.resetObservations();
      setState(() {
        _connected = connected;
        if (!connected) _alertConfigLoaded = false;
        if (!_connected) _managerName = null;
      });
      if (shouldReconnect) _scheduleReconnect();
      return;
    }
    if (message['type'] == 'manager') {
      setState(() => _managerName = message['name'] as String? ?? '面罩管理器');
      return;
    }
    if (message['type'] == 'history_begin') {
      _historyBootId = (message['boot_id'] as num?)?.toInt();
      _historyUptimeMs = (message['uptime_ms'] as num?)?.toInt();
      _historyAnchorTime = DateTime.now();
      return;
    }
    if (message['type'] == 'history_entry' || message['type'] == 'event') {
      _importDeviceEvent(message);
      return;
    }
    if (message['type'] == 'history_end') return;
    if (message['type'] == 'alert_config') {
      final ok = message['ok'] != false;
      final duration = (message['duration_ms'] as num?)?.toInt();
      setState(() {
        _alertConfigLoaded = true;
        _buzzerEnabled = message['enabled'] == true;
        _buzzerYellow = message['yellow'] == true;
        _buzzerExtended = message['config_version'] == 2;
        final hz = (message['loud_hz'] as num?)?.toInt();
        _buzzerFrequencySupported = hz != null && hz >= 700 && hz <= 6000;
        if (_buzzerFrequencySupported) {
          _buzzerLoudHz = hz!;
        }
        final duty = (message['loud_duty_percent'] as num?)?.toInt();
        _buzzerDutySupported = duty == 25 || duty == 50;
        if (_buzzerDutySupported) {
          _buzzerLoudDuty = duty!;
        }
        _buzzerOrange = message['orange'] == true;
        _buzzerRed = message['red'] == true;
        final volume = (message['volume'] as num?)?.toInt();
        if (volume != null && volume >= 1 && volume <= 3) {
          _buzzerVolume = volume;
        }
        if (duration != null && duration >= 1000 && duration <= 10000) {
          _buzzerDurationMs = duration;
        }
      });
      if (!ok) _show('ESP32 未能儲存蜂鳴器設定');
      return;
    }
    if (message['type'] == 'alert_test') {
      if (message['ok'] == false) _show('請先開啟聲音提示及對應燈號');
      return;
    }
    if (message['type'] == 'mask') {
      final normalizedMessage = _normalizeMaskMessage(message);
      final mask = MaskData.fromJson(normalizedMessage);
      if (mask.slot < 0 || mask.slot >= _masks.length) return;
      _lastDataError = null;
      final previous = _masks[mask.slot];
      if (!mask.paired) {
        _maskSampleTimes.remove(mask.slot);
        _latestMaskMessages.remove(mask.slot);
        _journal.forget(_managerAddress, previous.id);
      }
      _notifyAlertTransition(previous, mask);
      setState(() => _masks[mask.slot] = mask);
    }
    if (message['type'] == 'command_result' && message['command'] == 'unpair') {
      final slot = (message['slot'] as num?)?.toInt() ?? -1;
      if (message['ok'] == true && slot >= 0 && slot < _masks.length) {
        final mask = _masks[slot];
        if (mask.paired) {
          _journal.forget(_managerAddress, mask.id);
          _journal.record(
            kind: 'unpair',
            title: '已取消配對',
            name: mask.name,
            manager: _managerAddress,
            snapshot: {'id': mask.id, 'slot': slot},
          );
        }
        setState(() => _masks[slot] = MaskData(slot));
        _show('已取消配對；下次需長按管理器按鈕重新配對');
      } else {
        _show('取消配對失敗，請確認裝置仍在名單中');
      }
    }
    if (message['type'] == 'error') {
      final error = message['message'] as String? ?? '資料接收異常';
      if (_lastDataError != error) {
        _lastDataError = error;
        _journal.record(
          kind: 'data',
          title: error,
          name: _managerName ?? 'VitaAir-Manager',
          manager: _managerAddress,
          abnormal: true,
        );
      }
      _show(message['message'] as String? ?? '藍牙連線中斷');
    }
  }

  void _importDeviceEvent(Map<String, dynamic> message) {
    final sequence = (message['event_id'] as num?)?.toInt();
    final slot = (message['slot'] as num?)?.toInt();
    if (sequence == null || slot == null || slot < 0 || slot >= _masks.length) {
      return;
    }
    final kind = message['kind'] as String? ?? 'data';
    final fromLight = (message['from_light'] as num?)?.toInt();
    final toLight = (message['to_light'] as num?)?.toInt();
    final snapshot = message['snapshot'] is Map
        ? Map<String, dynamic>.from(message['snapshot'] as Map)
        : <String, dynamic>{};
    final eventEpoch = (message['time_unix'] as num?)?.toInt();
    final eventBoot = (message['boot_id'] as num?)?.toInt();
    final eventUptime = (message['uptime_ms'] as num?)?.toInt();
    var eventTime = eventEpoch != null && eventEpoch > 0
        ? DateTime.fromMillisecondsSinceEpoch(eventEpoch * 1000)
        : DateTime.now();
    if ((eventEpoch == null || eventEpoch <= 0) &&
        eventBoot == _historyBootId &&
        eventUptime != null &&
        _historyUptimeMs != null &&
        eventUptime <= _historyUptimeMs!) {
      eventTime = (_historyAnchorTime ?? DateTime.now()).subtract(
        Duration(milliseconds: _historyUptimeMs! - eventUptime),
      );
    }
    final title = switch (kind) {
      'light' => '${lightLabel(fromLight)} → ${lightLabel(toLight)}',
      'offline' => '面罩離線',
      'online' => '面罩恢復連線',
      'impact' => '活動等級：撞擊',
      _ => '面罩事件',
    };
    _journal.record(
      kind: kind,
      title: title,
      name: message['name'] as String? ?? '面罩 ${slot + 1}',
      manager: _managerAddress,
      abnormal: message['abnormal'] == true,
      snapshot: snapshot,
      fromLight: fromLight,
      toLight: toLight,
      remoteId: '$_managerAddress/$sequence',
      time: eventTime,
    );
  }

  Map<String, dynamic> _normalizeMaskMessage(Map<String, dynamic> message) {
    final normalized = Map<String, dynamic>.from(message);
    final slot = (message['slot'] as num?)?.toInt();
    if (slot == null || slot < 0 || slot >= _masks.length) return normalized;
    if (message['paired'] != true) {
      normalized['online'] = false;
      _maskSampleTimes.remove(slot);
      _latestMaskMessages.remove(slot);
      return normalized;
    }

    final ageMs = (message['age_ms'] as num?)?.toInt();
    if (ageMs == null || ageMs < 0) {
      _maskSampleTimes.remove(slot);
      _latestMaskMessages[slot] = Map<String, dynamic>.from(message);
      normalized['online'] = message['online'] == true;
      return normalized;
    }

    final now = DateTime.now();
    final sampleTime = now.subtract(Duration(milliseconds: ageMs));
    _maskSampleTimes[slot] = sampleTime;
    _latestMaskMessages[slot] = Map<String, dynamic>.from(message);
    normalized['online'] =
        now.difference(sampleTime) <= _phoneMaskOfflineTimeout;
    return normalized;
  }

  void _refreshMaskFreshness() {
    if (!mounted) return;
    final now = DateTime.now();
    final possible =
        _connected &&
        _lastManagerDataAt != null &&
        now.difference(_lastManagerDataAt!) > const Duration(seconds: 5);
    if (possible != _managerPossibleDisconnect) {
      setState(() => _managerPossibleDisconnect = possible);
    }
    final updates = <int, MaskData>{};
    for (var slot = 0; slot < _masks.length; slot++) {
      final current = _masks[slot];
      final sampleTime = _maskSampleTimes[slot];
      if (!current.paired || sampleTime == null) continue;
      final age = now.difference(sampleTime);
      final online = age <= _phoneMaskOfflineTimeout;
      if (online == current.online &&
          (online && age.inMilliseconds > 5000) == current.possibleDisconnect) {
        continue;
      }

      final snapshot = Map<String, dynamic>.from(
        _latestMaskMessages[slot] ?? const <String, dynamic>{},
      )..['online'] = online;
      snapshot['slot'] = slot;
      snapshot['paired'] = true;
      snapshot['age_ms'] = age.inMilliseconds;
      final updated = MaskData.fromJson(snapshot, onlineOverride: online);
      _notifyAlertTransition(current, updated);
      updates[slot] = updated;
    }
    if (updates.isNotEmpty) {
      setState(() {
        for (final entry in updates.entries) {
          _masks[entry.key] = entry.value;
        }
      });
    }
  }

  void _scheduleReconnect() {
    if (!mounted ||
        !_autoReconnectEnabled ||
        _intentionalDisconnect ||
        _managerAddress.isEmpty ||
        _reconnectTimer != null ||
        _reconnectAttemptInFlight) {
      return;
    }
    final delay =
        _reconnectDelays[_reconnectAttempt < _reconnectDelays.length
            ? _reconnectAttempt
            : _reconnectDelays.length - 1];
    _reconnecting = true;
    setState(() {});
    _reconnectTimer = Timer(delay, () async {
      _reconnectTimer = null;
      if (!mounted || !_autoReconnectEnabled || _intentionalDisconnect) return;
      _reconnectAttemptInFlight = true;
      _reconnectAttempt++;
      try {
        await _link.connect(_managerAddress);
      } catch (_) {
        _reconnectAttemptInFlight = false;
        _scheduleReconnect();
      }
    });
  }

  Future<void> _connect({bool openBluetoothSettingsIfMissing = true}) async {
    if (_connected || _connecting || _reconnecting) return;
    _connecting = true;
    if (mounted) setState(() {});
    try {
      final devices = await _link.bondedDevices();
      if (!mounted) return;
      int priority(Map<String, String> device) {
        final name = (device['name'] ?? '').toLowerCase();
        final normalized = name.replaceAll(RegExp(r'[^a-z0-9]'), '');
        if (normalized == 'vitaairmanager') return 0;
        if (name.contains('vitaair') || name.contains('vita air')) return 1;
        if (name.contains('esp32')) return 2;
        return 3;
      }

      final candidates =
          devices.where((device) => priority(device) < 3).toList()
            ..sort((a, b) => priority(a).compareTo(priority(b)));
      final Map<String, String>? manager = candidates.isEmpty
          ? null
          : candidates.first;
      if (manager == null) {
        if (openBluetoothSettingsIfMissing) {
          await _link.openBluetoothSettings();
        }
        if (mounted && openBluetoothSettingsIfMissing) {
          _show('請在系統藍牙設定配對 VitaAir-Manager');
        }
        return;
      }
      if (_alertNotificationsEnabled) {
        final notificationsEnabled = await AppNotifications.requestPermission();
        if (!notificationsEnabled && mounted) {
          _showNotificationPermissionMessage();
        }
      }
      // A manual connection should arm auto-reconnect once SPP reports success.
      _intentionalDisconnect = false;
      _autoReconnectEnabled = false;
      _reconnectTimer?.cancel();
      _reconnectTimer = null;
      _reconnecting = false;
      _reconnectAttemptInFlight = false;
      _managerAddress = manager['address']!;
      _journal.resetObservations();
      await _link.connect(_managerAddress);
    } on PlatformException catch (e) {
      if (!mounted) return;
      _show(e.message ?? '請開啟藍牙並完成配對');
    } catch (e) {
      if (!mounted) return;
      _show('藍牙連線失敗：$e');
    } finally {
      _connecting = false;
      if (mounted) setState(() {});
    }
  }

  void _show(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _loadAlertNotificationPreference() async {
    final enabled = await AppNotifications.alertsEnabled();
    if (mounted) setState(() => _alertNotificationsEnabled = enabled);
  }

  Future<void> _setAlertNotificationsEnabled(bool enabled) async {
    if (!enabled) {
      final saved = await AppNotifications.setAlertsEnabled(false);
      if (mounted && saved) setState(() => _alertNotificationsEnabled = false);
      return;
    }

    final permissionGranted = await AppNotifications.requestPermission();
    if (!permissionGranted) {
      if (mounted) _showNotificationPermissionMessage();
      return;
    }
    final saved = await AppNotifications.setAlertsEnabled(true);
    if (mounted && saved) setState(() => _alertNotificationsEnabled = true);
  }

  Future<void> _setBuzzerConfig({
    bool? enabled,
    bool? yellow,
    bool? orange,
    bool? red,
    int? durationMs,
    int? volume,
  }) async {
    if (!_connected || !_alertConfigLoaded) {
      _show('請先連線管理器，再調整蜂鳴器');
      return;
    }
    final nextEnabled = enabled ?? _buzzerEnabled;
    final nextYellow = yellow ?? _buzzerYellow;
    final nextOrange = orange ?? _buzzerOrange;
    final nextRed = red ?? _buzzerRed;
    final nextDuration = durationMs ?? _buzzerDurationMs;
    final nextVolume = volume ?? _buzzerVolume;
    setState(() {
      _buzzerEnabled = nextEnabled;
      _buzzerYellow = nextYellow;
      _buzzerOrange = nextOrange;
      _buzzerRed = nextRed;
      _buzzerDurationMs = nextDuration;
      _buzzerVolume = nextVolume;
    });
    try {
      await _link.setAlertConfig(
        enabled: nextEnabled,
        yellow: nextYellow,
        orange: nextOrange,
        red: nextRed,
        durationMs: nextDuration,
        volume: nextVolume,
        extended: _buzzerExtended,
      );
    } on PlatformException catch (error) {
      _show(error.message ?? '蜂鳴器設定傳送失敗，正在重新讀取');
      unawaited(_link.getAlertConfig());
    } catch (_) {
      _show('蜂鳴器設定傳送失敗，正在重新讀取');
      unawaited(_link.getAlertConfig());
    }
  }

  Future<void> _setLoudFrequency(int hz) async {
    if (!_connected || !_alertConfigLoaded || !_buzzerFrequencySupported) {
      return;
    }
    setState(() => _buzzerLoudHz = hz);
    try {
      await _link.setLoudFrequency(hz);
    } catch (_) {
      _show('音調設定未送出，正在重新讀取');
      unawaited(_link.getAlertConfig());
    }
  }

  Future<void> _setLoudDuty(int percent) async {
    if (!_connected || !_alertConfigLoaded || !_buzzerDutySupported) return;
    setState(() => _buzzerLoudDuty = percent);
    try {
      await _link.setLoudDuty(percent);
    } catch (_) {
      _show('波形設定未送出，正在重新讀取');
      unawaited(_link.getAlertConfig());
    }
  }

  void _showNotificationPermissionMessage() {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: const Text('請在手機設定允許「Vita Air」通知'),
          action: SnackBarAction(
            label: '前往設定',
            onPressed: AppNotifications.openNotificationSettings,
          ),
        ),
      );
  }

  void _notifyAlertTransition(MaskData previous, MaskData current) {
    if (!_connected || !current.paired || !current.online) return;
    final level = current.light;
    if (!isAlertLight(level)) return;

    final sameDevice = previous.id == current.id;
    final sameAlert =
        sameDevice &&
        previous.paired &&
        previous.online &&
        previous.light == level;
    if (sameAlert) return;

    final colorName = switch (level) {
      2 => '紅色警示',
      3 => '橘色提醒',
      _ => '黃色提醒',
    };
    final lightName = lightLabel(level);
    final readings = <String>[
      if (current.co2 != null) 'CO₂ ${current.co2} ppm',
      if (current.tvoc != null) 'TVOC ${current.tvoc} ppb',
    ].join(' · ');
    unawaited(
      AppNotifications.showMaskAlert(
        slot: current.slot,
        title: '$colorName · ${current.name}',
        body:
            '${current.name} 狀態轉為$lightName${readings.isEmpty ? '' : '｜$readings'}',
      ),
    );
  }

  void _journalChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _disconnect() async {
    _intentionalDisconnect = true;
    _autoReconnectEnabled = false;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _reconnecting = false;
    _reconnectAttemptInFlight = false;
    if (mounted) setState(() {});
    await _link.disconnect();
  }

  void _openJournal() => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => EventJournalPage(journal: _journal),
    ),
  );

  Future<void> _unpair() async {
    final mask = _masks[_selected];
    if (!_connected || !mask.paired || mask.id == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('取消配對？'),
        content: Text('將從管理器名單移除「${mask.name}」。之後要重新配對，需長按管理器的配對按鈕。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('保留'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('取消配對'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await _link.unpair(mask.slot, mask.id!);
    } on PlatformException catch (error) {
      if (mounted) _show(error.message ?? '取消配對命令傳送失敗');
    } catch (_) {
      if (mounted) _show('取消配對命令傳送失敗');
    }
  }

  void _openMask(int slot) => setState(() {
    _selected = slot;
    _tab = 1;
  });

  @override
  Widget build(BuildContext context) {
    final pages = [_overview(), _details(), _settings()];
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 22,
        title: Text(
          _tab == 1
              ? '面罩詳情'
              : _tab == 2
              ? '設定'
              : 'Vita Air',
          style: const TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.w700,
            letterSpacing: -.35,
          ),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 18),
            child: Center(
              child: InkWell(
                borderRadius: BorderRadius.circular(24),
                onTap: _reconnecting
                    ? null
                    : _connected
                    ? _disconnect
                    : _connect,
                child: _connectionBadge(),
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(top: false, child: pages[_tab]),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 14),
          child: NavigationBar(
            selectedIndex: _tab,
            onDestinationSelected: (value) => setState(() => _tab = value),
            backgroundColor: Colors.white,
            indicatorColor: const Color(0xFFF0F0F0),
            surfaceTintColor: Colors.transparent,
            height: 78,
            destinations: const [
              NavigationDestination(
                icon: Icon(Icons.grid_view_rounded, size: 27),
                label: '總覽',
              ),
              NavigationDestination(
                icon: AppGlyph(AppSymbol.mask, size: 27),
                label: '面罩',
              ),
              NavigationDestination(
                icon: Icon(Icons.settings_outlined, size: 27),
                label: '設定',
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _overview() => CustomScrollView(
    slivers: [
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 22),
        sliver: SliverGrid.builder(
          itemCount: _masks.length,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            mainAxisExtent: 82,
            crossAxisSpacing: 10,
            mainAxisSpacing: 10,
          ),
          itemBuilder: (context, index) => _maskCard(_masks[index]),
        ),
      ),
    ],
  );

  Widget _connectionBadge() => Semantics(
    label: _connected && _managerPossibleDisconnect
        ? '管理器超過五秒未傳資料，可能斷連'
        : _connected
        ? '藍牙已連線，點擊中斷'
        : _reconnecting
        ? '藍牙重新連線中'
        : _connecting
        ? '正在連接藍牙'
        : '藍牙未連線，點擊連接',
    child: SizedBox(
      width: 44,
      height: 44,
      child: Stack(
        alignment: Alignment.center,
        children: [
          const AppGlyph(AppSymbol.bluetooth, size: 25),
          Positioned(
            right: 4,
            top: 5,
            child: Container(
              width: 9,
              height: 9,
              decoration: BoxDecoration(
                color: _connected && _managerPossibleDisconnect
                    ? orange
                    : _connected
                    ? green
                    : _reconnecting
                    ? yellow
                    : _connecting
                    ? yellow
                    : const Color(0xFFB9B9B9),
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 2),
              ),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _maskCard(MaskData mask) => Material(
    color: Colors.white,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
      side: const BorderSide(color: line),
    ),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: () => _openMask(mask.slot),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${mask.slot + 1}'.padLeft(2, '0'),
                    style: const TextStyle(fontSize: 11, color: muted),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    mask.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: ink,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            if (mask.possibleDisconnect)
              const Padding(
                padding: EdgeInsets.only(right: 6),
                child: Tooltip(
                  message: '超過五秒未收到面罩資料，可能斷連',
                  child: Icon(Icons.link_off_rounded, size: 18, color: muted),
                ),
              ),
            Semantics(
              label: !mask.online
                  ? '離線'
                  : switch (mask.light) {
                      0 => '綠燈',
                      1 => '黃燈',
                      2 => '紅燈',
                      3 => '橘燈',
                      _ => '未知',
                    },
              child: Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: mask.lightColor,
                  shape: BoxShape.circle,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
  Widget _details() {
    final mask = _masks[_selected];
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
      children: [
        Row(
          children: [
            Expanded(
              child: DropdownButtonFormField<int>(
                key: ValueKey(_selected),
                initialValue: _selected,
                isExpanded: true,
                decoration: InputDecoration(
                  filled: true,
                  fillColor: Colors.white,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 13,
                    vertical: 12,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(13),
                    borderSide: const BorderSide(color: line),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(13),
                    borderSide: const BorderSide(color: line),
                  ),
                ),
                items: _masks
                    .map(
                      (m) => DropdownMenuItem(
                        value: m.slot,
                        child: Text(
                          m.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(),
                onChanged: (slot) {
                  if (slot != null) setState(() => _selected = slot);
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        _statusCard(mask),
        const SizedBox(height: 21),
        Row(
          children: [
            const Expanded(
              child: Text(
                '感測資料',
                style: TextStyle(
                  color: muted,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: '分級說明',
              icon: const Icon(
                Icons.info_outline_rounded,
                size: 18,
                color: muted,
              ),
              onPressed: () => showDialog<void>(
                context: context,
                builder: (context) => AlertDialog(
                  title: const Text('分級說明'),
                  content: const Text(
                    'eCO₂ 是空氣品質感測器推算的等效 CO₂，並非直接量測。TVOC 顏色依 ENS160 的 UBA 等級對照；溫濕度依封包 0–3 分對應。這些分級供趨勢參考，不是個人暴露或安全警報。',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('知道了'),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 9),
        Row(
          children: [
            Expanded(
              child: _metric(
                'eCO₂',
                Icons.air,
                mask.co2 == null || mask.co2! < 400 || mask.co2! >= 65535
                    ? '—'
                    : '${mask.co2}',
                'ppm',
                grade: _eco2Grade(mask.co2),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _metric(
                'TVOC',
                Icons.water_drop_outlined,
                mask.tvoc == null || mask.tvoc! >= 65535 ? '—' : '${mask.tvoc}',
                'ppb',
                grade: _tvocGrade(mask.tvoc),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: _metric(
                '溫濕度評分',
                Icons.thermostat_outlined,
                mask.tempHumidScore == null ||
                        mask.tempHumidScore! < 0 ||
                        mask.tempHumidScore! > 3
                    ? '—'
                    : '${mask.tempHumidScore}',
                '分',
                grade: _scoreGrade(mask.tempHumidScore),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(child: _wearMetric(mask.worn)),
          ],
        ),
        const SizedBox(height: 10),
        _activity(mask.activity),
      ],
    );
  }

  Widget _statusCard(MaskData mask) {
    final text = !mask.paired
        ? '未配對'
        : !mask.online
        ? '離線'
        : switch (mask.light) {
            0 => '綠燈',
            1 => '黃燈',
            2 => '紅燈',
            3 => '橘燈',
            _ => '未知',
          };
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: line),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: mask.lightColor,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  text,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: ink,
                  ),
                ),
                if (mask.possibleDisconnect)
                  const Text(
                    '可能斷連',
                    style: TextStyle(fontSize: 12, color: muted),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _metric(
    String title,
    IconData icon,
    String value,
    String unit, {
    _ReadingGrade? grade,
  }) => Container(
    height: 105,
    padding: const EdgeInsets.all(13),
    decoration: BoxDecoration(
      color: Colors.white,
      border: Border.all(color: line),
      borderRadius: BorderRadius.circular(15),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 16, color: muted),
            const SizedBox(width: 6),
            Text(title, style: const TextStyle(fontSize: 12, color: muted)),
          ],
        ),
        const Spacer(),
        Text.rich(
          TextSpan(
            text: value,
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w700,
              color: grade?.color ?? ink,
            ),
            children: [
              TextSpan(
                text: ' $unit',
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w400,
                  color: muted,
                ),
              ),
            ],
          ),
        ),
        if (grade != null) ...[
          const SizedBox(height: 4),
          Text(
            grade.label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: grade.color,
            ),
          ),
        ],
      ],
    ),
  );

  Widget _wearMetric(int? worn) {
    final isWorn = worn == 1;
    final known = worn == 0 || worn == 1;
    final color = !known
        ? muted
        : isWorn
        ? green
        : const Color(0xFF8A8A8A);
    return Container(
      height: 105,
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: line),
        borderRadius: BorderRadius.circular(15),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.masks_outlined, size: 16, color: muted),
              SizedBox(width: 6),
              Text('配戴', style: TextStyle(fontSize: 12, color: muted)),
            ],
          ),
          const Spacer(),
          Row(
            children: [
              Icon(
                known
                    ? (isWorn
                          ? Icons.check_circle_rounded
                          : Icons.remove_circle_outline_rounded)
                    : Icons.help_outline_rounded,
                size: 19,
                color: color,
              ),
              const SizedBox(width: 7),
              Text(
                !known
                    ? '未知'
                    : isWorn
                    ? '配戴中'
                    : '未戴',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: color,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _activity(int? value) {
    const labels = ['靜止', '輕度', '中度', '高度', '撞擊'];
    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: line),
        borderRadius: BorderRadius.circular(15),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  '活動等級',
                  style: TextStyle(fontSize: 12, color: muted),
                ),
              ),
              Text(
                value == null || value < 0 || value > 4
                    ? '—'
                    : '${labels[value]}  $value / 4',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: ink,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: List.generate(
              5,
              (i) => Expanded(
                child: Container(
                  margin: EdgeInsets.only(right: i == 4 ? 0 : 5),
                  padding: const EdgeInsets.symmetric(vertical: 9),
                  decoration: BoxDecoration(
                    color: value == i ? ink : const Color(0xFFF6F6F6),
                    border: Border.all(color: value == i ? ink : line),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Column(
                    children: [
                      Text(
                        '$i',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: value == i ? Colors.white : ink,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _settings() => ListView(
    padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
    children: [
      const Text(
        '連線',
        style: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: muted,
        ),
      ),
      const SizedBox(height: 12),
      Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          border: Border.all(color: line),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            const AppGlyph(AppSymbol.bluetooth, size: 28),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _managerName ?? 'VitaAir-Manager',
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 16,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _connected
                        ? (_managerPossibleDisconnect
                              ? '可能斷連 · 超過 5 秒無資料'
                              : '已連線')
                        : _reconnecting
                        ? '重新連線中'
                        : _connecting
                        ? '正在連線'
                        : '未連線',
                    style: const TextStyle(color: muted, fontSize: 13),
                  ),
                ],
              ),
            ),
            Container(
              width: 9,
              height: 9,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: _connected && _managerPossibleDisconnect
                    ? orange
                    : _connected
                    ? green
                    : _reconnecting
                    ? yellow
                    : _connecting
                    ? yellow
                    : const Color(0xFFB9B9B9),
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      FilledButton(
        onPressed: (_reconnecting || _connecting) && !_connected
            ? null
            : _connected
            ? _disconnect
            : _connect,
        style: FilledButton.styleFrom(
          minimumSize: const Size(double.infinity, 50),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        child: Text(
          _connected
              ? '中斷連線'
              : _reconnecting
              ? '重新連線中…'
              : _connecting
              ? '正在連線…'
              : '連接管理器',
        ),
      ),
      const SizedBox(height: 36),
      const Text(
        '面罩配對',
        style: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: muted,
        ),
      ),
      const SizedBox(height: 12),
      if (_masks.any((mask) => mask.paired)) ...[
        DropdownButtonFormField<int>(
          key: ValueKey('unpair-$_selected-${_masks[_selected].paired}'),
          initialValue: _masks[_selected].paired ? _selected : null,
          isExpanded: true,
          hint: const Text('選擇面罩'),
          decoration: InputDecoration(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 14,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: line),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: line),
            ),
          ),
          items: _masks
              .where((mask) => mask.paired)
              .map(
                (mask) => DropdownMenuItem(
                  value: mask.slot,
                  child: Text(
                    '${mask.slot + 1} · ${mask.name}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              )
              .toList(),
          onChanged: (slot) {
            if (slot != null) setState(() => _selected = slot);
          },
        ),
        const SizedBox(height: 14),
        FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor: ink,
            foregroundColor: Colors.white,
            minimumSize: const Size(double.infinity, 50),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          onPressed: _connected && _masks[_selected].paired ? _unpair : null,
          icon: const Icon(Icons.link_off_rounded, size: 20),
          label: const Text('取消配對'),
        ),
      ] else
        const Text('尚無已配對面罩', style: TextStyle(color: muted)),
      const SizedBox(height: 36),
      const Text(
        '管理器蜂鳴器',
        style: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: muted,
        ),
      ),
      const SizedBox(height: 12),
      Container(
        decoration: BoxDecoration(
          border: Border.all(color: line),
          borderRadius: BorderRadius.circular(14),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            SwitchListTile.adaptive(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 18,
                vertical: 2,
              ),
              secondary: const Icon(Icons.volume_up_outlined, color: ink),
              title: const Text(
                '聲音提示',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                _buzzerEnabled ? '依燈號播放提示音' : '已靜音',
                style: const TextStyle(color: muted),
              ),
              value: _buzzerEnabled,
              activeTrackColor: ink,
              onChanged: _alertConfigLoaded
                  ? (value) => _setBuzzerConfig(enabled: value)
                  : null,
            ),
            const Divider(height: 1, indent: 18, endIndent: 18),
            SwitchListTile.adaptive(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 18,
                vertical: 0,
              ),
              title: const Text('黃色燈號'),
              subtitle: const Text('黃燈時鳴叫', style: TextStyle(color: muted)),
              value: _buzzerYellow,
              activeTrackColor: ink,
              onChanged: _alertConfigLoaded
                  ? (value) => _setBuzzerConfig(yellow: value)
                  : null,
            ),
            SwitchListTile.adaptive(
              contentPadding: const EdgeInsets.symmetric(horizontal: 18),
              title: const Text('橘色燈號'),
              value: _buzzerOrange,
              activeTrackColor: ink,
              onChanged: _alertConfigLoaded && _buzzerExtended
                  ? (value) => _setBuzzerConfig(orange: value)
                  : null,
            ),
            SwitchListTile.adaptive(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 18,
                vertical: 0,
              ),
              title: const Text('紅色燈號'),
              subtitle: const Text('紅燈時鳴叫', style: TextStyle(color: muted)),
              value: _buzzerRed,
              activeTrackColor: ink,
              onChanged: _alertConfigLoaded
                  ? (value) => _setBuzzerConfig(red: value)
                  : null,
            ),
            const Divider(height: 1, indent: 18, endIndent: 18),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 8),
              child: Column(
                children: [
                  const Align(
                    alignment: Alignment.centerLeft,
                    child: Text('提示音量'),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<int>(
                      segments: const [
                        ButtonSegment(value: 1, label: Text('小')),
                        ButtonSegment(value: 2, label: Text('中')),
                        ButtonSegment(value: 3, label: Text('大')),
                      ],
                      selected: {_buzzerVolume},
                      onSelectionChanged: _alertConfigLoaded && _buzzerExtended
                          ? (values) => _setBuzzerConfig(volume: values.first)
                          : null,
                    ),
                  ),
                  const SizedBox(height: 20),
                  if (_buzzerFrequencySupported) ...[
                    Row(
                      children: [
                        const Expanded(child: Text('大聲音調')),
                        DropdownButton<int>(
                          value: _buzzerLoudHz,
                          items: [
                            for (final hz in {
                              700,
                              800,
                              900,
                              for (int hz = 1000; hz <= 6000; hz += 500) hz,
                              _buzzerLoudHz,
                            })
                              DropdownMenuItem(
                                value: hz,
                                child: Text(
                                  hz < 1000
                                      ? '$hz Hz'
                                      : '${(hz / 1000).toStringAsFixed(1)} kHz',
                                ),
                              ),
                          ],
                          onChanged: _connected && _alertConfigLoaded
                              ? (hz) {
                                  if (hz != null) _setLoudFrequency(hz);
                                }
                              : null,
                        ),
                      ],
                    ),
                    const Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        '選「大」，換音調再試聽，找最響的一檔。',
                        style: TextStyle(color: muted, fontSize: 12),
                      ),
                    ),
                    const SizedBox(height: 20),
                  ],
                  if (_buzzerDutySupported) ...[
                    const Align(
                      alignment: Alignment.centerLeft,
                      child: Text('大聲波形'),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<int>(
                        segments: const [
                          ButtonSegment(value: 25, label: Text('25%')),
                          ButtonSegment(value: 50, label: Text('50%')),
                        ],
                        selected: {_buzzerLoudDuty},
                        onSelectionChanged: _connected && _alertConfigLoaded
                            ? (values) => _setLoudDuty(values.first)
                            : null,
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        '固定音調試聽兩種波形，選較響的一種。',
                        style: TextStyle(fontSize: 12, color: muted),
                      ),
                    ),
                    const SizedBox(height: 20),
                  ],
                  Row(
                    children: [
                      const Expanded(child: Text('鳴叫時間')),
                      Text(
                        '${_buzzerDurationMs ~/ 1000} 秒',
                        style: const TextStyle(
                          color: muted,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                  Slider(
                    min: 1,
                    max: 10,
                    divisions: 9,
                    value: (_buzzerDurationMs / 1000).clamp(1, 10).toDouble(),
                    onChanged: _alertConfigLoaded
                        ? (value) => setState(
                            () => _buzzerDurationMs = value.round() * 1000,
                          )
                        : null,
                    onChangeEnd: _alertConfigLoaded
                        ? (value) =>
                              _setBuzzerConfig(durationMs: value.round() * 1000)
                        : null,
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      _alertConfigLoaded
                          ? '設定會儲存在 ESP32'
                          : _connected
                          ? '正在讀取 ESP32 設定…'
                          : '連線管理器後可調整',
                      style: const TextStyle(color: muted, fontSize: 12),
                    ),
                  ),
                  if (_buzzerExtended)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Row(
                        children: [
                          for (final entry in const {
                            1: '黃燈試聽',
                            3: '橘燈試聽',
                            2: '紅燈試聽',
                          }.entries)
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 2,
                                ),
                                child: OutlinedButton(
                                  onPressed:
                                      _connected &&
                                          _buzzerEnabled &&
                                          (entry.key == 1
                                              ? _buzzerYellow
                                              : entry.key == 3
                                              ? _buzzerOrange
                                              : _buzzerRed)
                                      ? () async {
                                          try {
                                            await _link.testAlert(entry.key);
                                          } catch (_) {
                                            _show('試聽指令傳送失敗');
                                          }
                                        }
                                      : null,
                                  style: OutlinedButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 2,
                                    ),
                                  ),
                                  child: Text(
                                    entry.value,
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 36),
      const Text(
        '通知',
        style: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: muted,
        ),
      ),
      const SizedBox(height: 12),
      Material(
        color: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: line),
        ),
        clipBehavior: Clip.antiAlias,
        child: SwitchListTile.adaptive(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 18,
            vertical: 4,
          ),
          secondary: const Icon(Icons.notifications_outlined, color: ink),
          title: const Text(
            '燈號警示',
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
          subtitle: Text(
            _alertNotificationsEnabled ? '黃燈、橘燈或紅燈狀態改變時通知' : '已關閉燈號通知',
            style: const TextStyle(color: muted),
          ),
          value: _alertNotificationsEnabled,
          activeTrackColor: ink,
          onChanged: _setAlertNotificationsEnabled,
        ),
      ),
      const SizedBox(height: 36),
      const Text(
        '記錄',
        style: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: muted,
        ),
      ),
      const SizedBox(height: 12),
      Material(
        color: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: line),
        ),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 18,
            vertical: 6,
          ),
          leading: const Icon(Icons.history_outlined, color: ink),
          title: const Text(
            '事件記錄',
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
          subtitle: _journal.error == null
              ? null
              : Text(_journal.error!, style: const TextStyle(color: red)),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${_journal.entries.length}',
                style: const TextStyle(color: muted),
              ),
              const SizedBox(width: 8),
              const Icon(Icons.chevron_right_rounded, color: muted),
            ],
          ),
          onTap: _openJournal,
        ),
      ),
    ],
  );
}
