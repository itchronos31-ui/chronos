import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models.dart';
import '../repo.dart';
import '../widgets.dart';
import 'clock_wifi_screen.dart';

/// Admin: the clock's live status (from its check-ins), lab name, clock settings and the
/// speaker test. Settings are stored in Supabase; the clock picks them up within ~15 seconds.
class DeviceScreen extends StatefulWidget {
  const DeviceScreen({super.key});

  @override
  State<DeviceScreen> createState() => _DeviceScreenState();
}

class _DeviceScreenState extends State<DeviceScreen> {
  List<DeviceInfo> _devices = const [];
  DeviceSettings? _settings;
  final _labCtrl = TextEditingController();
  String? _error;
  Timer? _poll;
  double? _brightness; // slider values while dragging
  double? _volume;

  @override
  void initState() {
    super.initState();
    _load(full: true);
    _poll = Timer.periodic(const Duration(seconds: 10), (_) => _load());
  }

  @override
  void dispose() {
    _poll?.cancel();
    _labCtrl.dispose();
    super.dispose();
  }

  Future<void> _load({bool full = false}) async {
    try {
      final devices = await Repo.devices();
      final settings = await Repo.deviceSettings();
      if (!mounted) return;
      setState(() {
        _devices = devices;
        _settings = settings;
        _error = null;
        if (full) _labCtrl.text = settings.labName;
      });
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    }
  }

  Future<void> _updateSettings(Map<String, dynamic> patch) async {
    await runWithFeedback(
      context,
      () => Repo.updateDeviceSettings(patch),
      success: 'Saved, the clock applies it within 15 seconds',
    );
    await _load();
  }

  static String _tzLabel(int m) {
    final sign = m < 0 ? '-' : '+';
    final a = m.abs();
    return 'UTC$sign${a ~/ 60}:${two(a % 60)}';
  }

