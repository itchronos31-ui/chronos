import 'dart:async';

import 'models.dart';

/// In-memory stand-in for Supabase, used by "demo account" logins so the app can be tried
/// without a project. Follows the same rules as the database (duplicate schedules refused,
/// 20-alarm limit, superintendent approval, admin-only actions, everything written to
/// history). Nothing is saved:
/// the data resets when the app restarts.
class DemoBackend {
  DemoBackend() {
    final now = DateTime.now();
    _users.addAll([
      Profile(
        id: 'u-admin',
        username: 'admin',
        fullName: 'Lab Administrator',
        role: 'Administrator',
        isAdmin: true,
        active: true,
        createdAt: now.subtract(const Duration(days: 30)),
      ),
      Profile(
        id: 'u-jdoe',
        username: 'jdoe',
        fullName: 'Juan Dela Cruz',
        role: 'Faculty',
        isAdmin: false,
        active: true,
        createdAt: now.subtract(const Duration(days: 12)),
      ),
      Profile(
        id: 'u-msantos',
        username: 'msantos',
        fullName: 'Maria Santos',
        role: 'Lab Assistant',
        isAdmin: false,
        active: true,
        createdAt: now.subtract(const Duration(days: 5)),
      ),
      Profile(
        id: 'u-rreyes',
        username: 'rreyes',
        fullName: 'Ramon Reyes',
        role: 'Superintendent',
        isAdmin: false,
        canApprove: true,
        active: true,
        createdAt: now.subtract(const Duration(days: 20)),
      ),
    ]);
    for (final a in const [
      Alarm(
        hour: 7,
        minute: 30,
        days: daysWeekdays,
        label: 'CLASS START',
        chime: 0,
      ),
      Alarm(
        hour: 9,
        minute: 30,
        days: daysWeekdays,
        label: 'RECESS',
        duration: 15,
      ),
      Alarm(hour: 12, minute: 0, days: daysWeekdays, label: 'LUNCH', chime: 3),
      Alarm(
        hour: 17,
        minute: 0,
        days: daysWeekdays,
        label: 'DISMISSAL',
        duration: 30,
      ),
      Alarm(hour: 8, minute: 0, days: 64, label: 'PERIOD 1', enabled: false),
    ]) {
      _insertAlarm(a, 'jdoe', approvedBy: 'rreyes');
    }
    _insertAlarm(
      const Alarm(hour: 13, minute: 0, days: daysWeekdays, label: 'PERIOD 5'),
      'msantos',
    );
    _insertAlarm(
      const Alarm(hour: 10, minute: 0, days: 32, label: 'ASSEMBLY', chime: 0),
      'jdoe',
    );
    final ri = _alarms.indexWhere((x) => x.label == 'ASSEMBLY');
    _alarms[ri] = _alarms[ri].copyWith(
      status: AlarmStatus.rejected,
      reviewedBy: 'rreyes',
      reviewNote: 'No assembly this semester',
    );
    void h(
      int minsAgo,
      String user,
      String role,
      String action, [
      String source = 'app',
    ]) => _history.add(
      HistoryEntry(
        id: _nextHistoryId++,
        createdAt: now.subtract(Duration(minutes: minsAgo)),
        username: user,
        role: role,
        source: source,
        action: action,
      ),
    );
    h(300, 'admin', 'Administrator', 'Logged in');
    h(296, 'admin', 'Administrator', 'Created user jdoe (role: Faculty)');
    h(
      290,
      'admin',
      'Administrator',
      'Created user msantos (role: Lab Assistant)',
    );
    h(240, 'jdoe', 'Faculty', 'Logged in');
    h(238, 'jdoe', 'Faculty', 'Added alarm 07:30 Mon-Fri "CLASS START"');
    h(236, 'jdoe', 'Faculty', 'Added alarm 09:30 Mon-Fri "RECESS"');
    h(234, 'jdoe', 'Faculty', 'Added alarm 12:00 Mon-Fri "LUNCH"');
    h(232, 'jdoe', 'Faculty', 'Added alarm 17:00 Mon-Fri "DISMISSAL"');
    h(230, 'jdoe', 'Faculty', 'Added alarm 08:00 Sat "PERIOD 1" (off)');
    h(200, 'rreyes', 'Superintendent', 'Approved 5 alarms added by jdoe');
    h(
      90,
      'jdoe',
      'Faculty',
      'Added alarm 10:00 Fri "ASSEMBLY" - waiting for approval',
    );
    h(
      80,
      'rreyes',
      'Superintendent',
      'Rejected alarm 10:00 Fri "ASSEMBLY": No assembly this semester',
    );
    h(120, 'system', '', 'Alarm rang 07:30 "CLASS START"', 'device');
    h(60, 'panel', '', 'Stopped a ringing alarm with the BACK button', 'panel');
    h(30, 'msantos', 'Lab Assistant', 'Logged in');
    h(
      28,
      'msantos',
      'Lab Assistant',
      'Added alarm 13:00 Mon-Fri "PERIOD 5" - waiting for approval',
    );
    _history.sort((a, b) => b.createdAt.compareTo(a.createdAt));
  }

