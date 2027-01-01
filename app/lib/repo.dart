import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'config.dart';
import 'demo_backend.dart';
import 'models.dart';

SupabaseClient get _db => Supabase.instance.client;

/// An error whose message is already worded for the user.
class AppError implements Exception {
  final String message;
  const AppError(this.message);
  @override
  String toString() => message;
}

/// Turns errors from Supabase into a sentence for a snackbar.
String friendlyError(Object e) {
  if (e is DemoError) return e.message;
  if (e is AppError) return e.message;
  // Checked first: the auth client wraps network failures in an AuthException.
  final raw = e.toString();
  if (e is AuthRetryableFetchException ||
      e is TimeoutException ||
      raw.contains('SocketException') ||
      raw.contains('ClientException') ||
      raw.contains('Failed host lookup')) {
    return 'No internet connection';
  }
  if (e is AuthException) {
    final m = e.message.toLowerCase();
    if (m.contains('invalid login')) return 'Wrong username or password';
    if (m.contains('banned')) return 'This account has been deactivated';
    return e.message;
  }
  if (e is PostgrestException) {
    if (e.code == '42501') return 'You are not allowed to do that';
    if (e.code == '23505') return 'That already exists';
    if (e.code == '23P01') {
      return e.message; // duplicate alarm schedule, worded by the database
    }
    return e.message;
  }
  if (e is FunctionException) {
    final d = e.details;
    if (d is Map && d['error'] != null) return d['error'].toString();
    return 'Request failed (${e.status})';
  }
  if (e is RealtimeSubscribeException) {
    return 'Connection lost, reconnecting...';
  }
  return 'Something went wrong. Please try again.';
}

/// All Supabase reads/writes used by the screens. While a demo account is signed in, every
/// call goes to the in-memory [DemoBackend] instead.
class Repo {
  static DemoBackend? _demo;

  /// The signed-in demo profile, or null outside demo mode. AuthGate listens to it.
  static final demoProfile = ValueNotifier<Profile?>(null);
  static bool get isDemo => _demo?.current != null;

  /// True while live updates are interrupted (HomeShell shows a banner).
  static final reconnecting = ValueNotifier<bool>(false);

  /// Keeps a live query going: when it fails (phone asleep, no signal) it is reopened every
  /// few seconds. The last data stays on screen; an error is only passed on if there is none.
  static Stream<T> _live<T>(Stream<T> Function() open) {
    late final StreamController<T> out;
    StreamSubscription<T>? sub;
    Timer? retry;
    var hasData = false;
    late void Function() start;
    void failed(Object e) {
      if (out.isClosed || (retry?.isActive ?? false)) return;
      sub?.cancel();
      sub = null;
      reconnecting.value = true;
      if (!hasData) out.addError(e);
      retry = Timer(const Duration(seconds: 5), start);
    }

    start = () {
      sub = open().listen(
        (data) {
          hasData = true;
          reconnecting.value = false;
          out.add(data);
        },
        onError: (Object e) => failed(e),
        onDone: () =>
            failed(const AppError('Connection lost, reconnecting...')),
      );
    };
    out = StreamController<T>(
      onListen: () => start(),
      onCancel: () async {
        retry?.cancel();
        reconnecting.value = false;
        await sub?.cancel();
      },
    );
    return out.stream;
  }

  // ---- Auth ----
  /// Signs in to the demo as 'admin' (administrator) or 'jdoe' (faculty).
  static void signInDemo(String username) {
    _demo ??= DemoBackend();
    demoProfile.value = _demo!.signIn(username);
  }

  static Future<void> signIn(String username, String password) async {
    final u = username.trim();
    final email = u.contains('@')
        ? u
        : '${u.toLowerCase()}@${AppConfig.emailDomain}';
    await _db.auth.signInWithPassword(email: email, password: password);
    await logEvent('Logged in');
  }

  static Future<void> signOut() async {
    if (isDemo) {
      _demo!.signOut();
      demoProfile.value = null;
      return;
    }
    try {
      await logEvent('Logged out');
    } catch (_) {
      // Still sign out when offline.
    }
    await _db.auth.signOut();
  }

  static Future<void> changeOwnPassword(String newPassword) async {
    if (isDemo) return _demo!.changeOwnPassword();
    await _db.auth.updateUser(UserAttributes(password: newPassword));
    await logEvent('Changed own password');
  }

