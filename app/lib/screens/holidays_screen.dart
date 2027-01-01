import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models.dart';
import '../repo.dart';
import '../widgets.dart';

/// Days without bells, and a switch to pause every bell. Everyone can look; administrators and
/// superintendents can change it. The clock keeps a copy, so it also works offline.
class HolidaysScreen extends StatefulWidget {
  final bool canManage;
  const HolidaysScreen({super.key, required this.canManage});

  @override
  State<HolidaysScreen> createState() => _HolidaysScreenState();
}

class _HolidaysScreenState extends State<HolidaysScreen> {
  late final Stream<List<Holiday>> _holidays = Repo.holidaysStream();
  late final Stream<bool> _paused = Repo.pausedStream();

  Future<void> _add() async {
    final now = DateTime.now();
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: DateTime(now.year + 2, 12, 31),
      helpText: 'First and last day without bells',
      saveText: 'Next',
    );
    if (range == null || !mounted) return;
    final name = await showDialog<String>(
      context: context,
      builder: (_) => const _NameDialog(),
    );
    if (name == null || !mounted) return;
    await runWithFeedback(
      context,
      () => Repo.addHoliday(
        Holiday(name: name, start: range.start, end: range.end),
      ),
      success: 'Added. No bells on those days.',
    );
  }

  Future<void> _remove(Holiday h) async {
    if (!await confirm(
      context,
      title: 'Remove ${h.name}?',
      message: 'Bells will ring again on ${describeDates(h)}.',
      action: 'Remove',
    )) {
      return;
    }
    if (!mounted) return;
    await runWithFeedback(
      context,
      () => Repo.deleteHoliday(h),
      success: 'Removed',
    );
  }

  Future<void> _setPaused(bool v) async {
    if (v &&
        !await confirm(
          context,
          title: 'Pause all bells?',
          message: 'No alarm rings until someone turns the bells back on.',
          action: 'Pause',
        )) {
      return;
    }
    if (!mounted) return;
    await runWithFeedback(
      context,
      () => Repo.setPaused(v),
      success: v ? 'All bells are paused' : 'The bells are back on',
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Holidays')),
      floatingActionButton: widget.canManage
          ? FloatingActionButton.extended(
              heroTag: 'add-holiday',
              onPressed: _add,
              icon: const Icon(Icons.event_busy),
              label: const Text('Add holiday'),
            )
          : null,
      body: StreamBuilder<List<Holiday>>(
        stream: _holidays,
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
          final upcoming = snap.data!
              .where((h) => !h.isOver(DateTime.now()))
              .toList();
          return ListView(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
            children: [
              Card(
                margin: EdgeInsets.zero,
                clipBehavior: Clip.antiAlias,
                child: StreamBuilder<bool>(
                  stream: _paused,
                  builder: (context, p) => SwitchListTile(
                    title: const Text('Pause all bells'),
                    subtitle: const Text('Nothing rings until turned back on'),
                    value: p.data ?? false,
                    onChanged: widget.canManage && p.hasData
                        ? _setPaused
                        : null,
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Text(
                'Days without bells',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              if (upcoming.isEmpty)
                const Text('No holidays yet. Bells ring on every chosen day.'),
              for (final h in upcoming)
                Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    leading: const Icon(Icons.event_busy),
                    title: Text(h.name),
                    subtitle: Text(describeDates(h)),
                    trailing: widget.canManage
                        ? IconButton(
                            tooltip: 'Remove',
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () => _remove(h),
                          )
                        : null,
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// "Jan 1, 2027" or "Dec 20, 2026 - Jan 3, 2027".
String describeDates(Holiday h) {
  final f = DateFormat.yMMMd();
  return h.start == h.end
      ? f.format(h.start)
      : '${f.format(h.start)} - ${f.format(h.end)}';
}

class _NameDialog extends StatefulWidget {
  const _NameDialog();

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  final _name = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _done() {
    final n = _name.text.trim();
    Navigator.pop(context, n.isEmpty ? 'Holiday' : n);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Name'),
    content: TextField(
      controller: _name,
      autofocus: true,
      maxLength: 40,
      textCapitalization: TextCapitalization.words,
      decoration: const InputDecoration(hintText: 'e.g. Christmas break'),
      onSubmitted: (_) => _done(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _done, child: const Text('Add')),
    ],
  );
}
