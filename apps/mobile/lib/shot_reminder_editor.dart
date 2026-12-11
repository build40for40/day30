import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'data/database.dart';
import 'data/projects_repository.dart';
import 'shot_reminders.dart';
import 'theme.dart';

Future<void> editShotReminders(
  BuildContext context, {
  required ShotReminders reminders,
  required ProjectsRepository projects,
  required String creatorId,
  required int projectId,
  required List<Shot> shots,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  useSafeArea: true,
  builder: (context) => FractionallySizedBox(
    heightFactor: 0.86,
    child: _ReminderEditor(
      shots: shots.where((shot) => shot.status == ShotStatus.toDo).toList(),
      now: reminders.clock.now,
      save: (times) => reminders.save(
        projects: projects,
        creatorId: creatorId,
        projectId: projectId,
        times: times,
      ),
    ),
  ),
);

class _ReminderEditor extends StatefulWidget {
  const _ReminderEditor({
    required this.shots,
    required this.now,
    required this.save,
  });

  final List<Shot> shots;
  final DateTime Function() now;
  final Future<bool> Function(Map<int, DateTime>) save;

  @override
  State<_ReminderEditor> createState() => _ReminderEditorState();
}

class _ReminderEditorState extends State<_ReminderEditor> {
  final _times = <int, TimeOfDay>{};
  final _selected = <int>{};
  late DateTime _day;
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final now = widget.now();
    _day = DateUtils.dateOnly(now);
    final last = math.max(0, widget.shots.length - 1);
    final checkpoints = {0, last ~/ 2, last};
    final saved = [
      for (final shot in widget.shots)
        if (shot.reminderAt case final time? when time.isAfter(now)) time,
    ]..sort();
    if (saved.isNotEmpty) _day = DateUtils.dateOnly(saved.first);
    for (final (index, shot) in widget.shots.indexed) {
      final minutes = 8 * 60 + 30 + (570 * index ~/ math.max(1, last));
      final savedTime = shot.reminderAt;
      _times[shot.id] = savedTime == null
          ? TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60)
          : TimeOfDay.fromDateTime(savedTime);
      if (saved.isEmpty
          ? checkpoints.contains(index)
          : saved.contains(savedTime)) {
        _selected.add(shot.id);
      }
    }
    if (saved.isEmpty &&
        _selected.isNotEmpty &&
        _selected.every((id) => !_at(id).isAfter(now))) {
      _day = DateTime(_day.year, _day.month, _day.day + 1);
    }
    _selected.removeWhere((id) => !_at(id).isAfter(now));
  }

  DateTime _at(int id) {
    final time = _times[id]!;
    return DateTime(_day.year, _day.month, _day.day, time.hour, time.minute);
  }

  Future<void> _pickDay() async {
    final now = DateUtils.dateOnly(widget.now());
    final date = await showDatePicker(
      context: context,
      initialDate: _day.isBefore(now) ? now : _day,
      firstDate: now,
      lastDate: DateTime(now.year + 1, now.month, now.day),
    );
    if (mounted && date != null) setState(() => _day = date);
  }

  Future<void> _pickTime(int id) async {
    final time = await showTimePicker(
      context: context,
      initialTime: _times[id]!,
    );
    if (!mounted || time == null) return;
    setState(() {
      _times[id] = time;
      _selected.add(id);
      _error = null;
    });
  }

  Future<void> _save() async {
    final times = {for (final id in _selected) id: _at(id)};
    if (times.values.any((time) => !time.isAfter(widget.now()))) {
      setState(() => _error = 'Choose times that haven’t passed.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final allowed = await widget.save(times);
      if (!mounted) return;
      if (!allowed) {
        setState(() => _error = 'Allow notifications in your phone settings.');
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            times.isEmpty
                ? 'Shot reminders cleared.'
                : '${times.length} shot ${times.length == 1 ? 'reminder' : 'reminders'} set.',
          ),
        ),
      );
      Navigator.of(context).pop();
    } on Object {
      if (mounted) {
        setState(() => _error = 'Couldn’t save your reminders. Try again.');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final date = MaterialLocalizations.of(context).formatMediumDate(_day);
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Brand.margin, 0, Brand.margin, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Shot reminders', style: text.headlineMedium),
            const SizedBox(height: 4),
            const Text('Pick the shots you want a nudge for.'),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: _saving ? null : _pickDay,
                icon: const Icon(Icons.calendar_today_outlined, size: 18),
                label: Text(date),
              ),
            ),
            Expanded(
              child: ListView(
                children: [
                  for (final shot in widget.shots)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Checkbox(
                        value: _selected.contains(shot.id),
                        onChanged: _saving
                            ? null
                            : (checked) => setState(() {
                                if (checked == true) {
                                  _selected.add(shot.id);
                                } else {
                                  _selected.remove(shot.id);
                                }
                              }),
                      ),
                      title: Text(shot.title),
                      trailing: TextButton(
                        onPressed: _saving ? null : () => _pickTime(shot.id),
                        child: Text(_times[shot.id]!.format(context)),
                      ),
                    ),
                  if (widget.shots.isEmpty)
                    const Text('All your shots are filmed.'),
                ],
              ),
            ),
            if (_error case final error?)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    error,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              ),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: Text(_saving ? 'Saving…' : 'Save reminders'),
            ),
          ],
        ),
      ),
    );
  }
}