  @override
  Widget build(BuildContext context) {
    final s = _settings;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Device'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: () => _load(full: true),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _error != null && s == null
          ? EmptyState(icon: Icons.cloud_off, text: _error!)
          : s == null
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: () => _load(full: true),
              child: ListView(
                padding: const EdgeInsets.all(12),
                children: [
                  if (_devices.isEmpty)
                    const Card(
                      child: ListTile(
                        leading: Icon(Icons.info_outline),
                        title: Text('No clock registered'),
                        subtitle: Text(
                          'Add a row to the devices table (see README).',
                        ),
                      ),
                    ),
                  for (final d in _devices) _StatusCard(device: d),
                  _section(context, 'Wi-Fi', [
                    OutlinedButton.icon(
                      icon: const Icon(Icons.wifi),
                      label: const Text('Change clock Wi-Fi'),
                      onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) => ClockWifiScreen(
                            clockOnline: _devices.any((d) => d.online),
                          ),
                        ),
                      ),
                    ),
                  ]),
                  _section(context, 'Lab name (clock footer)', [
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _labCtrl,
                            maxLength: 10,
                            textCapitalization: TextCapitalization.characters,
                            decoration: const InputDecoration(
                              labelText: 'Lab name',
                              border: OutlineInputBorder(),
                              counterText: '',
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton.tonal(
                          onPressed: () {
                            final name = _labCtrl.text.trim().toUpperCase();
                            if (name.isEmpty || name == s.labName) return;
                            runWithFeedback(
                              context,
                              () => Repo.renameLab(name),
                              success: 'Lab renamed',
                            );
                          },
                          child: const Text('Save'),
                        ),
                      ],
                    ),
                  ]),
                  _section(context, 'Clock', [
                    DropdownButtonFormField<int>(
                      initialValue: s.tzMinutes,
                      decoration: const InputDecoration(
                        labelText: 'Timezone',
                        border: OutlineInputBorder(),
                      ),
                      items: [
                        for (var m = -720; m <= 840; m += 15)
                          DropdownMenuItem(value: m, child: Text(_tzLabel(m))),
                      ],
                      onChanged: (v) {
                        if (v != null && v != s.tzMinutes) {
                          _updateSettings({'tz_minutes': v});
                        }
                      },
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('12-hour format'),
                      value: s.use12h,
                      onChanged: (v) => _updateSettings({'use_12h': v}),
                    ),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.phone_android),
                      label: const Text('Set clock to this phone\'s time'),
                      onPressed: () => runWithFeedback(
                        context,
                        () => Repo.setClockToPhoneTime(s.tzMinutes),
                        success: 'Sent, the clock updates within 15 seconds',
                      ),
                    ),
                    const Text(
                      'Only needed without GPS lock; the clock also needs its RTC battery.',
                      style: TextStyle(fontSize: 12),
                    ),
                  ]),
                  _section(context, 'Display & sound', [
                    Text(
                      'Brightness: ${(_brightness ?? s.brightness.toDouble()).round()}',
                    ),
                    Slider(
                      min: 1,
                      max: 255,
                      value: _brightness ?? s.brightness.toDouble(),
                      onChanged: (v) => setState(() => _brightness = v),
                      onChangeEnd: (v) async {
                        await _updateSettings({'brightness': v.round()});
                        if (mounted) setState(() => _brightness = null);
                      },
                    ),
                    Text(
                      'Volume: ${(_volume ?? s.volume.toDouble()).round()}%',
                    ),
                    Slider(
                      min: 0,
                      max: 100,
                      divisions: 20,
                      value: _volume ?? s.volume.toDouble(),
                      onChanged: (v) => setState(() => _volume = v),
                      onChangeEnd: (v) async {
                        await _updateSettings({'volume': v.round()});
                        if (mounted) setState(() => _volume = null);
                      },
                    ),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.volume_up),
                      label: const Text('Test speaker'),
                      onPressed: () => runWithFeedback(
                        context,
                        Repo.testSpeaker,
                        success: 'Sent, the speaker plays within 15 seconds',
                      ),
                    ),
                  ]),
                ],
              ),
            ),
    );
  }

  Widget _section(BuildContext context, String title, List<Widget> children) =>
      Card(
        margin: const EdgeInsets.only(top: 12),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 12),
              ...children,
            ],
          ),
        ),
      );
}

class _StatusCard extends StatelessWidget {
  final DeviceInfo device;
  const _StatusCard({required this.device});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final st = device.status;
    final online = device.online;
    String v(String k) => st[k]?.toString() ?? '-';
    final rows = <(String, String)>[
      ('Clock time', v('time')),
      ('Time source', '${v('source')} (GPS ${v('gps')}, ${v('sats')} sats)'),
      ('RTC', st['rtc'] == true ? 'Found' : 'Missing'),
      ('Wi-Fi', '${v('ssid')}  ${v('ip')}  (${v('rssi')} dBm)'),
      ('Brightness / volume', '${v('brightness')} / ${v('volume')}%'),
      ('Firmware', v('fw')),
      ('Uptime', st['uptime'] is int ? _uptime(st['uptime'] as int) : '-'),
    ];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.circle,
                  size: 12,
                  color: online ? Colors.green : cs.error,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    device.name.isNotEmpty ? device.name : device.id,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                Text(
                  online ? 'Online' : 'Offline',
                  style: TextStyle(color: online ? Colors.green : cs.error),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              device.lastSeen == null
                  ? 'Never checked in'
                  : 'Last check-in ${DateFormat('MMM d, h:mm:ss a').format(device.lastSeen!)}',
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
            ),
            const Divider(height: 20),
            for (final r in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 140,
                      child: Text(
                        r.$1,
                        style: TextStyle(color: cs.onSurfaceVariant),
                      ),
                    ),
                    Expanded(child: Text(r.$2)),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  static String _uptime(int s) {
    final d = s ~/ 86400, h = (s % 86400) ~/ 3600, m = (s % 3600) ~/ 60;
    return d > 0 ? '${d}d ${h}h ${m}m' : '${h}h ${m}m';
  }
}