  static Future<void> logEvent(String action) =>
      _db.rpc('log_event', params: {'p_action': action});

  static Future<Profile?> myProfile() async {
    final uid = _db.auth.currentUser?.id;
    if (uid == null) return null;
    final row = await _db.from('profiles').select().eq('id', uid).maybeSingle();
    return row == null ? null : Profile.fromMap(row);
  }

  // ---- Lab name (shown on the clock) ----
  static final currentLabName = ValueNotifier<String>('COMLAB 1');

  static Future<void> loadLabName() async {
    if (isDemo) {
      currentLabName.value = await _demo!.labName();
      return;
    }
    final row = await _db
        .from('device_settings')
        .select('lab_name')
        .eq('id', 1)
        .single();
    currentLabName.value = row['lab_name'] as String;
  }

  static Future<void> renameLab(String name) async {
    await updateDeviceSettings({'lab_name': name});
    currentLabName.value = name;
  }

  // ---- Alarms ----
  static Stream<List<Alarm>> alarmsStream() => isDemo
      ? _demo!.alarmsStream()
      : _live(
          () => _db
              .from('alarms')
              .stream(primaryKey: ['id'])
              .map(
                (rows) =>
                    rows.map(Alarm.fromMap).toList()
                      ..sort((a, b) => a.minuteOfDay.compareTo(b.minuteOfDay)),
              ),
        );

  /// An update/delete that matched no row isn't an error for the database, so check.
  static Future<void> _expectRow(Future<List<Map<String, dynamic>>> q) async {
    if ((await q).isEmpty) {
      throw const AppError(
        'That alarm no longer exists, or you no longer have access',
      );
    }
  }

  static Future<void> addAlarm(Alarm a) =>
      isDemo ? _demo!.addAlarm(a) : _db.from('alarms').insert(a.toWrite());

  static Future<void> updateAlarm(Alarm a) => isDemo
      ? _demo!.updateAlarm(a)
      : _expectRow(
          _db.from('alarms').update(a.toWrite()).eq('id', a.id!).select('id'),
        );

  static Future<void> setAlarmEnabled(Alarm a, bool enabled) => isDemo
      ? _demo!.setAlarmEnabled(a, enabled)
      : _expectRow(
          _db
              .from('alarms')
              .update({'enabled': enabled})
              .eq('id', a.id!)
              .select('id'),
        );

  static Future<void> deleteAlarm(Alarm a) => isDemo
      ? _demo!.deleteAlarm(a)
      : _expectRow(_db.from('alarms').delete().eq('id', a.id!).select('id'));

  /// Superintendents only: approve, or reject with an optional reason.
  static Future<void> reviewAlarm(
    Alarm a, {
    required bool approve,
    String note = '',
  }) => isDemo
      ? _demo!.reviewAlarm(a, approve: approve, note: note)
      : _db.rpc(
          'review_alarm',
          params: {'p_id': a.id, 'p_approve': approve, 'p_note': note},
        );

  // ---- Holidays and pause ----
  static Stream<List<Holiday>> holidaysStream() => isDemo
      ? _demo!.holidaysStream()
      : _live(
          () => _db
              .from('holidays')
              .stream(primaryKey: ['id'])
              .map(
                (rows) =>
                    rows.map(Holiday.fromMap).toList()
                      ..sort((a, b) => a.start.compareTo(b.start)),
              ),
        );

  static Stream<bool> pausedStream() => isDemo
      ? _demo!.pausedStream()
      : _live(
          () => _db
              .from('bell_pause')
              .stream(primaryKey: ['id'])
              .map((rows) => rows.isNotEmpty && rows.first['paused'] == true),
        );

  static Future<void> addHoliday(Holiday h) =>
      isDemo ? _demo!.addHoliday(h) : _db.from('holidays').insert(h.toWrite());

  static Future<void> deleteHoliday(Holiday h) async {
    if (isDemo) return _demo!.deleteHoliday(h);
    final rows = await _db
        .from('holidays')
        .delete()
        .eq('id', h.id!)
        .select('id');
    if (rows.isEmpty) {
      throw const AppError('Already removed, or you can\'t change holidays');
    }
  }

