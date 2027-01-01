import 'dart:async';

import 'package:flutter/material.dart';

import '../models.dart';
import '../repo.dart';
import '../widgets.dart';
import 'alarm_edit_screen.dart';
import 'holidays_screen.dart';

/// The lab's alarm schedule, live-updated from Supabase. Every user can add, edit, switch
/// on/off and delete alarms; changes by non-superintendents wait for approval before they
/// ring, and each alarm shows where it stands.
class AlarmsScreen extends StatefulWidget {
  final Profile profile;
  final VoidCallback?
  onOpenApprovals; // superintendents: go to the Approvals tab
  const AlarmsScreen({super.key, required this.profile, this.onOpenApprovals});

  @override
  State<AlarmsScreen> createState() => _AlarmsScreenState();
}

class _AlarmsScreenState extends State<AlarmsScreen> {
  late final Stream<List<Alarm>> _stream = Repo.alarmsStream();
  late final StreamSubscription<List<Holiday>> _holidaysSub;
  late final StreamSubscription<bool> _pausedSub;
  List<Holiday> _holidays = const [];
  bool _paused = false;

  void _openHolidays() => Navigator.push(
    context,
    MaterialPageRoute<void>(
      builder: (_) => HolidaysScreen(canManage: widget.profile.canManageBells),
    ),
  );

  @override
  void initState() {
    super.initState();
    Repo.loadLabName().catchError((_) {}); // keeps the default when offline
    _holidaysSub = Repo.holidaysStream().listen(
      (h) => setState(() => _holidays = h),
      onError: (_) {},
    );
    _pausedSub = Repo.pausedStream().listen(
      (p) => setState(() => _paused = p),
      onError: (_) {},
    );
  }

  @override
  void dispose() {
    _holidaysSub.cancel();
    _pausedSub.cancel();
    super.dispose();
  }

  /// Why nothing rings today, or null on a normal day.
  String? get _quietReason {
    if (_paused) return 'All bells are paused.';
    final today = _holidays.where((h) => h.covers(DateTime.now()));
    return today.isEmpty ? null : 'No bells today: ${today.first.name}.';
  }

  Future<void> _openEditor(List<Alarm> all, {Alarm? alarm}) async {
    if (alarm == null && all.length >= maxAlarms) {
      showMessage(
        context,
        'The maximum of $maxAlarms alarms is reached',
        error: true,
      );
      return;
    }
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => AlarmEditScreen(
          alarm: alarm,
          existing: all,
          canApprove: widget.profile.canApprove,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Alarm>>(
      stream: _stream,
      builder: (context, snap) {
        final all = snap.data ?? const <Alarm>[];
        return Scaffold(
          appBar: AppBar(
            title: ValueListenableBuilder<String>(
              valueListenable: Repo.currentLabName,
              builder: (_, name, _) => Text('$name alarms'),
            ),
            actions: [
              // Only worth showing when the clock's slots are nearly used up.
              if (all.length >= maxAlarms - 5)
                Center(
                  child: Padding(
                    padding: const EdgeInsets.only(right: 16),
                    child: Text('${all.length} of $maxAlarms used'),
                  ),
                ),
              IconButton(
                tooltip: 'Holidays and pause',
                onPressed: _openHolidays,
                icon: const Icon(Icons.event_busy),
              ),
            ],
          ),
          floatingActionButton: FloatingActionButton.extended(
            heroTag: 'add-alarm', // unique: all tabs are in the tree at once
            onPressed: snap.hasData ? () => _openEditor(all) : null,
            icon: const Icon(Icons.add_alarm),
            label: const Text('Add alarm'),
          ),
          body: snap.hasError
              ? EmptyState(
                  icon: Icons.cloud_off,
                  text: friendlyError(snap.error!),
                )
              : !snap.hasData
              ? const Center(child: CircularProgressIndicator())
              : all.isEmpty
              ? const EmptyState(
                  icon: Icons.alarm_off,
                  text: 'No alarms yet.\nTap "Add alarm".',
                )
              : Column(
                  children: [
                    if (_quietReason case final reason?)
                      Material(
                        color: Theme.of(context).colorScheme.tertiaryContainer,
                        child: ListTile(
                          dense: true,
                          onTap: _openHolidays,
                          leading: const Icon(Icons.notifications_off_outlined),
                          title: Text(reason),
                          trailing: const Icon(Icons.chevron_right),
                        ),
                      ),
                    _PendingBanner(
                      count: all
                          .where((a) => a.status == AlarmStatus.pending)
                          .length,
                      profile: widget.profile,
                      onOpenApprovals: widget.onOpenApprovals,
                    ),
                    Expanded(
                      child: ListView.separated(
                        padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
                        itemCount: all.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (context, i) => _AlarmTile(
                          alarm: all[i],
                          onTap: () => _openEditor(all, alarm: all[i]),
                        ),
                      ),
                    ),
                  ],
                ),
        );
      },
    );
  }
}

class _PendingBanner extends StatelessWidget {
  final int count;
  final Profile profile;
  final VoidCallback? onOpenApprovals;
  const _PendingBanner({
    required this.count,
    required this.profile,
    this.onOpenApprovals,
  });

