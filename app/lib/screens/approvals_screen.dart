import 'package:flutter/material.dart';

import '../models.dart';
import '../repo.dart';
import '../widgets.dart';

/// Superintendents: alarms waiting for approval, newest change first. Approving lets the
/// clock ring it; rejecting (with an optional reason) keeps it silent until someone edits it.
class ApprovalsScreen extends StatefulWidget {
  const ApprovalsScreen({super.key});

  @override
  State<ApprovalsScreen> createState() => _ApprovalsScreenState();
}

class _ApprovalsScreenState extends State<ApprovalsScreen> {
  late final Stream<List<Alarm>> _stream = Repo.alarmsStream();
  final _busy = <String>{};

  Future<void> _review(Alarm a, bool approve) async {
    var note = '';
    if (!approve) {
      final r = await _askReason(a);
      if (r == null) return; // cancelled
      note = r;
    }
    if (!mounted) return;
    setState(() => _busy.add(a.id!));
    await runWithFeedback(
      context,
      () => Repo.reviewAlarm(a, approve: approve, note: note),
      success: approve
          ? 'Approved: ${a.label} will ring at ${formatTime(context, a.hour, a.minute)}'
          : 'Rejected: ${a.label}',
    );
    if (mounted) setState(() => _busy.remove(a.id));
  }

  Future<String?> _askReason(Alarm a) {
    final c = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Reject ${a.label}?'),
        content: TextField(
          controller: c,
          autofocus: true,
          maxLength: 100,
          decoration: const InputDecoration(
            labelText: 'Reason (optional)',
            hintText: 'e.g. Clashes with the exam schedule',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, c.text.trim()),
            child: const Text('Reject'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Approvals')),
      body: StreamBuilder<List<Alarm>>(
        stream: _stream,
        builder: (context, snap) {
          if (snap.hasError) {
            return EmptyState(
              icon: Icons.cloud_off,
              text: friendlyError(snap.error!),
            );
          }
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final waiting =
              snap.data!.where((a) => a.status == AlarmStatus.pending).toList()
                ..sort(
                  (x, y) => (y.updatedAt ?? DateTime(0)).compareTo(
                    x.updatedAt ?? DateTime(0),
                  ),
                );
          if (waiting.isEmpty) {
            return const EmptyState(
              icon: Icons.task_alt,
              text: 'Nothing to approve.\nNew and changed alarms show up here.',
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.all(12),
            itemCount: waiting.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (context, i) {
              final a = waiting[i];
              final busy = _busy.contains(a.id);
              return _ApprovalCard(
                alarm: a,
                busy: busy,
                onApprove: () => _review(a, true),
                onReject: () => _review(a, false),
              );
            },
          );
        },
      ),
    );
  }
}

class _ApprovalCard extends StatelessWidget {
  final Alarm alarm;
  final bool busy;
  final VoidCallback onApprove;
  final VoidCallback onReject;
  const _ApprovalCard({
    required this.alarm,
    required this.busy,
    required this.onApprove,
    required this.onReject,
  });

  @override
  Widget build(BuildContext context) {
    final a = alarm;
    final t = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  formatTime(context, a.hour, a.minute),
                  style: t.textTheme.headlineSmall,
                ),
                const SizedBox(width: 12),
                Expanded(child: Text(a.label, style: t.textTheme.titleMedium)),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '${describeDays(a.days)} · ${chimeNames[a.chime]} · '
              '${durationLabel(a.duration)}${a.enabled ? '' : ' · switched off'}',
            ),
            if (a.live case final v?)
              Text(
                'Now: ${formatTime(context, v.hour, v.minute)} ${v.label}, '
                '${describeDays(v.days)}. Keeps ringing unless you approve.',
              ),
            Text(
              'Requested by ${a.updatedBy.isEmpty ? 'unknown' : a.updatedBy}'
              '${a.updatedBy == 'panel' ? ' (buttons on the clock)' : ''}',
              style: TextStyle(color: t.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 4),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton.icon(
                  onPressed: busy ? null : onReject,
                  icon: const Icon(Icons.block),
                  label: const Text('Reject'),
                  style: TextButton.styleFrom(
                    foregroundColor: t.colorScheme.error,
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: busy ? null : onApprove,
                  icon: const Icon(Icons.check),
                  label: const Text('Approve'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
