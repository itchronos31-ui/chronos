// Data types mirroring the Supabase tables (supabase/migrations).

const chimeNames = [
  'Westminster',
  'High-Freq Bell',
  'Standard Pulse',
  'Double Chime',
];
const durationOptions = [
  0,
  5,
  10,
  15,
  30,
]; // seconds, 0 = until stopped on the clock
const dayShort = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
const daysWeekdays = 62; // Mon-Fri
const daysDaily = 127;
const maxAlarms = 20;
const labelMaxLen = 15;
const labelPresets = [
  'CLASS START',
  'CLASS END',
  'RECESS',
  'LUNCH',
  'DISMISSAL',
  'PERIOD 1',
  'PERIOD 2',
  'PERIOD 3',
  'PERIOD 4',
  'PERIOD 5',
  'PERIOD 6',
  'PERIOD 7',
  'PERIOD 8',
];
const rolePresets = [
  'Faculty',
  'Superintendent',
  'Staff',
  'Lab Assistant',
  'IT Staff',
  'Program Head',
];

String durationLabel(int sec) => sec == 0 ? 'Until stopped' : '$sec seconds';

String describeDays(int mask) {
  if (mask == daysDaily) return 'Daily';
  if (mask == daysWeekdays) return 'Mon-Fri';
  if (mask == 0) return 'No days';
  return [
    for (var i = 0; i < 7; i++)
      if (mask & (1 << i) != 0) dayShort[i],
  ].join(', ');
}

String two(int n) => n.toString().padLeft(2, '0');

/// Same rule as the database: another alarm at the same time on at least one shared day
/// (whether it's on or off, approved or waiting) is a duplicate schedule. Rejected alarms
/// don't count. Returns it, or null.
Alarm? findDuplicate(Alarm candidate, Iterable<Alarm> existing) {
  for (final o in existing) {
    if (o.id != null && o.id == candidate.id) continue;
    if (o.status == AlarmStatus.rejected) continue;
    if (o.hour == candidate.hour &&
        o.minute == candidate.minute &&
        (o.days & candidate.days) != 0) {
      return o;
    }
  }
  return null;
}

/// Approval state. Only approved alarms ring on the clock.
enum AlarmStatus { pending, approved, rejected }

AlarmStatus parseStatus(String? s) => switch (s) {
  'approved' => AlarmStatus.approved,
  'rejected' => AlarmStatus.rejected,
  _ => AlarmStatus.pending,
};

class Alarm {
  final String? id;
  final int? slot;
  final bool enabled;
  final int hour;
  final int minute;
  final int days;
  final int duration;
  final int chime;
  final String label;
  final String updatedBy;
  final DateTime? updatedAt;
  final AlarmStatus status;
  final String reviewedBy;
  final String reviewNote;

  const Alarm({
    this.id,
    this.slot,
    this.enabled = true,
    this.hour = 7,
    this.minute = 0,
    this.days = daysWeekdays,
    this.duration = 10,
    this.chime = 2,
    this.label = 'CLASS START',
    this.updatedBy = '',
    this.updatedAt,
    this.status = AlarmStatus.pending,
    this.reviewedBy = '',
    this.reviewNote = '',
  });

  factory Alarm.fromMap(Map<String, dynamic> m) => Alarm(
    id: m['id'] as String?,
    slot: m['slot'] as int?,
    enabled: m['enabled'] as bool,
    hour: m['hour'] as int,
    minute: m['minute'] as int,
    days: m['days'] as int,
    duration: m['duration'] as int,
    chime: m['chime'] as int,
    label: m['label'] as String,
    updatedBy: (m['updated_by'] as String?) ?? '',
    updatedAt: m['updated_at'] == null
        ? null
        : DateTime.parse(m['updated_at'] as String),
    status: parseStatus(m['status'] as String?),
    reviewedBy: (m['reviewed_by'] as String?) ?? '',
    reviewNote: (m['review_note'] as String?) ?? '',
  );

  /// Columns the app writes (slot, approval status and updated_by/at are set by the
  /// database).
  Map<String, dynamic> toWrite() => {
    'enabled': enabled,
    'hour': hour,
    'minute': minute,
    'days': days,
    'duration': duration,
    'chime': chime,
    'label': label,
  };

