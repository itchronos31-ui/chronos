import 'package:flutter/material.dart';

import '../models.dart';
import '../repo.dart';
import '../widgets.dart';
import 'alarm_edit_screen.dart';

/// The lab's alarm schedule, live-updated from Supabase. Every user can add, edit, switch
/// on/off and delete alarms; changes by non-superintendents wait for approval before they
/// ring, and each alarm shows where it stands.
class AlarmsScreen extends StatefulWidget {
  final Profile profile;
  const AlarmsScreen({super.key, required this.profile});

  @override
  State<AlarmsScreen> createState() => _AlarmsScreenState();
}

class _AlarmsScreenState extends State<AlarmsScreen> {
  late final Stream<List<Alarm>> _stream = Repo.alarmsStream();
  String _labName = 'COMLAB 1';

  @override
  void initState() {
    super.initState();
    _loadLabName();
  }

  Future<void> _loadLabName() async {
    try {
      final n = await Repo.labName();
      if (mounted) setState(() => _labName = n);
    } catch (_) {
      /* keep the default */
    }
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
            title: Text('$_labName alarms'),
            actions: [
              if (snap.hasData)
                Center(
                  child: Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Text('${all.length}/$maxAlarms'),
                  ),
                ),
              IconButton(
                tooltip: 'Refresh lab name',
                onPressed: _loadLabName,
                icon: const Icon(Icons.refresh),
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
                    _PendingBanner(
                      count: all
                          .where((a) => a.status == AlarmStatus.pending)
                          .length,
                      canApprove: widget.profile.canApprove,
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
  final bool canApprove;
  const _PendingBanner({required this.count, required this.canApprove});

  @override
  Widget build(BuildContext context) {
    if (count == 0) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    final n = count == 1 ? '1 alarm is' : '$count alarms are';
    return Material(
      color: cs.secondaryContainer,
      child: ListTile(
        dense: true,
        leading: Icon(Icons.hourglass_top, color: cs.onSecondaryContainer),
        title: Text(
          canApprove
              ? '$n waiting for your approval. Review them in the Approvals tab.'
              : '$n waiting for a superintendent\'s approval. '
                    'They won\'t ring until approved.',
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
    final (IconData icon, Color color, String text) = switch (a.status) {
      AlarmStatus.pending => (
        Icons.hourglass_top,
        Colors.orange.shade800,
        'Waiting for approval - won\'t ring yet',
      ),
      AlarmStatus.rejected => (
        Icons.block,
        cs.error,
        'Rejected${a.reviewedBy.isNotEmpty ? ' by ${a.reviewedBy}' : ''}'
            '${a.reviewNote.isNotEmpty ? ': ${a.reviewNote}' : ''}'
            ' - edit it to resubmit',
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
      message: '${two(a.hour)}:${two(a.minute)}  ${a.label}',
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
    final dim = a.enabled && a.status != AlarmStatus.rejected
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
          title: Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                '${two(a.hour)}:${two(a.minute)}',
                style: t.textTheme.headlineSmall?.copyWith(color: dim),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  a.label,
                  overflow: TextOverflow.ellipsis,
                  style: t.textTheme.titleMedium?.copyWith(color: dim),
                ),
              ),
            ],
          ),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${describeDays(a.days)} · ${chimeNames[a.chime]} · ${durationLabel(a.duration)}'
                '${a.updatedBy.isNotEmpty ? '\nLast edited by ${a.updatedBy}' : ''}',
                style: TextStyle(color: dim),
              ),
              AlarmStatusLine(alarm: a),
            ],
          ),
          isThreeLine: true,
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