  @override
  Widget build(BuildContext context) {
    if (count == 0) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    final n = count == 1 ? '1 alarm is' : '$count alarms are';
    return Material(
      color: cs.secondaryContainer,
      child: ListTile(
        dense: true,
        onTap: profile.canApprove ? onOpenApprovals : null,
        leading: Icon(Icons.hourglass_top, color: cs.onSecondaryContainer),
        trailing: profile.canApprove ? const Icon(Icons.chevron_right) : null,
        title: Text(
          profile.canApprove
              ? '$n waiting for you. Tap to review.'
              : profile.isAdmin
              ? '$n waiting for a superintendent. You can choose who approves '
                    'in the Users tab.'
              : '$n waiting for approval.',
          style: TextStyle(color: cs.onSecondaryContainer),
        ),
      ),
    );
  }
}

/// One line saying whether an alarm is approved, waiting or rejected (and by whom / why).
class AlarmStatusLine extends StatelessWidget {
  final Alarm alarm;
  const AlarmStatusLine({super.key, required this.alarm});

  @override
  Widget build(BuildContext context) {
    final a = alarm;
    final cs = Theme.of(context).colorScheme;
    final v = a.live;
    // Shown with a waiting or rejected change: what the clock rings meanwhile.
    final now = v == null
        ? ''
        : ' Current bell: ${formatTime(context, v.hour, v.minute)}, '
              '${describeDays(v.days)}.';
    final (IconData icon, Color color, String text) = switch (a.status) {
      AlarmStatus.pending => (
        Icons.hourglass_top,
        Colors.orange.shade800,
        v == null ? 'Waiting for approval' : 'Change waiting for approval.$now',
      ),
      AlarmStatus.rejected => (
        Icons.block,
        cs.error,
        '${v == null ? '' : 'Change '}'
            '${v == null ? 'Rejected' : 'rejected'}${a.reviewedBy.isNotEmpty ? ' by ${a.reviewedBy}' : ''}'
            '${a.reviewNote.isNotEmpty ? ': ${a.reviewNote}' : ''}'
            '.${v == null ? ' Change it to send it again.' : now}',
      ),
      AlarmStatus.approved => (
        Icons.verified_outlined,
        Colors.green.shade700,
        'Approved${a.reviewedBy.isNotEmpty ? ' by ${a.reviewedBy}' : ''}',
      ),
    };
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 4),
          Expanded(
            child: Text(text, style: TextStyle(color: color, fontSize: 13)),
          ),
        ],
      ),
    );
  }
}

class _AlarmTile extends StatelessWidget {
  final Alarm alarm;
  final VoidCallback onTap;
  const _AlarmTile({required this.alarm, required this.onTap});

  Future<void> _delete(BuildContext context) async {
    final a = alarm;
    if (!await confirm(
      context,
      title: 'Delete alarm?',
      message: '${formatTime(context, a.hour, a.minute)}  ${a.label}',
    )) {
      return;
    }
    if (!context.mounted) return;
    await runWithFeedback(
      context,
      () => Repo.deleteAlarm(a),
      success: 'Alarm deleted',
    );
  }

  @override
  Widget build(BuildContext context) {
    final a = alarm;
    final t = Theme.of(context);
    final dim =
        a.enabled && (a.status != AlarmStatus.rejected || a.live != null)
        ? null
        : t.colorScheme.onSurfaceVariant.withValues(alpha: 0.6);
    return Dismissible(
      key: ValueKey(a.id),
      direction: DismissDirection.endToStart,
      background: Container(
        decoration: BoxDecoration(
          color: t.colorScheme.errorContainer,
          borderRadius: BorderRadius.circular(12),
        ),
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 24),
        child: Icon(Icons.delete, color: t.colorScheme.onErrorContainer),
      ),
      // Never dismissed here: the live list drops the tile once the database has deleted it,
      // so a failed delete leaves the alarm in place.
      confirmDismiss: (_) async {
        await _delete(context);
        return false;
      },
      child: Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          onTap: onTap,
          contentPadding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
          title: Text(
            formatTime(context, a.hour, a.minute),
            style: t.textTheme.headlineMedium?.copyWith(color: dim),
          ),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                a.label,
                overflow: TextOverflow.ellipsis,
                style: t.textTheme.titleMedium?.copyWith(color: dim),
              ),
              Text(describeDays(a.days), style: TextStyle(color: dim)),
              // Approved is the normal case, so only the exceptions are pointed out.
              if (a.status != AlarmStatus.approved) AlarmStatusLine(alarm: a),
            ],
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Switch(
                value: a.enabled,
                onChanged: (v) {
                  if (v && a.days == 0) {
                    showMessage(
                      context,
                      'Pick at least one day first',
                      error: true,
                    );
                    return;
                  }
                  runWithFeedback(
                    context,
                    () => Repo.setAlarmEnabled(a, v),
                    success: '${a.label} turned ${v ? 'on' : 'off'}',
                  );
                },
              ),
              PopupMenuButton<VoidCallback>(
                tooltip: 'Alarm options',
                onSelected: (run) => run(),
                itemBuilder: (_) => [
                  PopupMenuItem(value: onTap, child: const Text('Edit')),
                  PopupMenuItem(
                    value: () => _delete(context),
                    child: const Text('Delete'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
