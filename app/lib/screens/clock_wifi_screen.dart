import 'package:flutter/material.dart';

import '../clock_wifi.dart';
import '../models.dart';
import '../repo.dart';
import '../widgets.dart';

/// Admin: gives the clock a different Wi-Fi network, standing next to it. Joins the clock's
/// setup network, shows what the clock can see, sends the choice, then waits for the clock to
/// check in again.
class ClockWifiScreen extends StatefulWidget {
  /// The clock is checking in, so it can be asked to open its setup network. An offline clock
  /// opens it by itself.
  final bool clockOnline;
  final ClockWifi? wifi; // for tests
  const ClockWifiScreen({super.key, required this.clockOnline, this.wifi});

  @override
  State<ClockWifiScreen> createState() => _ClockWifiScreenState();
}

class _ClockWifiScreenState extends State<ClockWifiScreen> {
  late final ClockWifi _wifi = widget.wifi ?? ClockWifi();
  final _setupPass = TextEditingController();
  final _ssid = TextEditingController();
  final _pass = TextEditingController();
  List<WifiNetwork>? _networks; // null = not connected to the clock yet
  String? _busy; // what is happening now
  String? _error;
  bool _showPass = false;
  bool _done = false;

  @override
  void dispose() {
    _wifi.disconnect();
    _setupPass.dispose();
    _ssid.dispose();
    _pass.dispose();
    super.dispose();
  }

  Future<void> _run(String what, Future<void> Function() action) async {
    setState(() {
      _busy = what;
      _error = null;
    });
    try {
      await action();
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  void _connect() {
    if (_setupPass.text.length < 8) {
      setState(() => _error = 'The setup password has at least 8 characters');
      return;
    }
    _run(
      'Looking for the clock. This can take a minute; if Android asks, choose '
      '${ClockWifi.setupSsid}.',
      () async {
        if (widget.clockOnline) await Repo.openClockSetup();
        await _wifi.connect(_setupPass.text);
        final n = await _wifi.networks();
        if (mounted) setState(() => _networks = n);
      },
    );
  }

  void _rescan() => _run('Scanning...', () async {
    final n = await _wifi.networks();
    if (mounted) setState(() => _networks = n);
  });

  void _send() {
    final ssid = _ssid.text, pass = _pass.text;
    final problem = wifiProblem(ssid, pass);
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    _run('The clock is joining $ssid...', () async {
      final sentAt = DateTime.now();
      if (!await _wifi.send(ssid, pass)) {
        throw AppError(
          'The clock could not join $ssid. Check the password and try again.',
        );
      }
      await _wifi.disconnect(); // the phone goes back to its own internet
      if (mounted) {
        setState(() => _busy = 'Waiting for the clock to check in...');
      }
      if (!await _clockIsBack(ssid, sentAt)) {
        if (mounted) setState(() => _networks = null);
        throw AppError(
          'The clock has not come online through $ssid yet. Check the password and that '
          'the network has internet, then look at the Device tab. If it stays offline, set it up again.',
        );
      }
      if (mounted) setState(() => _done = true);
    });
  }

  /// A check-in counts only if it came through the new network.
  Future<bool> _clockIsBack(String ssid, DateTime sentAt) async {
    if (Repo.isDemo) return true;
    for (var i = 0; i < 15 && mounted; i++) {
      await Future<void>.delayed(const Duration(seconds: 4));
      try {
        final List<DeviceInfo> all = await Repo.devices();
        if (all.any(
          (d) =>
              d.status['ssid'] == ssid &&
              (d.lastSeen?.isAfter(sentAt) ?? false),
        )) {
          return true;
        }
      } catch (_) {
        /* the phone may still be switching networks */
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Clock Wi-Fi')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_busy != null) ...[
            const LinearProgressIndicator(),
            const SizedBox(height: 12),
            Text(_busy!),
            const SizedBox(height: 16),
          ],
          if (_error != null) ...[
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
            const SizedBox(height: 16),
          ],
          if (_done)
            EmptyState(
              icon: Icons.wifi,
              text: 'Done. The clock is online through ${_ssid.text}.',
            )
          else if (_networks == null)
            ..._connectStep()
          else
            ..._networkStep(_networks!),
        ],
      ),
    );
  }

  List<Widget> _connectStep() => [
    Text(
      widget.clockOnline
          ? 'Stand near the clock. It opens its setup network '
                '(${ClockWifi.setupSsid}) and this phone joins it.'
          : 'The clock is offline. Stand near it: about 30 seconds after losing its Wi-Fi '
                'it opens its setup network (${ClockWifi.setupSsid}), which this phone joins.',
    ),
    const SizedBox(height: 16),
    TextField(
      controller: _setupPass,
      obscureText: !_showPass,
      autocorrect: false,
      enableSuggestions: false,
      decoration: _passDecoration('Setup password').copyWith(
        helperText: 'The one set on the clock (WIFI_SETUP_AP_PASSWORD)',
      ),
    ),
    const SizedBox(height: 20),
    FilledButton.icon(
      onPressed: _busy == null ? _connect : null,
      icon: const Icon(Icons.wifi_find),
      label: const Text('Connect to the clock'),
    ),
  ];

  List<Widget> _networkStep(List<WifiNetwork> networks) => [
    Row(
      children: [
        const Expanded(child: Text('Networks the clock can see')),
        IconButton(
          tooltip: 'Scan again',
          onPressed: _busy == null ? _rescan : null,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    for (final n in networks)
      ListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        leading: Icon(n.rssi > -70 ? Icons.wifi : Icons.wifi_2_bar),
        title: Text(n.ssid),
        trailing: n.open ? const Text('Open') : const Icon(Icons.lock_outline),
        onTap: () => setState(() => _ssid.text = n.ssid),
      ),
    const SizedBox(height: 12),
    TextField(
      controller: _ssid,
      autocorrect: false,
      decoration: const InputDecoration(
        labelText: 'Network name',
        helperText: '2.4 GHz only; it needs internet access',
        border: OutlineInputBorder(),
      ),
    ),
    const SizedBox(height: 16),
    TextField(
      controller: _pass,
      obscureText: !_showPass,
      autocorrect: false,
      enableSuggestions: false,
      decoration: _passDecoration('Network password'),
    ),
    const SizedBox(height: 20),
    FilledButton.icon(
      onPressed: _busy == null ? _send : null,
      icon: const Icon(Icons.send),
      label: const Text('Send to the clock'),
    ),
  ];

  InputDecoration _passDecoration(String label) => InputDecoration(
    labelText: label,
    border: const OutlineInputBorder(),
    suffixIcon: IconButton(
      icon: Icon(_showPass ? Icons.visibility_off : Icons.visibility),
      onPressed: () => setState(() => _showPass = !_showPass),
    ),
  );
}
