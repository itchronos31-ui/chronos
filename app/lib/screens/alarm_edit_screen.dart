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
  late bool _enabled;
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
    _enabled = a.enabled;
    _time = TimeOfDay(hour: a.hour, minute: a.minute);
    _days = a.days;
    _duration = a.duration;
    _chime = a.chime;
    _label = TextEditingController(text: a.label);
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
    final label = _label.text.trim().toUpperCase().replaceAll(
      RegExp(r'[^\x20-\x7E]'),
      '',
    );
    if (label.isEmpty) {
      return showMessage(context, 'Enter a label', error: true);
    }
    if (_enabled && _days == 0) {
      return showMessage(context, 'Pick at least one day', error: true);
    }

    final a = Alarm(
      id: widget.alarm?.id,
      enabled: _enabled,
      hour: _time.hour,
      minute: _time.minute,
      days: _days,
      duration: _duration,
      chime: _chime,
      label: label.length > labelMaxLen
          ? label.substring(0, labelMaxLen)
          : label,
    );
    final dup = findDuplicate(a, widget.existing);
    if (dup != null) {
      final shared = describeDays(dup.days & a.days);
      return showMessage(
        context,
        'Duplicate schedule: "${dup.label}" already rings '
        'at ${two(a.hour)}:${two(a.minute)} on $shared',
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

  Future<void> _delete() async {
    final a = widget.alarm!;
    if (!await confirm(
      context,
      title: 'Delete alarm?',
      message: '${two(a.hour)}:${two(a.minute)}  ${a.label}',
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
          if (!_isNew) AlarmStatusLine(alarm: widget.alarm!),
          if (!widget.canApprove)
            Card(
              margin: const EdgeInsets.only(top: 8, bottom: 8),
              color: t.colorScheme.secondaryContainer,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  _isNew
                      ? 'A superintendent must approve this alarm before the clock rings it.'
                      : 'Changing the time, days, label, chime or ring length sends it back '
                            'to a superintendent for approval; it won\'t ring until then. '
                            'Switching it on or off keeps the approval.',
                  style: TextStyle(color: t.colorScheme.onSecondaryContainer),
                ),
              ),
            ),
          Center(
            child: InkWell(
              onTap: _pickTime,
              borderRadius: BorderRadius.circular(12),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 8,
                ),
                child: Text(
                  '${two(_time.hour)}:${two(_time.minute)}',
                  style: t.textTheme.displayLarge?.copyWith(
                    color: t.colorScheme.primary,
                  ),
                ),
              ),
            ),
          ),
          Center(
            child: TextButton.icon(
              onPressed: _pickTime,
              icon: const Icon(Icons.schedule),
              label: const Text('Change time'),
            ),
          ),
          const SizedBox(height: 8),
          SwitchListTile(
            title: const Text('Alarm on'),
            subtitle: const Text(
              'Turned-off alarms stay saved but don\'t ring',
            ),
            value: _enabled,
            onChanged: (v) => setState(() => _enabled = v),
          ),
          const SizedBox(height: 20),
          Text('Repeat on', style: t.textTheme.titleSmall),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (var i = 0; i < 7; i++)
                FilterChip(
                  label: Text(dayShort[i]),
                  selected: _days & (1 << i) != 0,
                  onSelected: (_) => setState(() => _days ^= (1 << i)),
                ),
            ],
          ),
          Row(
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
          TextField(
            controller: _label,
            maxLength: labelMaxLen,
            textCapitalization: TextCapitalization.characters,
            decoration: const InputDecoration(
              labelText: 'Label (shown on the clock)',
              border: OutlineInputBorder(),
            ),
          ),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              for (final p in labelPresets)
                ActionChip(
                  label: Text(p),
                  onPressed: () => setState(() => _label.text = p),
                ),
            ],
          ),
          const SizedBox(height: 20),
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
          const SizedBox(height: 16),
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
          const SizedBox(height: 28),
          FilledButton.icon(
            onPressed: _busy ? null : _save,
            icon: const Icon(Icons.save),
            label: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(_isNew ? 'Add alarm' : 'Save changes'),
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
    );
  }
}
