import 'package:flutter/material.dart';

import 'event_journal.dart';

class EventJournalPage extends StatefulWidget {
  const EventJournalPage({super.key, required this.journal});
  final EventJournal journal;

  @override
  State<EventJournalPage> createState() => _EventJournalPageState();
}

enum _JournalFilter { all, light, abnormal, disconnect }

class _EventJournalPageState extends State<EventJournalPage> {
  _JournalFilter _filter = _JournalFilter.all;
  static const _muted = Color(0xFF747474);

  bool _matchesFilter(JournalEntry event) => switch (_filter) {
    _JournalFilter.all => true,
    _JournalFilter.light => event.kind == 'light',
    _JournalFilter.disconnect => const {
      'connection',
      'offline',
      'online',
    }.contains(event.kind),
    // Keep light transitions and connection changes in their own categories.
    _JournalFilter.abnormal =>
      event.abnormal &&
          event.kind != 'light' &&
          !const {'connection', 'offline', 'online'}.contains(event.kind),
  };

  String _day(DateTime time) {
    final local = time.toLocal();
    return '${local.year}/${_two(local.month)}/${_two(local.day)}';
  }

  String _two(int value) => value.toString().padLeft(2, '0');
  String _time(DateTime time) {
    final local = time.toLocal();
    return '${_two(local.hour)}:${_two(local.minute)}:${_two(local.second)}';
  }

  Color _color(JournalEntry event) => switch (event.toLight) {
    0 => const Color(0xFF438B67),
    1 => const Color(0xFFD0A347),
    2 => const Color(0xFFC93636),
    3 => const Color(0xFFE2843A),
    _ => event.abnormal ? const Color(0xFFC93636) : _muted,
  };

  IconData _icon(JournalEntry event) => switch (event.kind) {
    'light' => Icons.circle,
    'offline' => Icons.wifi_off_rounded,
    'online' => Icons.wifi_rounded,
    'impact' => Icons.warning_amber_rounded,
    'unpair' => Icons.link_off_rounded,
    'connection' => Icons.bluetooth_rounded,
    _ => Icons.error_outline_rounded,
  };

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('事件記錄')),
    body: SafeArea(
      child: AnimatedBuilder(
        animation: widget.journal,
        builder: (context, _) {
          final entries = widget.journal.entries.where(_matchesFilter).toList();
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                child: SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<_JournalFilter>(
                    showSelectedIcon: false,
                    style: ButtonStyle(
                      backgroundColor: WidgetStateProperty.resolveWith(
                        (states) => states.contains(WidgetState.selected)
                            ? const Color(0xFF202020)
                            : Colors.white,
                      ),
                      foregroundColor: WidgetStateProperty.resolveWith(
                        (states) => states.contains(WidgetState.selected)
                            ? Colors.white
                            : const Color(0xFF202020),
                      ),
                    ),
                    segments: const [
                      ButtonSegment(
                        value: _JournalFilter.all,
                        label: Text('全部'),
                      ),
                      ButtonSegment(
                        value: _JournalFilter.light,
                        label: Text('燈號'),
                      ),
                      ButtonSegment(
                        value: _JournalFilter.abnormal,
                        label: Text('異常'),
                      ),
                      ButtonSegment(
                        value: _JournalFilter.disconnect,
                        label: Text('斷連'),
                      ),
                    ],
                    selected: {_filter},
                    onSelectionChanged: (value) =>
                        setState(() => _filter = value.single),
                  ),
                ),
              ),
              if (widget.journal.error != null)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 8,
                  ),
                  child: Text(
                    widget.journal.error!,
                    style: const TextStyle(color: Color(0xFFC93636)),
                  ),
                ),

              Expanded(
                child: entries.isEmpty
                    ? const Center(
                        child: Text('尚無事件記錄', style: TextStyle(color: _muted)),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                        itemCount: entries.length,
                        itemBuilder: (context, index) {
                          final event = entries[index];
                          final newDay =
                              index == 0 ||
                              _day(entries[index - 1].time) != _day(event.time);
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (newDay)
                                Padding(
                                  padding: const EdgeInsets.only(
                                    top: 12,
                                    bottom: 10,
                                  ),
                                  child: Text(
                                    _day(event.time),
                                    style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      color: _muted,
                                    ),
                                  ),
                                ),
                              Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: Material(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(14),
                                  clipBehavior: Clip.antiAlias,
                                  child: ListTile(
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 5,
                                    ),
                                    leading: Icon(
                                      _icon(event),
                                      size: event.kind == 'light' ? 24 : 23,
                                      color: _color(event),
                                    ),
                                    title: Text(
                                      event.title,
                                      style: const TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    subtitle: Text(
                                      event.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    trailing: Text(
                                      _time(event.time),
                                      style: const TextStyle(
                                        fontSize: 11,
                                        color: _muted,
                                      ),
                                    ),
                                    onTap: () => _details(event),
                                  ),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ),
    ),
  );

  void _details(JournalEntry event) {
    final snapshot = event.snapshot;
    String number(String field, int max, [String unit = '']) {
      final value = snapshot[field];
      return value is num && value >= 0 && value <= max ? '$value$unit' : '—';
    }

    final activity =
        snapshot['activity'] ??
        snapshot['activity_level'] ??
        snapshot['motion_level'];
    const activities = ['靜止', '輕', '中', '高', '撞擊'];
    final rows = <String, String>{
      '觀測時間': '${_day(event.time)} ${_time(event.time)}',
      '管理器': event.manager.isEmpty ? '—' : event.manager,
      if (snapshot['id'] != null) '面罩 ID': '${snapshot['id']}',
      if (snapshot.containsKey('light_raw'))
        '燈號': lightLabel((snapshot['light_raw'] as num?)?.toInt()),
      if (snapshot.containsKey('light_raw'))
        '活動等級': activity is int && activity >= 0 && activity <= 4
            ? '${activities[activity]}（$activity）'
            : '—',
      if (snapshot.containsKey('light_raw'))
        'eCO₂': number('co2_ppm', 65534, ' ppm'),
      if (snapshot.containsKey('light_raw'))
        'TVOC': number('tvoc_ppb', 65534, ' ppb'),
      if (snapshot.containsKey('light_raw'))
        '溫濕度評分': number('temp_humid_score', 3),
      if (snapshot.containsKey('light_raw'))
        '配戴狀態': snapshot['worn'] == 1
            ? '已配戴'
            : snapshot['worn'] == 0
            ? '未配戴'
            : '—',
    };
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 4, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                event.title,
                style: const TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              Text(event.name, style: const TextStyle(color: _muted)),
              const SizedBox(height: 18),
              ...rows.entries.map(
                (row) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 100,
                        child: Text(
                          row.key,
                          style: const TextStyle(color: _muted),
                        ),
                      ),
                      Expanded(
                        child: Text(row.value, textAlign: TextAlign.right),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
