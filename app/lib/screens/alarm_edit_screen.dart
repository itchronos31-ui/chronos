import 'package:flutter/material.dart';

import '../models.dart';
import '../repo.dart';
import '../widgets.dart';
import 'alarms_screen.dart' show AlarmStatusLine;

/// Add a new alarm (alarm == null) or edit/delete an existing one.
class AlarmEditScreen extends StatefulWidget {
  final Alarm? alarm;
  final List<Alarm> existing; // current schedule, for the duplicate check
  final bool canApprove; // superintendent: saves are approved straight away
  const AlarmEditScreen({
    super.key,
    this.alarm,
    this.existing = const [],
    this.canApprove = false,
  });

  @override
  State<AlarmEditScreen> createState() => _AlarmEditScreenState();
}

class _AlarmEditScreenState extends State<AlarmEditScreen> {
  late TimeOfDay _time;
  late int _days;
  late int _duration;
  late int _chime;
  late final TextEditingController _label;
  bool _busy = false;

  bool get _isNew => widget.alarm == null;

  @override
  void initState() {
    super.initState();
    final a = widget.alarm ?? const Alarm();
    _time = TimeOfDay(hour: a.hour, minute: a.minute);
    _days = a.days;
    _duration = a.duration;
    _chime = a.chime;
    _label = TextEditingController(text: _isNew ? '' : a.label);
  }

  @override
  void dispose() {
    _label.dispose();
    super.dispose();
  }

  Future<void> _pickTime() async {
    final t = await showTimePicker(context: context, initialTime: _time);
    if (t != null) setState(() => _time = t);
  }

  Future<void> _save() async {
    // Labels show on the LED panel: printable ASCII, upper case reads best.
    var label = _label.text.trim().toUpperCase().replaceAll(
      RegExp(r'[^\x20-\x7E]'),
      '',
    );
    if (label.isEmpty) label = 'ALARM'; // the name is optional
    if (_days == 0) {
      return showMessage(context, 'Pick at least one day', error: true);
    }

    final a = Alarm(
      id: widget.alarm?.id,
      enabled: widget.alarm?.enabled ?? true, // switched in the list
      hour: _time.hour,
      minute: _time.minute,
      days: _days,
      duration: _duration,
      chime: _chime,
      label: label.length > labelMaxLen
          ? label.substring(0, labelMaxLen)
          : label,
    );
    // Saving a rejected alarm as it was would leave it rejected.
    if (widget.alarm?.status == AlarmStatus.rejected &&
        widget.alarm!.sameSchedule(a)) {
      return showMessage(
        context,
        'This alarm was rejected. Change the time, days or name to send it again.',
        error: true,
      );
    }
    final dup = findDuplicate(a, widget.existing);
    if (dup != null) {
      final shared = describeDays(dup.days & a.days);
      return showMessage(
        context,
        '"${dup.label}" is already set for '
        '${formatTime(context, a.hour, a.minute)} on $shared',
        error: true,
      );
    }

    // Only switching on/off keeps an existing approval (same rule as the database).
    final needsApproval =
        !widget.canApprove &&
        (_isNew ||
            !widget.alarm!.sameSchedule(a) ||
            widget.alarm!.status == AlarmStatus.pending);
    setState(() => _busy = true);
    final ok = await runWithFeedback(
      context,
      () => _isNew ? Repo.addAlarm(a) : Repo.updateAlarm(a),
      success: needsApproval
          ? 'Sent to a superintendent for approval'
          : (_isNew ? 'Alarm added' : 'Alarm saved'),
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) Navigator.pop(context);
  }

  /// Drops the waiting or rejected change; the approved version needs no new approval.
  Future<void> _keepCurrent() async {
    final a = widget.alarm!;
    setState(() => _busy = true);
    final ok = await runWithFeedback(
      context,
      () => Repo.updateAlarm(a.withScheduleOf(a.live!)),
      success: 'Change dropped',
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) Navigator.pop(context);
  }

