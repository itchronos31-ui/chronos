import 'package:chronos_app/clock_wifi.dart';
import 'package:chronos_app/repo.dart';
import 'package:chronos_app/screens/clock_wifi_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeWifi implements ClockWifi {
  final sent = <(String, String)>[];
  @override
  Future<void> connect(String setupPassword) async {}
  @override
  Future<List<WifiNetwork>> networks() async => const [
    WifiNetwork(ssid: 'Lab', rssi: -50, open: false),
  ];
  @override
  Future<bool> send(String ssid, String password) async {
    sent.add((ssid, password));
    return password == 'right-pass';
  }

  @override
  Future<void> disconnect() async {}
}

void main() {
  test('parseNetworks keeps the strongest of each name, sorted', () {
    final n = parseNetworks(
      '{"networks":[{"ssid":"A","rssi":-80,"open":false},'
      '{"ssid":"B","rssi":-60,"open":true},{"ssid":"A","rssi":-40,"open":false}]}',
    );
    expect(n.map((x) => '${x.ssid}${x.rssi}'), ['A-40', 'B-60']);
  });

  test('wifiProblem follows the WPA2 limits', () {
    expect(wifiProblem('Lab', 'password'), isNull);
    expect(wifiProblem('Lab', ''), isNull);
    expect(wifiProblem('', 'password'), isNotNull);
    expect(wifiProblem('Lab', 'short'), isNotNull);
    expect(wifiProblem('x' * 33, 'password'), isNotNull);
  });

  testWidgets('phone: credentials are encoded; a refused network is reported', (
    t,
  ) async {
    Repo.demoProfile.value = null;
    final calls = <MethodCall>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('chronos/clock_wifi'),
      (c) async {
        calls.add(c);
        if (c.method != 'request') return null;
        return c.arguments['path'] == '/chronos/status'
            ? '{"clock":"c","failed":true}'
            : '';
      },
    );
    final wifi = ClockWifi();
    await wifi.connect('setup-pass');
    final result = wifi.send('My Lab&Co', 'p+a s&s=1');
    await t.pump(const Duration(seconds: 3));
    expect(await result, isFalse);
    final save = calls.firstWhere(
      (c) => c.method == 'request' && c.arguments['path'] == '/wifisave',
    );
    expect(save.arguments['body'], 's=My+Lab%26Co&p=p%2Ba+s%26s%3D1');
  });

  testWidgets('screen: connect, wrong password, then success', (t) async {
    t.view.physicalSize = const Size(1080, 2340);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    Repo.signInDemo('admin');
    final wifi = _FakeWifi();
    await t.pumpWidget(
      MaterialApp(home: ClockWifiScreen(clockOnline: true, wifi: wifi)),
    );
    await t.enterText(find.byType(TextField), 'setup-pass');
    await t.tap(find.text('Connect to the clock'));
    await t.pumpAndSettle(const Duration(milliseconds: 300));
    await t.tap(find.text('Lab'));
    await t.enterText(find.byType(TextField).last, 'wrong-pass');
    await t.tap(find.text('Send to the clock'));
    await t.pumpAndSettle(const Duration(milliseconds: 300));
    expect(find.textContaining('could not join Lab'), findsOneWidget);
    await t.enterText(find.byType(TextField).last, 'right-pass');
    await t.tap(find.text('Send to the clock'));
    await t.pumpAndSettle(const Duration(milliseconds: 300));
    expect(find.textContaining('online through Lab'), findsOneWidget);
    expect(wifi.sent, [('Lab', 'wrong-pass'), ('Lab', 'right-pass')]);
  });
}
