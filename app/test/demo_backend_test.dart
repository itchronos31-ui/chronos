import 'package:chronos_app/demo_backend.dart';
import 'package:chronos_app/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('demo refuses duplicate schedules and logs changes', () async {
    final d = DemoBackend()..signIn('jdoe');
    // 07:30 Mon-Fri "CLASS START" is seeded: Monday 07:30 clashes.
    expect(
      () => d.addAlarm(
        const Alarm(hour: 7, minute: 30, days: 1 << 1, label: 'X'),
      ),
      throwsA(
        isA<DemoError>().having(
          (e) => e.message,
          'message',
          contains('Duplicate schedule'),
        ),
      ),
    );
    await d.addAlarm(
      const Alarm(hour: 7, minute: 30, days: 1, label: 'SUNDAY'),
    );
    final alarms = await d.alarmsStream().first;
    expect(alarms.where((a) => a.label == 'SUNDAY').single.updatedBy, 'jdoe');
  });

  test(
    'demo faculty cannot use admin features; admin sees their actions',
    () async {
      final d = DemoBackend()..signIn('jdoe');
      expect(d.users, throwsA(isA<DemoError>()));
      expect(d.testSpeaker, throwsA(isA<DemoError>()));
      await d.addAlarm(const Alarm(hour: 6, minute: 0, label: 'EARLY'));
      d.signOut();
      d.signIn('admin');
      final history = await d.historyStream().first;
      expect(
        history.any(
          (h) =>
              h.username == 'jdoe' &&
              h.role == 'Faculty' &&
              h.action.startsWith('Added alarm 06:00'),
        ),
        isTrue,
      );
    },
  );

  test('demo keeps at least one active admin', () async {
    final d = DemoBackend()..signIn('admin');
    expect(
      () => d.updateUser(username: 'admin', isAdmin: false),
      throwsA(isA<DemoError>()),
    );
    expect(() => d.deleteUser('admin'), throwsA(isA<DemoError>()));
  });

  test('faculty alarms wait for approval; superintendent approves', () async {
    final d = DemoBackend()..signIn('jdoe');
    await d.addAlarm(const Alarm(hour: 6, minute: 0, label: 'EARLY'));
    var a = (await d.alarmsStream().first).firstWhere(
      (x) => x.label == 'EARLY',
    );
    expect(a.status, AlarmStatus.pending);
    await expectLater(
      () => d.reviewAlarm(a, approve: true),
      throwsA(isA<DemoError>()),
    );
    d.signOut();
    d.signIn('rreyes');
    await d.reviewAlarm(a, approve: true);
    a = (await d.alarmsStream().first).firstWhere((x) => x.label == 'EARLY');
    expect(a.status, AlarmStatus.approved);
    expect(a.reviewedBy, 'rreyes');
    d.signOut();
    d.signIn('jdoe');
    await d.setAlarmEnabled(a, false);
    a = (await d.alarmsStream().first).firstWhere((x) => x.label == 'EARLY');
    expect(a.status, AlarmStatus.approved, reason: 'on/off keeps approval');
    await d.updateAlarm(Alarm(id: a.id, hour: 6, minute: 5, label: 'EARLY'));
    a = (await d.alarmsStream().first).firstWhere((x) => x.label == 'EARLY');
    expect(a.status, AlarmStatus.pending, reason: 'time change needs approval');
  });

  test(
    'superintendent rejects with a reason; own alarms are approved',
    () async {
      final d = DemoBackend()..signIn('rreyes');
      await d.addAlarm(const Alarm(hour: 6, minute: 30, label: 'MINE'));
      final all = await d.alarmsStream().first;
      expect(
        all.firstWhere((x) => x.label == 'MINE').status,
        AlarmStatus.approved,
      );
      final p5 = all.firstWhere((x) => x.label == 'PERIOD 5');
      await d.reviewAlarm(p5, approve: false, note: 'Not this term');
      final r = (await d.alarmsStream().first).firstWhere(
        (x) => x.label == 'PERIOD 5',
      );
      expect(r.status, AlarmStatus.rejected);
      expect(r.reviewNote, 'Not this term');
    },
  );
}
