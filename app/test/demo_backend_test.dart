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

  test('an approved bell keeps ringing while a change waits', () async {
    final d = DemoBackend()..signIn('jdoe');
    Future<Alarm> lunch() async =>
        (await d.alarmsStream().first).firstWhere((x) => x.label == 'LUNCH');
    Alarm at(Alarm a, int minute) => Alarm(
      id: a.id,
      hour: 12,
      minute: minute,
      days: a.days,
      duration: a.duration,
      chime: a.chime,
      label: a.label,
    );
    var a = await lunch();
    await d.updateAlarm(at(a, 15));
    a = await lunch();
    expect(a.status, AlarmStatus.pending);
    expect(a.live?.minute, 0);

    await d.updateAlarm(at(a, 20)); // a second change keeps the approved one
    a = await lunch();
    expect(a.live?.minute, 0);
    await expectLater(
      () => d.addAlarm(
        const Alarm(hour: 12, minute: 0, days: daysWeekdays, label: 'X'),
      ),
      throwsA(isA<DemoError>()),
      reason: 'the time still in use is taken',
    );

    await d.updateAlarm(a.withScheduleOf(a.live!)); // drop the change
    a = await lunch();
    expect(a.status, AlarmStatus.approved);
    expect(a.live, isNull);
    expect(a.reviewedBy, 'rreyes');

    await d.updateAlarm(at(a, 15));
    d.signOut();
    d.signIn('rreyes');
    await d.reviewAlarm(await lunch(), approve: false, note: 'no');
    a = await lunch();
    expect(a.status, AlarmStatus.rejected);
    expect(a.live?.minute, 0, reason: 'a rejected change leaves the old bell');
    await d.reviewAlarm(a, approve: true);
    a = await lunch();
    expect((a.minute, a.live), (15, null));
  });

  test('holidays and pause: managers only', () async {
    final day = DateTime(2030, 1, 1);
    final h = Holiday(name: 'New Year', start: day, end: day);
    final d = DemoBackend()..signIn('jdoe');
    await expectLater(() => d.addHoliday(h), throwsA(isA<DemoError>()));
    await expectLater(() => d.setPaused(true), throwsA(isA<DemoError>()));
    for (final u in ['rreyes', 'admin']) {
      d.signOut();
      d.signIn(u);
      await d.addHoliday(h);
      await d.setPaused(true);
      expect(await d.pausedStream().first, isTrue);
      await d.deleteHoliday((await d.holidaysStream().first).single);
      await d.setPaused(false);
    }
  });
}