  Profile? current;
  final List<Profile> _users = [];
  final List<Alarm> _alarms = [];
  final List<HistoryEntry> _history = [];
  int _nextHistoryId = 1;
  int _nextAlarmId = 1;
  int _nextUserId = 1;
  DeviceSettings _settings = const DeviceSettings(
    labName: 'COMLAB 1',
    tzMinutes: 480,
    use12h: true,
    brightness: 255,
    volume: 60,
  );

  final _alarmsCtl = StreamController<List<Alarm>>.broadcast();
  final _historyCtl = StreamController<List<HistoryEntry>>.broadcast();

  Future<void> _latency() => Future.delayed(const Duration(milliseconds: 250));

  bool get _approver => current?.canApprove == true && current?.active == true;

  void _requireAdmin() {
    if (current?.isAdmin != true) {
      throw const DemoError('You are not allowed to do that');
    }
  }

  void _log(String action) {
    final u = current!;
    _history.insert(
      0,
      HistoryEntry(
        id: _nextHistoryId++,
        createdAt: DateTime.now(),
        username: u.username,
        role: u.role,
        source: 'app',
        action: action,
      ),
    );
    _historyCtl.add(List.unmodifiable(_history));
  }

  // ---- Session ----
  Profile signIn(String username) {
    current = _users.firstWhere((u) => u.username == username);
    _log('Logged in');
    return current!;
  }

  void signOut() {
    if (current != null) _log('Logged out');
    current = null;
  }

  // ---- Holidays and pause ----
  final List<Holiday> _holidays = [];
  bool _paused = false;
  final _holidaysCtl = StreamController<List<Holiday>>.broadcast();
  final _pausedCtl = StreamController<bool>.broadcast();

  void _requireManager() {
    if (current?.canManageBells != true) {
      throw const DemoError('You are not allowed to do that');
    }
  }

  Stream<List<Holiday>> holidaysStream() async* {
    yield List.unmodifiable(_holidays);
    yield* _holidaysCtl.stream;
  }

  Stream<bool> pausedStream() async* {
    yield _paused;
    yield* _pausedCtl.stream;
  }

  Future<void> addHoliday(Holiday h) async {
    await _latency();
    _requireManager();
    _holidays
      ..add(
        Holiday(
          id: 'h${DateTime.now().microsecondsSinceEpoch}',
          name: h.name,
          start: h.start,
          end: h.end,
        ),
      )
      ..sort((a, b) => a.start.compareTo(b.start));
    _holidaysCtl.add(List.unmodifiable(_holidays));
    _log('Added holiday "${h.name}"');
  }

  Future<void> deleteHoliday(Holiday h) async {
    await _latency();
    _requireManager();
    _holidays.removeWhere((x) => x.id == h.id);
    _holidaysCtl.add(List.unmodifiable(_holidays));
    _log('Removed holiday "${h.name}"');
  }

  Future<void> setPaused(bool paused) async {
    await _latency();
    _requireManager();
    _paused = paused;
    _pausedCtl.add(paused);
    _log(paused ? 'Paused all bells' : 'Resumed the bells');
  }

  // ---- Alarms ----
  List<Alarm> _sorted() => List.unmodifiable(
    [..._alarms]..sort((a, b) => a.minuteOfDay.compareTo(b.minuteOfDay)),
  );