  Alarm copyWith({
    bool? enabled,
    AlarmStatus? status,
    String? reviewedBy,
    String? reviewNote,
    String? updatedBy,
    DateTime? updatedAt,
  }) => Alarm(
    id: id,
    slot: slot,
    enabled: enabled ?? this.enabled,
    hour: hour,
    minute: minute,
    days: days,
    duration: duration,
    chime: chime,
    label: label,
    updatedBy: updatedBy ?? this.updatedBy,
    updatedAt: updatedAt ?? this.updatedAt,
    status: status ?? this.status,
    reviewedBy: reviewedBy ?? this.reviewedBy,
    reviewNote: reviewNote ?? this.reviewNote,
  );

  int get minuteOfDay => hour * 60 + minute;

  /// Same time, days, label, chime and duration (on/off and approval ignored).
  bool sameSchedule(Alarm o) =>
      hour == o.hour &&
      minute == o.minute &&
      days == o.days &&
      duration == o.duration &&
      chime == o.chime &&
      label == o.label;
}

class Profile {
  final String id;
  final String username;
  final String fullName;
  final String role;
  final bool isAdmin;

  /// Superintendent: approves or rejects alarms other users add or edit.
  final bool canApprove;
  final bool active;
  final DateTime createdAt;

  const Profile({
    required this.id,
    required this.username,
    required this.fullName,
    required this.role,
    required this.isAdmin,
    this.canApprove = false,
    required this.active,
    required this.createdAt,
  });

  factory Profile.fromMap(Map<String, dynamic> m) => Profile(
    id: m['id'] as String,
    username: m['username'] as String,
    fullName: (m['full_name'] as String?) ?? '',
    role: m['role'] as String,
    isAdmin: m['is_admin'] as bool,
    canApprove: (m['can_approve'] as bool?) ?? false,
    active: m['active'] as bool,
    createdAt: DateTime.parse(m['created_at'] as String),
  );
}

class HistoryEntry {
  final int id;
  final DateTime createdAt;
  final String username;
  final String role;
  final String source; // app | panel | device | system
  final String action;

  const HistoryEntry({
    required this.id,
    required this.createdAt,
    required this.username,
    required this.role,
    required this.source,
    required this.action,
  });

  factory HistoryEntry.fromMap(Map<String, dynamic> m) => HistoryEntry(
    id: m['id'] as int,
    createdAt: DateTime.parse(m['created_at'] as String).toLocal(),
    username: m['username'] as String,
    role: (m['role'] as String?) ?? '',
    source: (m['source'] as String?) ?? 'app',
    action: m['action'] as String,
  );
}

class DeviceSettings {
  final String labName;
  final int tzMinutes;
  final bool use12h;
  final int brightness;
  final int volume;

  const DeviceSettings({
    required this.labName,
    required this.tzMinutes,
    required this.use12h,
    required this.brightness,
    required this.volume,
  });

  factory DeviceSettings.fromMap(Map<String, dynamic> m) => DeviceSettings(
    labName: m['lab_name'] as String,
    tzMinutes: m['tz_minutes'] as int,
    use12h: m['use_12h'] as bool,
    brightness: m['brightness'] as int,
    volume: m['volume'] as int,
  );
}

class DeviceInfo {
  final String id;
  final String name;
  final DateTime? lastSeen;
  final Map<String, dynamic> status;

  const DeviceInfo({
    required this.id,
    required this.name,
    this.lastSeen,
    required this.status,
  });

  factory DeviceInfo.fromMap(Map<String, dynamic> m) => DeviceInfo(
    id: m['id'] as String,
    name: (m['name'] as String?) ?? '',
    lastSeen: m['last_seen'] == null
        ? null
        : DateTime.parse(m['last_seen'] as String).toLocal(),
    status: (m['status'] as Map?)?.cast<String, dynamic>() ?? const {},
  );

  /// The clock checks in every 15 s; a minute of silence means it's offline.
  bool get online =>
      lastSeen != null &&
      DateTime.now().difference(lastSeen!) < const Duration(seconds: 60);
}