  static Future<void> setPaused(bool paused) async {
    if (isDemo) return _demo!.setPaused(paused);
    final rows = await _db
        .from('bell_pause')
        .update({'paused': paused})
        .eq('id', 1)
        .select('id');
    if (rows.isEmpty) {
      throw const AppError('You are not allowed to do that');
    }
  }

  // ---- Users (admin) ----
  static Future<List<Profile>> users() async {
    if (isDemo) return _demo!.users();
    final rows = await _db.from('profiles').select().order('username');
    return rows.map(Profile.fromMap).toList();
  }

  static Future<void> _adminUsers(Map<String, dynamic> body) async {
    await _db.functions.invoke('admin-users', body: body);
  }

  static Future<void> createUser({
    required String username,
    required String password,
    required String role,
    required String fullName,
    required bool isAdmin,
    required bool canApprove,
  }) => isDemo
      ? _demo!.createUser(
          username: username,
          password: password,
          role: role,
          fullName: fullName,
          isAdmin: isAdmin,
          canApprove: canApprove,
        )
      : _adminUsers({
          'action': 'create',
          'username': username,
          'password': password,
          'role': role,
          'full_name': fullName,
          'is_admin': isAdmin,
          'can_approve': canApprove,
        });

  static Future<void> updateUser({
    required String username,
    String? password,
    String? role,
    String? fullName,
    bool? isAdmin,
    bool? canApprove,
    bool? active,
  }) => isDemo
      ? _demo!.updateUser(
          username: username,
          password: password,
          role: role,
          fullName: fullName,
          isAdmin: isAdmin,
          canApprove: canApprove,
          active: active,
        )
      : _adminUsers({
          'action': 'update',
          'username': username,
          if (password != null && password.isNotEmpty) 'password': password,
          'role': ?role,
          'full_name': ?fullName,
          'is_admin': ?isAdmin,
          'can_approve': ?canApprove,
          'active': ?active,
        });

  static Future<void> deleteUser(String username) => isDemo
      ? _demo!.deleteUser(username)
      : _adminUsers({'action': 'delete', 'username': username});

  // ---- History (admin) ----
  static Stream<List<HistoryEntry>> historyStream({int limit = 500}) => isDemo
      ? _demo!.historyStream()
      : _live(
          () => _db
              .from('history')
              .stream(primaryKey: ['id'])
              .order('created_at', ascending: false)
              .limit(limit)
              .map((rows) => rows.map(HistoryEntry.fromMap).toList()),
        );

  static Future<void> clearHistory() =>
      isDemo ? _demo!.clearHistory() : _db.rpc('clear_history');

  // ---- Device (admin) ----
  static Future<List<DeviceInfo>> devices() async {
    if (isDemo) return _demo!.devices();
    final rows = await _db
        .from('devices')
        .select('id, name, last_seen, status')
        .order('id');
    return rows.map(DeviceInfo.fromMap).toList();
  }

  static Future<DeviceSettings> deviceSettings() async {
    if (isDemo) return _demo!.deviceSettings();
    final row = await _db.from('device_settings').select().eq('id', 1).single();
    return DeviceSettings.fromMap(row);
  }

  static Future<void> updateDeviceSettings(Map<String, dynamic> patch) => isDemo
      ? _demo!.updateDeviceSettings(patch)
      : _db.from('device_settings').update(patch).eq('id', 1);

  /// Asks an online clock to open its Wi-Fi setup network (see clock_wifi.dart).
  static Future<void> openClockSetup() => isDemo
      ? _demo!.openClockSetup()
      : _db.from('device_commands').insert({
          'command': 'wifisetup',
          'args': <String, dynamic>{},
        });

  static Future<void> testSpeaker() => isDemo
      ? _demo!.testSpeaker()
      : _db.from('device_commands').insert({
          'command': 'beep',
          'args': <String, dynamic>{},
        });

  /// Sets the clock to the phone's current time, expressed in the clock's timezone.
  static Future<void> setClockToPhoneTime(int tzMinutes) {
    final t = DateTime.now().toUtc().add(Duration(minutes: tzMinutes));
    if (isDemo) {
      return _demo!.setClockToPhoneTime(
        '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}',
      );
    }
    return _db.from('device_commands').insert({
      'command': 'settime',
      'args': {
        'y': t.year,
        'mo': t.month,
        'd': t.day,
        'h': t.hour,
        'mi': t.minute,
        's': t.second,
        'local':
            '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}',
      },
    });
  }
}
