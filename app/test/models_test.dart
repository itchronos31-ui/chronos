import 'package:chronos_app/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('describeDays names presets and custom sets', () {
    expect(describeDays(daysDaily), 'Daily');
    expect(describeDays(daysWeekdays), 'Mon-Fri');
    expect(describeDays(0), 'No days');
    expect(describeDays((1 << 1) | (1 << 3) | (1 << 5)), 'Mon, Wed, Fri');
  });

  test('Alarm.fromMap reads a Supabase row', () {
    final a = Alarm.fromMap({
      'id': 'x',
      'slot': 3,
      'enabled': true,
      'hour': 8,
      'minute': 5,
      'days': 62,
      'duration': 10,
      'chime': 2,
      'label': 'CLASS START',
      'updated_by': 'jdoe',
      'updated_at': '2026-12-19T00:00:00Z',
    });
    expect(a.minuteOfDay, 485);
    expect(a.toWrite().containsKey('slot'), isFalse);
    expect(a.updatedBy, 'jdoe');
  });

  test('findDuplicate: same time and a shared day', () {
    const existing = [
      Alarm(
        id: 'a',
        hour: 8,
        minute: 0,
        days: daysWeekdays,
        label: 'CLASS START',
      ),
    ];
    // Same time, overlapping Monday -> duplicate
    expect(
      findDuplicate(
        const Alarm(hour: 8, minute: 0, days: 1 << 1),
        existing,
      )?.id,
      'a',
    );
    // Weekend only -> no shared day
    expect(
      findDuplicate(const Alarm(hour: 8, minute: 0, days: 1 | 64), existing),
      isNull,
    );
    // Other minute -> fine
    expect(findDuplicate(const Alarm(hour: 8, minute: 1), existing), isNull);
    // Editing the alarm itself isn't a duplicate of itself
    expect(
      findDuplicate(const Alarm(id: 'a', hour: 8, minute: 0), existing),
      isNull,
    );
  });

  test('Holiday covers both ends and writes plain dates', () {
    final h = Holiday(
      name: 'Break',
      start: DateTime(2026, 12, 20),
      end: DateTime(2027, 1, 3),
    );
    expect(h.covers(DateTime(2026, 12, 20, 7)), isTrue);
    expect(h.covers(DateTime(2027, 1, 3, 23, 59)), isTrue);
    expect(h.covers(DateTime(2027, 1, 4)), isFalse);
    expect(h.isOver(DateTime(2027, 1, 3, 12)), isFalse);
    expect(h.isOver(DateTime(2027, 1, 4)), isTrue);
    expect(h.toWrite()['end_date'], '2027-01-03');
  });

  test('Alarm.fromMap reads the version that is still ringing', () {
    final a = Alarm.fromMap({
      'id': 'x', 'slot': 1, 'enabled': true, 'hour': 8, 'minute': 5, //
      'days': 62, 'duration': 10, 'chime': 2, 'label': 'B', 'status': 'pending',
      'live': {
        'h': 8, 'm': 0, 'd': 62, 'dur': 10, 'c': 2, 'lb': 'A', //
        'by': 'sup', 'at': null,
      },
    });
    expect((a.live!.minute, a.live!.label), (0, 'A'));
    expect(
      findDuplicate(const Alarm(hour: 8, minute: 0, days: 2), [a])?.label,
      'A',
    );
  });
}