  Stream<List<Alarm>> alarmsStream() async* {
    yield _sorted();
    yield* _alarmsCtl.stream;
  }

  Stream<List<HistoryEntry>> historyStream() async* {
    _requireAdmin();
    yield List.unmodifiable(_history);
    yield* _historyCtl.stream;
  }

  String _t(Alarm a) => '${two(a.hour)}:${two(a.minute)}';

  void _checkRules(Alarm a) {
    if (a.enabled && a.days == 0) {
      throw const DemoError('Pick at least one day');
    }
    final dup = findDuplicate(a, _alarms);
    if (dup != null) {
      throw DemoError(
        'Duplicate schedule: "${dup.label}" already rings at ${_t(a)} on '
        '${describeDays(dup.days & a.days)}',
      );
    }
  }

  Alarm _insertAlarm(Alarm a, String by, {String? approvedBy}) {
    final used = _alarms.map((x) => x.slot).toSet();
    final slot = List.generate(maxAlarms, (i) => i + 1).firstWhere(
      (s) => !used.contains(s),
      orElse: () =>
          throw const DemoError('The maximum of 20 alarms is reached'),
    );
    final created = Alarm(
      id: 'a${_nextAlarmId++}',
      slot: slot,
      enabled: a.enabled,
      hour: a.hour,
      minute: a.minute,
      days: a.days,
      duration: a.duration,
      chime: a.chime,
      label: a.label,
      updatedBy: by,
      updatedAt: DateTime.now(),
      status: approvedBy != null ? AlarmStatus.approved : AlarmStatus.pending,
      reviewedBy: approvedBy ?? '',
    );
    _alarms.add(created);
    return created;
  }

  String get _waiting => _approver ? '' : ' - waiting for approval';

  Future<void> addAlarm(Alarm a) async {
    await _latency();
    _checkRules(a);
    _insertAlarm(
      a,
      current!.username,
      approvedBy: _approver ? current!.username : null,
    );
    _alarmsCtl.add(_sorted());
    _log(
      'Added alarm ${_t(a)} ${describeDays(a.days)} "${a.label}"'
      '${a.enabled ? '' : ' (off)'}$_waiting',
    );
  }

  Future<void> updateAlarm(Alarm a) async {
    await _latency();
    final i = _alarms.indexWhere((x) => x.id == a.id);
    if (i < 0) throw const DemoError('Alarm not found');
    final old = _alarms[i];
    // Same as the database: switching on/off keeps the approval, and the approved version
    // keeps ringing (live) until a change is approved. Changing back to it needs no approval.
    final keep = old.sameSchedule(a);
    final base = old.status == AlarmStatus.approved ? old : old.live;
    final back = !keep && !_approver && base != null && base.sameSchedule(a);
    final status = keep
        ? old.status
        : (_approver || back ? AlarmStatus.approved : AlarmStatus.pending);
    if (status != AlarmStatus.rejected) _checkRules(a);
    _alarms[i] = Alarm(
      id: old.id,
      slot: old.slot,
      enabled: a.enabled,
      hour: a.hour,
      minute: a.minute,
      days: a.days,
      duration: a.duration,
      chime: a.chime,
      label: a.label,
      updatedBy: current!.username,
      updatedAt: DateTime.now(),
      status: status,
      reviewedBy: keep
          ? old.reviewedBy
          : _approver
          ? current!.username
          : back
          ? base.reviewedBy
          : '',
      reviewNote: keep ? old.reviewNote : '',
      live: keep
          ? old.live
          : status == AlarmStatus.approved
          ? null
          : base?.copyWith(clearLive: true),
    );
    _alarmsCtl.add(_sorted());
    final onlyToggle =
        old.enabled != a.enabled &&
        old.minuteOfDay == a.minuteOfDay &&
        old.days == a.days &&
        old.label == a.label;
    _log(
      onlyToggle
          ? 'Turned ${a.enabled ? 'on' : 'off'} alarm ${_t(a)} "${a.label}"'
          : 'Edited alarm ${_t(old)} -> ${_t(a)} ${describeDays(a.days)} "${a.label}"'
                '${a.enabled ? '' : ' (off)'}'
                '${status == AlarmStatus.pending ? ' - waiting for approval' : ''}',
    );
  }

