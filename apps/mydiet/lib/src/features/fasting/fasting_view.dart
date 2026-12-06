import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/fasting.dart';
import '../../data/database.dart';
import '../../data/reminder_scheduler.dart';
import '../../ui/design/components.dart';
import '../../ui/design/tokens.dart';
import '../../ui/format.dart';
import '../../ui/widgets.dart';

/// Settings of the fasting tracker.
const fastingProtocolKey = 'fastingProtocol';
const fastingCustomHoursKey = 'fastingCustomHours';
const fastingNotifyKey = 'fastingNotify';

FastingProtocol protocolFromSettings(String? id, String? customHours) =>
    protocolById(id, customHours: double.tryParse(customHours ?? ''));

/// Schedules (or removes) the notification "Fastenziel erreicht" for the running fast.
Future<void> syncFastGoalNotification(AppDatabase db) async {
  try {
    final open = await db.activeFast();
    final notify = (await db.watchSetting(fastingNotifyKey).first) != 'false';
    if (open == null || !notify) {
      await reminderScheduler.scheduleFastGoal(null);
      return;
    }
    final st = FastingState(start: open.startAt, now: DateTime.now(), targetHours: open.targetHours);
    await reminderScheduler.scheduleFastGoal(
      st.endsAt,
      body: '${n1opt(open.targetHours)} Stunden geschafft. Du kannst dein Fasten jetzt beenden.',
    );
  } catch (_) {
    // Notifications are a convenience; the timer works without them.
  }
}

Future<void> startFasting(BuildContext context, FastingProtocol p, DateTime at) async {
  final db = context.db;
  try {
    await db.startFast(targetHours: p.fastHours, at: at);
    if ((await db.watchSetting(fastingNotifyKey).first) != 'false') await reminderScheduler.requestPermission();
    await syncFastGoalNotification(db);
  } catch (e) {
    if (context.mounted) showMessage(context, errorText(e));
  }
}

/// Start with the time of the last meal ("Früher begonnen").
Future<void> startFastingEarlier(BuildContext context, FastingProtocol p) async {
  final now = DateTime.now();
  final time = await showTimePicker(
    context: context,
    initialTime: TimeOfDay(hour: (now.hour + 22) % 24, minute: 0),
    helpText: 'Letzte Mahlzeit um',
  );
  if (time == null || !context.mounted) return;
  var start = DateTime(now.year, now.month, now.day, time.hour, time.minute);
  if (start.isAfter(now)) start = DateTime(now.year, now.month, now.day - 1, time.hour, time.minute);
  await startFasting(context, p, start);
}

Future<void> endFasting(BuildContext context) async {
  final db = context.db;
  try {
    await db.endFast();
    await syncFastGoalNotification(db);
    if (context.mounted) showMessage(context, 'Fasten beendet. Guten Appetit!');
  } catch (e) {
    if (context.mounted) showMessage(context, errorText(e));
  }
}

String _dateTime(DateTime d) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(d.year, d.month, d.day);
  final time = timeOfDay(d.hour * 60 + d.minute);
  if (day == today) return 'heute $time';
  if (day == today.subtract(const Duration(days: 1))) return 'gestern $time';
  if (day == today.add(const Duration(days: 1))) return 'morgen $time';
  return '${dateShort(d)} $time';
}

/// Fasting page: the "Fasten" tab under "Essen" and the page behind the dashboard tile.
class FastingPage extends StatelessWidget {
  const FastingPage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Intervallfasten')),
    body: Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 900), child: const FastingView()),
    ),
  );
}

class FastingView extends StatefulWidget {
  const FastingView({super.key});

  @override
  State<FastingView> createState() => _FastingViewState();
}