  Future<void> _delete() async {
    final a = widget.alarm!;
    if (!await confirm(
      context,
      title: 'Delete alarm?',
      message: '${formatTime(context, a.hour, a.minute)}  ${a.label}',
    )) {
      return;
    }
    if (!mounted) return;
    final ok = await runWithFeedback(
      context,
      () => Repo.deleteAlarm(a),
      success: 'Alarm deleted',
    );
    if (ok && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(_isNew ? 'Add alarm' : 'Edit alarm'),
        actions: [
          if (!_isNew)
            IconButton(
              tooltip: 'Delete',
              onPressed: _busy ? null : _delete,
              icon: const Icon(Icons.delete_outline),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (!_isNew && widget.alarm!.status != AlarmStatus.approved) ...[
            AlarmStatusLine(alarm: widget.alarm!),
            if (widget.alarm!.live != null)
              TextButton(
                onPressed: _busy ? null : _keepCurrent,
                child: const Text('Drop the change and keep the current bell'),
              ),
            const SizedBox(height: 12),
          ],
          Card(
            margin: EdgeInsets.zero,
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: _pickTime,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: Column(
                  children: [
                    FittedBox(
                      child: Text(
                        formatTime(context, _time.hour, _time.minute),
                        style: t.textTheme.displayLarge?.copyWith(
                          color: t.colorScheme.primary,
                        ),
                      ),
                    ),
                    Text(
                      'Tap to change the time',
                      style: TextStyle(color: t.colorScheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 24),
          Text('Days', style: t.textTheme.titleMedium),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: Row(
                children: [
                  for (var i = 0; i < 7; i++)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: _DayButton(
                          day: dayShort[i],
                          selected: _days & (1 << i) != 0,
                          onTap: () => setState(() => _days ^= (1 << i)),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          Wrap(
            children: [
              TextButton(
                onPressed: () => setState(() => _days = daysWeekdays),
                child: const Text('Weekdays'),
              ),
              TextButton(
                onPressed: () => setState(() => _days = daysDaily),
                child: const Text('Every day'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text('Name', style: t.textTheme.titleMedium),
          const SizedBox(height: 8),
          TextField(
            controller: _label,
            maxLength: labelMaxLen,
            textCapitalization: TextCapitalization.characters,
            decoration: const InputDecoration(
              hintText: 'ALARM',
              border: OutlineInputBorder(),
              counterText: '',
            ),
          ),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final p in labelPresets)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ActionChip(
                      label: Text(p),
                      onPressed: () => setState(() => _label.text = p),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Card(
            margin: EdgeInsets.zero,
            clipBehavior: Clip.antiAlias,
            child: ExpansionTile(
              shape: const Border(),
              title: const Text('Sound'),
              subtitle: Text(
                '${chimeNames[_chime]}, ${durationLabel(_duration).toLowerCase()}',
              ),
              childrenPadding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              children: [
                DropdownButtonFormField<int>(
                  initialValue: _chime,
                  decoration: const InputDecoration(
                    labelText: 'Chime',
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    for (var i = 0; i < chimeNames.length; i++)
                      DropdownMenuItem(value: i, child: Text(chimeNames[i])),
                  ],
                  onChanged: (v) => setState(() => _chime = v ?? _chime),
                ),
                const SizedBox(height: 16),
                DropdownButtonFormField<int>(
                  initialValue: _duration,
                  decoration: const InputDecoration(
                    labelText: 'Ring for',
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    for (final d in durationOptions)
                      DropdownMenuItem(value: d, child: Text(durationLabel(d))),
                  ],
                  onChanged: (v) => setState(() => _duration = v ?? _duration),
                ),
              ],
            ),
          ),
          if (!_isNew && widget.alarm!.updatedBy.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              'Last edited by ${widget.alarm!.updatedBy}',
              textAlign: TextAlign.center,
              style: TextStyle(color: t.colorScheme.onSurfaceVariant),
            ),
          ],
        ],
      ),
      // Always in reach, whatever the phone's size (and above the keyboard).
      bottomNavigationBar: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SafeArea(
          minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!widget.canApprove)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    _isNew
                        ? 'Rings once a superintendent approves it.'
                        : widget.alarm!.status == AlarmStatus.approved ||
                              widget.alarm!.live != null
                        ? 'The current bell keeps ringing until the change is approved.'
                        : 'Changes need a superintendent\'s approval.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: t.colorScheme.onSurfaceVariant),
                  ),
                ),
              FilledButton(
                onPressed: _busy ? null : _save,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Text(
                    _busy ? 'Saving...' : 'Save',
                    style: const TextStyle(fontSize: 16),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A round on/off button for one weekday.
class _DayButton extends StatelessWidget {
  final String day;
  final bool selected;
  final VoidCallback onTap;
  const _DayButton({
    required this.day,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: day,
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: selected ? cs.primary : cs.surface,
        shape: CircleBorder(
          side: BorderSide(color: selected ? cs.primary : cs.outline),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: AspectRatio(
            aspectRatio: 1,
            child: Center(
              child: Text(
                day,
                textScaler: TextScaler.noScaling, // has to fit the circle
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: selected ? cs.onPrimary : cs.onSurface,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