  Future<void> reviewAlarm(
    Alarm a, {
    required bool approve,
    String note = '',
  }) async {
    await _latency();
    if (!_approver) {
      throw const DemoError('Only a superintendent can approve alarms');
    }
    final i = _alarms.indexWhere((x) => x.id == a.id);
    if (i < 0) throw const DemoError('That alarm no longer exists');
    final cur = _alarms[i];
    if (approve) {
      final others = [..._alarms]..removeAt(i);
      final dup = findDuplicate(cur, others);
      if (dup != null) {
        throw DemoError(
          'Duplicate schedule: "${dup.label}" already rings at ${_t(cur)} on '
          '${describeDays(dup.days & cur.days)}',
        );
      }
    }
    final n = approve ? '' : note.trim();
    _alarms[i] = cur.copyWith(
      status: approve ? AlarmStatus.approved : AlarmStatus.rejected,
      reviewedBy: current!.username,
      reviewNote: n,
      clearLive: approve || cur.status == AlarmStatus.approved,
    );
    _alarmsCtl.add(_sorted());
    _log(
      '${approve ? 'Approved' : 'Rejected'} alarm ${_t(cur)} ${describeDays(cur.days)} '
      '"${cur.label}"${n.isEmpty ? '' : ': $n'}',
    );
  }

  Future<void> setAlarmEnabled(Alarm a, bool enabled) =>
      updateAlarm(a.copyWith(enabled: enabled));

  Future<void> deleteAlarm(Alarm a) async {
    await _latency();
    _alarms.removeWhere((x) => x.id == a.id);
    _alarmsCtl.add(_sorted());
    _log('Deleted alarm ${_t(a)} "${a.label}"');
  }

  // ---- Users ----
  Future<List<Profile>> users() async {
    await _latency();
    _requireAdmin();
    return [..._users]..sort((a, b) => a.username.compareTo(b.username));
  }

  int _otherActiveAdmins(String exceptId) =>
      _users.where((u) => u.isAdmin && u.active && u.id != exceptId).length;

  Future<void> createUser({
    required String username,
    required String password,
    required String role,
    required String fullName,
    required bool isAdmin,
    bool canApprove = false,
  }) async {
    await _latency();
    _requireAdmin();
    if (_users.any((u) => u.username.toLowerCase() == username.toLowerCase())) {
      throw const DemoError('That username is already taken');
    }
    _users.add(
      Profile(
        id: 'u-new${_nextUserId++}',
        username: username,
        fullName: fullName,
        role: role,
        isAdmin: isAdmin,
        canApprove: canApprove,
        active: true,
        createdAt: DateTime.now(),
      ),
    );
    _log(
      'Created user $username (role: $role${isAdmin ? ', admin' : ''}'
      '${canApprove ? ', approves alarms' : ''})',
    );
  }

  Future<void> updateUser({
    required String username,
    String? password,
    String? role,
    String? fullName,
    bool? isAdmin,
    bool? canApprove,
    bool? active,
  }) async {
    await _latency();
    _requireAdmin();
    final i = _users.indexWhere((u) => u.username == username);
    if (i < 0) throw const DemoError('User not found');
    final u = _users[i];
    final newAdmin = isAdmin ?? u.isAdmin;
    final newActive = active ?? u.active;
    final newApprove = canApprove ?? u.canApprove;
    if (u.isAdmin &&
        u.active &&
        !(newAdmin && newActive) &&
        _otherActiveAdmins(u.id) == 0) {
      throw const DemoError('At least one active administrator is required');
    }
    final changes = <String>[
      if (role != null && role != u.role) 'role: $role',
      if (fullName != null && fullName != u.fullName)
        'name: ${fullName.isEmpty ? '(none)' : fullName}',
      if (newAdmin != u.isAdmin) newAdmin ? 'made admin' : 'removed admin',
      if (newApprove != u.canApprove)
        newApprove ? 'can approve alarms' : 'can no longer approve alarms',
      if (newActive != u.active) newActive ? 'activated' : 'deactivated',
      if (password != null && password.isNotEmpty) 'reset password',
    ];
    _users[i] = Profile(
      id: u.id,
      username: u.username,
      fullName: fullName ?? u.fullName,
      role: role ?? u.role,
      isAdmin: newAdmin,
      canApprove: newApprove,
      active: newActive,
      createdAt: u.createdAt,
    );
    _log(
      'Updated user ${u.username}: ${changes.isEmpty ? 'no changes' : changes.join('; ')}',
    );
  }