class _FastingViewState extends State<FastingView> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final db = context.db;
    return StreamBuilder<List<Object?>>(
      stream: combineLatest([
        db.watchFasting(limit: 200),
        db.watchSetting(fastingProtocolKey),
        db.watchSetting(fastingCustomHoursKey),
        db.watchSetting(fastingNotifyKey),
      ]),
      builder: (context, snap) {
        final v = snap.data;
        if (v == null) return const SizedBox(height: 60);
        final sessions = v[0] as List<FastingSession>;
        final protocol = protocolFromSettings(v[1] as String?, v[2] as String?);
        final notify = v[3] != 'false';
        final open = sessions.where((s) => s.endAt == null).firstOrNull;
        final now = DateTime.now();
        final spans = [for (final s in sessions) (start: s.startAt, end: s.endAt, targetHours: s.targetHours)];
        final wide = MediaQuery.sizeOf(context).width >= 900;
        final timer = _TimerCard(open: open, protocol: protocol, now: now);
        final phases = _PhasesCard(elapsed: open == null ? null : now.difference(open.startAt));
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          children: [
            if (wide)
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: timer),
                    const SizedBox(width: 12),
                    Expanded(child: phases),
                  ],
                ),
              )
            else ...[
              timer,
              const SizedBox(height: 12),
              phases,
            ],
            const SizedBox(height: 12),
            _PlanCard(protocol: protocol, notify: notify, running: open != null),
            const SizedBox(height: 12),
            _StatsCard(stats: fastingStats(spans, now), byDay: fastHoursByDay(spans, now)),
            const SizedBox(height: 12),
            _HistoryCard(sessions: sessions, protocol: protocol),
          ],
        );
      },
    );
  }
}

class _TimerCard extends StatelessWidget {
  const _TimerCard({required this.open, required this.protocol, required this.now});
  final FastingSession? open;
  final FastingProtocol protocol;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final tk = context.tokens;
    final open = this.open;
    final st = open == null ? null : FastingState(start: open.startAt, now: now, targetHours: open.targetHours);
    final ringColor = st != null && st.reached ? tk.good : tk.primary;
    final center = st == null
        ? Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Nicht am Fasten', style: t.textTheme.bodyMedium?.copyWith(color: tk.muted)),
              Text(protocol.label, style: numberStyle(36, color: tk.ink)),
              Text('${n1opt(protocol.fastHours)} h fasten', style: t.textTheme.bodySmall),
            ],
          )
        : Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(st.reached ? 'Ziel erreicht' : 'Gefastet', style: t.textTheme.bodyMedium?.copyWith(color: tk.muted)),
              Text(formatHm(st.elapsed), style: numberStyle(40, color: tk.ink)),
              Text(
                st.reached ? '+${formatHm(st.elapsed - st.target)} über Ziel' : 'noch ${formatHm(st.remaining)}',
                style: t.textTheme.bodySmall,
              ),
            ],
          );
    return SectionCard(
      title: open == null ? 'Fasten-Timer' : 'Du fastest',
      icon: Icons.timer_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Stack(
              alignment: Alignment.center,
              children: [
                ConcentricRings(
                  size: 220,
                  stroke: 16,
                  rings: [RingValue(st?.progress ?? 0, ringColor)],
                  semanticLabel: st == null
                      ? 'Kein Fasten aktiv'
                      : 'Gefastet ${formatHm(st.elapsed)} von ${n1opt(st.targetHours)} Stunden',
                ),
                Padding(padding: const EdgeInsets.all(28), child: center),
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (open != null && st != null) ...[
            Row(
              children: [
                Expanded(
                  child: _TimeBox(
                    label: 'Beginn',
                    value: _dateTime(open.startAt),
                    onEdit: () => editFast(context, open, protocol),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _TimeBox(label: 'Ziel (${n1opt(open.targetHours)} h)', value: _dateTime(st.endsAt)),
                ),
              ],
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: () => endFasting(context),
              icon: const Icon(Icons.stop),
              label: const Text('Fasten beenden'),
            ),
          ] else
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () => startFasting(context, protocol, DateTime.now()),
                    icon: const Icon(Icons.play_arrow),
                    label: const Text('Jetzt starten'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => startFastingEarlier(context, protocol),
                    child: const Text('Früher begonnen'),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _TimeBox extends StatelessWidget {
  const _TimeBox({required this.label, required this.value, this.onEdit});
  final String label;
  final String value;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final tk = context.tokens;
    final t = Theme.of(context);
    return Material(
      color: tk.surface2,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onEdit,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: t.textTheme.bodySmall?.copyWith(color: tk.muted)),
                    Text(value, style: t.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w700)),
                  ],
                ),
              ),
              if (onEdit != null) Icon(Icons.edit_outlined, size: 18, color: tk.muted, semanticLabel: 'Beginn ändern'),
            ],
          ),
        ),
      ),
    );
  }
}

