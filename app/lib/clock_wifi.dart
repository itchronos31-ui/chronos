import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

import 'repo.dart';

class WifiNetwork {
  final String ssid;
  final int rssi;
  final bool open;
  const WifiNetwork({
    required this.ssid,
    required this.rssi,
    required this.open,
  });
}

/// Networks from the clock's /chronos/networks reply: one entry per name, strongest first.
List<WifiNetwork> parseNetworks(String json) {
  final best = <String, WifiNetwork>{};
  for (final m in (jsonDecode(json)['networks'] as List).cast<Map>()) {
    final n = WifiNetwork(
      ssid: m['ssid'] as String,
      rssi: m['rssi'] as int,
      open: m['open'] as bool,
    );
    if (n.rssi > (best[n.ssid]?.rssi ?? -999)) best[n.ssid] = n;
  }
  return best.values.toList()..sort((a, b) => b.rssi.compareTo(a.rssi));
}

/// Checks a network before it is sent to the clock. Returns the problem, or null.
String? wifiProblem(String ssid, String password) {
  final s = utf8.encode(ssid).length, p = utf8.encode(password).length;
  if (s < 1 || s > 32) return 'Enter a network name (up to 32 characters)';
  if (p != 0 && (p < 8 || p > 63)) {
    return 'The password must be 8-63 characters (empty for an open network)';
  }
  return null;
}

/// Sets the clock's Wi-Fi over its own setup network, served by WiFiManager on the clock
/// (src/wifi_link.cpp). The new password goes straight from the phone to the clock.
abstract class ClockWifi {
  factory ClockWifi() => Repo.isDemo ? _DemoClockWifi() : _PhoneClockWifi();

  static const setupSsid = 'Chronos-Setup'; // WIFI_SETUP_AP_SSID on the clock

  /// Joins the clock's setup network.
  Future<void> connect(String setupPassword);
  Future<List<WifiNetwork>> networks();

  /// Sends a network to the clock. Returns false if the clock reported it can't join it, true
  /// if it seems to have joined (the setup network closed).
  Future<bool> send(String ssid, String password);
  Future<void> disconnect();
}

class _PhoneClockWifi implements ClockWifi {
  static const _channel = MethodChannel('chronos/clock_wifi');

  Future<String> _request(String path, {String? body}) async => (await _channel
      .invokeMethod<String>('request', {'path': path, 'body': body}))!;

  Future<Map> _status() async =>
      jsonDecode(await _request('/chronos/status')) as Map;

  @override
  Future<void> connect(String setupPassword) async {
    try {
      await _channel.invokeMethod('connect', {
        'ssid': ClockWifi.setupSsid,
        'password': setupPassword,
      });
    } on PlatformException {
      throw const AppError(
        'Could not join Chronos-Setup. Stand near the clock and check the setup password. '
        'On Android 9 or older, join Chronos-Setup in the phone\'s Wi-Fi settings first.',
      );
    }
    for (var i = 0; ; i++) {
      try {
        await _status();
        return;
      } catch (_) {
        if (i < 3) {
          await Future<void>.delayed(const Duration(seconds: 1));
          continue;
        }
        await disconnect();
        throw const AppError('This Wi-Fi network is not the clock\'s');
      }
    }
  }

  @override
  Future<List<WifiNetwork>> networks() async {
    try {
      return parseNetworks(await _request('/chronos/networks'));
    } on PlatformException {
      throw const AppError('The clock did not answer. Try again.');
    }
  }

  @override
  Future<bool> send(String ssid, String password) async {
    try {
      await _request(
        '/wifisave',
        body:
            's=${Uri.encodeQueryComponent(ssid)}'
            '&p=${Uri.encodeQueryComponent(password)}',
      );
    } on PlatformException {
      throw const AppError('The clock did not answer. Try again.');
    }
    // The clock tries the network for up to ~22 s. It answers again only if that failed; if it
    // worked, the setup network is gone.
    final end = DateTime.now().add(const Duration(seconds: 40));
    while (DateTime.now().isBefore(end)) {
      await Future<void>.delayed(const Duration(seconds: 2));
      try {
        if ((await _status())['failed'] == true) return false;
      } on PlatformException catch (e) {
        if (e.code == 'disconnected') break;
      }
    }
    return true;
  }

  @override
  Future<void> disconnect() => _channel.invokeMethod('disconnect');
}

class _DemoClockWifi implements ClockWifi {
  Future<void> _wait() => Future.delayed(const Duration(milliseconds: 250));

  @override
  Future<void> connect(String setupPassword) => _wait();

  @override
  Future<List<WifiNetwork>> networks() async {
    await _wait();
    return const [
      WifiNetwork(ssid: 'Comlab-WiFi', rssi: -48, open: false),
      WifiNetwork(ssid: 'Campus-Guest', rssi: -67, open: true),
    ];
  }

  @override
  Future<bool> send(String ssid, String password) async {
    await _wait();
    return true;
  }

  @override
  Future<void> disconnect() async {}
}