  Future<void> deleteUser(String username) async {
    await _latency();
    _requireAdmin();
    final u = _users.firstWhere(
      (x) => x.username == username,
      orElse: () => throw const DemoError('User not found'),
    );
    if (u.id == current!.id) throw const DemoError("You can't delete yourself");
    if (u.isAdmin && u.active && _otherActiveAdmins(u.id) == 0) {
      throw const DemoError('At least one active administrator is required');
    }
    _users.remove(u);
    _log('Deleted user ${u.username} (role: ${u.role})');
  }

  Future<void> clearHistory() async {
    await _latency();
    _requireAdmin();
    _history.clear();
    _log('Cleared the activity history');
  }

  Future<void> changeOwnPassword() async {
    await _latency();
    _log('Changed own password');
  }

  // ---- Device ----
  Future<String> labName() async => _settings.labName;

  Future<DeviceSettings> deviceSettings() async {
    await _latency();
    return _settings;
  }

  Future<List<DeviceInfo>> devices() async {
    await _latency();
    _requireAdmin();
    final local = DateTime.now().toUtc().add(
      Duration(minutes: _settings.tzMinutes),
    );
    return [
      DeviceInfo(
        id: 'comlab-clock-1',
        name: 'Comlab clock (demo)',
        lastSeen: DateTime.now(),
        status: {
          'time':
              '${local.year}-${two(local.month)}-${two(local.day)} '
              '${two(local.hour)}:${two(local.minute)}:${two(local.second)}',
          'source': 'GPS',
          'gps': 'LOCKED',
          'sats': 9,
          'rtc': true,
          'ssid': 'Chronos-Hotspot',
          'ip': '192.168.43.120',
          'rssi': -58,
          'brightness': _settings.brightness,
          'volume': _settings.volume,
          'fw': '2.0.0',
          'uptime': 3 * 3600 + 1240,
        },
      ),
    ];
  }

  Future<void> updateDeviceSettings(Map<String, dynamic> p) async {
    await _latency();
    _requireAdmin();
    final s = _settings;
    _settings = DeviceSettings(
      labName: p['lab_name'] as String? ?? s.labName,
      tzMinutes: p['tz_minutes'] as int? ?? s.tzMinutes,
      use12h: p['use_12h'] as bool? ?? s.use12h,
      brightness: p['brightness'] as int? ?? s.brightness,
      volume: p['volume'] as int? ?? s.volume,
    );
    if (_settings.labName != s.labName) {
      _log('Renamed lab ${s.labName} to ${_settings.labName}');
    }
    if (_settings.tzMinutes != s.tzMinutes) {
      final m = _settings.tzMinutes.abs();
      _log(
        'Set timezone to UTC${_settings.tzMinutes < 0 ? '-' : '+'}${m ~/ 60}:${two(m % 60)}',
      );
    }
    if (_settings.use12h != s.use12h) {
      _log('Set clock format to ${_settings.use12h ? '12-hour' : '24-hour'}');
    }
    if (_settings.brightness != s.brightness) {
      _log('Set brightness to ${_settings.brightness}');
    }
    if (_settings.volume != s.volume) {
      _log('Set volume to ${_settings.volume}%');
    }
  }

  Future<void> openClockSetup() async {
    await _latency();
    _requireAdmin();
    _log('Opened Wi-Fi setup on the clock');
  }

  Future<void> testSpeaker() async {
    await _latency();
    _requireAdmin();
    _log('Tested the speaker');
  }

  Future<void> setClockToPhoneTime(String local) async {
    await _latency();
    _requireAdmin();
    _log('Set the clock to $local');
  }
}

class DemoError implements Exception {
  final String message;
  const DemoError(this.message);
  @override
  String toString() => message;
}