class _PhasesCard extends StatelessWidget {
  const _PhasesCard({required this.elapsed});

  /// Time since the start of the running fast, null without one.
  final Duration? elapsed;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final tk = context.tokens;
    final current = elapsed == null ? -1 : phaseIndexAt(elapsed!);
    return SectionCard(
      title: 'Fastenphasen',
      icon: Icons.timeline,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, p) in fastingPhases.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 44,
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: i == current ? tk.primary : (i < current ? tk.primarySoft : tk.surface2),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      '${n0(p.fromHours)} h',
                      style: numberStyle(14, color: i == current ? tk.onPrimary : tk.ink),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          i == current ? '${p.title} · jetzt' : p.title,
                          style: t.textTheme.bodyLarge?.copyWith(
                            fontWeight: i == current ? FontWeight.w800 : FontWeight.w600,
                          ),
                        ),
                        if (i == current || current < 0) Text(p.text, style: t.textTheme.bodySmall),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          Text(fastingPhaseNote, style: t.textTheme.bodySmall?.copyWith(color: tk.muted)),
        ],
      ),
    );
  }
}

class _PlanCard extends StatelessWidget {
  const _PlanCard({required this.protocol, required this.notify, required this.running});
  final FastingProtocol protocol;
  final bool notify;
  final bool running;

  @override
  Widget build(BuildContext context) {
    final db = context.db;
    final t = Theme.of(context);
    final tk = context.tokens;
    return SectionCard(
      title: 'Fastenplan',
      icon: Icons.tune,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final p in fastingProtocols)
                ChoiceChip(
                  label: Text(p.label),
                  selected: p.id == protocol.id,
                  onSelected: (_) => db.setSetting(fastingProtocolKey, p.id),
                ),
              ChoiceChip(
                label: Text(
                  protocol.id == customProtocolId ? 'Eigene: ${n1opt(protocol.fastHours)} h' : 'Eigene Dauer …',
                ),
                selected: protocol.id == customProtocolId,
                onSelected: (_) => _custom(context),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            protocol.fastHours < 24
                ? '${n1opt(protocol.fastHours)} Stunden fasten, ${n1opt(protocol.eatingHours)} Stunden essen.'
                : '${n1opt(protocol.fastHours)} Stunden fasten.',
            style: t.textTheme.bodyMedium,
          ),
          if (running)
            Text(
              'Ein neuer Plan gilt ab der nächsten Fastenzeit. Das Ziel der laufenden änderst du über „Beginn“.',
              style: t.textTheme.bodySmall,
            ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Benachrichtigen, wenn das Ziel erreicht ist'),
            value: notify,
            onChanged: (on) async {
              await db.setSetting(fastingNotifyKey, on ? 'true' : 'false');
              if (on) await reminderScheduler.requestPermission();
              await syncFastGoalNotification(db);
            },
          ),
          Text(fastingSafetyNote, style: t.textTheme.bodySmall?.copyWith(color: tk.muted)),
        ],
      ),
    );
  }

  Future<void> _custom(BuildContext context) async {
    final db = context.db;
    final ctrl = TextEditingController(text: numField(protocol.fastHours));
    final formKey = GlobalKey<FormState>();
    final hours = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Eigene Fastendauer'),
        content: Form(
          key: formKey,
          child: TextFormField(
            controller: ctrl,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Stunden', suffixText: 'h'),
            validator: numRange(minFastHours, maxFastHours),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Abbrechen')),
          FilledButton(
            onPressed: () {
              if (formKey.currentState!.validate()) Navigator.pop(ctx, parseNum(ctrl.text));
            },
            child: const Text('Übernehmen'),
          ),
        ],
      ),
    );
    if (hours == null) return;
    await db.setSetting(fastingCustomHoursKey, hours.toString());
    await db.setSetting(fastingProtocolKey, customProtocolId);
  }
}

class _StatsCard extends StatelessWidget {
  const _StatsCard({required this.stats, required this.byDay});
  final FastingStats stats;
  final List<({DateTime day, double hours})> byDay;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final tk = context.tokens;
    final share = stats.reachedShare;
    final maxH = byDay.fold(16.0, (a, b) => b.hours > a ? b.hours : a);
    return SectionCard(
      title: 'Letzte ${stats.days} Tage',
      icon: Icons.bar_chart,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (stats.count == 0)
            Text('Noch keine abgeschlossene Fastenzeit.', style: t.textTheme.bodyMedium)
          else
            StatStrip(
              items: [
                ('Anzahl', n0(stats.count), tk.primary),
                ('Ø Dauer', '${n1opt(stats.averageHours!)} h', tk.protein),
                ('Längste', '${n1opt(stats.longestHours!)} h', tk.carbs),
                ('Im Ziel', '${n0(share! * 100)} %', tk.good),
              ],
            ),
          const SizedBox(height: 16),
          Semantics(
            label:
                'Fastenstunden der letzten 7 Tage: '
                '${[for (final d in byDay) '${weekdayShort(d.day)} ${n1opt(d.hours)}'].join(', ')}',
            excludeSemantics: true,
            child: SizedBox(
              height: 140,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (final d in byDay)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            if (d.hours > 0)
                              Text(
                                n0(d.hours),
                                style: numberStyle(12, color: tk.muted, weight: FontWeight.w600),
                              ),
                            const SizedBox(height: 2),
                            Container(
                              height: d.hours <= 0 ? 3 : 4 + 70 * (d.hours / maxH),
                              decoration: BoxDecoration(
                                color: d.hours > 0 ? tk.primary : tk.track,
                                borderRadius: BorderRadius.circular(4),
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(weekdayShort(d.day), style: t.textTheme.bodySmall),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          Text(
            'Stunden je Tag, gezählt am Tag des Fastenendes.',
            style: t.textTheme.bodySmall?.copyWith(color: tk.muted),
          ),
        ],
      ),
    );
  }
}

class _HistoryCard extends StatelessWidget {
  const _HistoryCard({required this.sessions, required this.protocol});
  final List<FastingSession> sessions;
  final FastingProtocol protocol;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final tk = context.tokens;
    final done = sessions.where((s) => s.endAt != null).take(30).toList();
    return SectionCard(
      title: 'Verlauf',
      icon: Icons.history,
      trailing: TextButton.icon(
        onPressed: () => editFast(context, null, protocol),
        icon: const Icon(Icons.add, size: 18),
        label: const Text('Nachtragen'),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (done.isEmpty) Text('Abgeschlossene Fastenzeiten erscheinen hier.', style: t.textTheme.bodyMedium),
          for (final s in done)
            Builder(
              builder: (context) {
                final d = s.endAt!.difference(s.startAt);
                final reached = d.inMinutes >= (s.targetHours * 60).round();
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    reached ? Icons.check_circle : Icons.radio_button_unchecked,
                    color: reached ? tk.good : tk.muted,
                    semanticLabel: reached ? 'Ziel erreicht' : 'Ziel nicht erreicht',
                  ),
                  title: Text('${formatHm(d)} von ${n1opt(s.targetHours)} h'),
                  subtitle: Text('${_dateTime(s.startAt)} bis ${_dateTime(s.endAt!)}'),
                  trailing: const Icon(Icons.edit_outlined),
                  onTap: () => editFast(context, s, protocol),
                );
              },
            ),
        ],
      ),
    );
  }
}

/// Edit a fast ([fast] null = add a finished one afterwards).
Future<void> editFast(BuildContext context, FastingSession? fast, FastingProtocol protocol) async {
  final result = await showDialog<_EditResult>(
    context: context,
    builder: (_) => _FastEditDialog(fast: fast, protocol: protocol),
  );
  if (result == null || !context.mounted) return;
  final db = context.db;
  try {
    if (result.delete) {
      await db.deleteFast(fast!.id);
    } else if (fast == null) {
      await db.addFast(start: result.start, end: result.end!, targetHours: result.targetHours);
    } else {
      await db.updateFast(fast.id, start: result.start, end: result.end, targetHours: result.targetHours);
    }
    await syncFastGoalNotification(db);
  } catch (e) {
    if (context.mounted) showMessage(context, errorText(e));
  }
}

class _EditResult {
  const _EditResult(this.start, this.end, this.targetHours, {this.delete = false});
  final DateTime start;
  final DateTime? end;
  final double targetHours;
  final bool delete;
}

class _FastEditDialog extends StatefulWidget {
  const _FastEditDialog({required this.fast, required this.protocol});
  final FastingSession? fast;
  final FastingProtocol protocol;

  @override
  State<_FastEditDialog> createState() => _FastEditDialogState();
}

class _FastEditDialogState extends State<_FastEditDialog> {
  late DateTime _start;
  late DateTime? _end;
  late double _target;

  bool get _running => widget.fast != null && widget.fast!.endAt == null;

  @override
  void initState() {
    super.initState();
    final f = widget.fast;
    final now = DateTime.now();
    _target = f?.targetHours ?? widget.protocol.fastHours;
    _start = f?.startAt ?? DateTime(now.year, now.month, now.day - 1, 20);
    _end = f == null ? _start.add(Duration(minutes: (_target * 60).round())) : f.endAt;
    if (_end != null && _end!.isAfter(now)) _end = DateTime(now.year, now.month, now.day, now.hour, now.minute);
  }

  Future<DateTime?> _pick(DateTime initial) async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: initial.isAfter(now) ? now : initial,
      firstDate: DateTime(now.year - 2),
      lastDate: now,
    );
    if (date == null || !mounted) return null;
    final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(initial));
    if (time == null) return null;
    return DateTime(date.year, date.month, date.day, time.hour, time.minute);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final targets = {...fastingProtocols.map((p) => p.fastHours), _target}.toList()..sort();
    final error = checkFastTimes(start: _start, end: _end, now: DateTime.now());
    return AlertDialog(
      title: Text(widget.fast == null ? 'Fastenzeit nachtragen' : (_running ? 'Laufendes Fasten' : 'Fastenzeit')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.play_arrow),
            title: const Text('Beginn (letzte Mahlzeit)'),
            subtitle: Text(_dateTime(_start)),
            onTap: () async {
              final v = await _pick(_start);
              if (v != null) setState(() => _start = v);
            },
          ),
          if (!_running)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.stop),
              title: const Text('Ende'),
              subtitle: Text(_dateTime(_end!)),
              onTap: () async {
                final v = await _pick(_end!);
                if (v != null) setState(() => _end = v);
              },
            ),
          DropdownButtonFormField<double>(
            initialValue: _target,
            decoration: const InputDecoration(labelText: 'Ziel'),
            items: [for (final h in targets) DropdownMenuItem(value: h, child: Text('${n1opt(h)} Stunden'))],
            onChanged: (v) => setState(() => _target = v ?? _target),
          ),
          if (_end != null && error == null) ...[
            const SizedBox(height: 8),
            Text('Dauer: ${formatHm(_end!.difference(_start))}', style: t.textTheme.bodyMedium),
          ],
          if (error != null) ...[
            const SizedBox(height: 8),
            Text(error, style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.error)),
          ],
        ],
      ),
      actions: [
        if (widget.fast != null)
          TextButton(
            onPressed: () => Navigator.pop(context, _EditResult(_start, _end, _target, delete: true)),
            child: const Text('Löschen'),
          ),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
        FilledButton(
          onPressed: error == null ? () => Navigator.pop(context, _EditResult(_start, _end, _target)) : null,
          child: const Text('Speichern'),
        ),
      ],
    );
  }
}
