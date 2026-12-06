import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/fasting.dart';
import '../../data/database.dart';
import '../../ui/format.dart';
import '../../ui/widgets.dart';
import 'fasting_view.dart';

/// Dashboard tile: timer, start/stop and plan. Tap opens the fasting page.
class FastingCard extends StatefulWidget {
  const FastingCard({super.key});

  @override
  State<FastingCard> createState() => _FastingCardState();
}

class _FastingCardState extends State<FastingCard> {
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
    final t = Theme.of(context);
    return SectionCard(
      title: 'Intervallfasten',
      icon: Icons.timer_outlined,
      onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const FastingPage())),
      child: StreamBuilder<List<Object?>>(
        stream: combineLatest([
          db.watchFasting(limit: 14),
          db.watchSetting(fastingProtocolKey),
          db.watchSetting(fastingCustomHoursKey),
        ]),
        builder: (context, snap) {
          final v = snap.data;
          if (v == null) return const SizedBox(height: 60);
          final sessions = v[0] as List<FastingSession>;
          final protocol = protocolFromSettings(v[1] as String?, v[2] as String?);
          final open = sessions.where((s) => s.endAt == null).firstOrNull;
          final avg = averageFastHours([for (final s in sessions) (start: s.startAt, end: s.endAt)]);
          if (open == null) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Plan: ${protocol.label} · ${n0(protocol.fastHours)} h fasten',
                        style: t.textTheme.bodyLarge,
                      ),
                    ),
                    PopupMenuButton<String>(
                      tooltip: 'Fastenplan',
                      icon: const Icon(Icons.tune),
                      onSelected: (id) => db.setSetting(fastingProtocolKey, id),
                      itemBuilder: (_) => [
                        for (final p in fastingProtocols)
                          CheckedPopupMenuItem(value: p.id, checked: p.id == protocol.id, child: Text(p.label)),
                      ],
                    ),
                  ],
                ),
                if (avg != null)
                  Text(
                    'Ø ${n1opt(avg)} h in den letzten ${sessions.where((s) => s.endAt != null).length} Fastenzeiten',
                    style: t.textTheme.bodySmall,
                  ),
                const SizedBox(height: 8),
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
                    OutlinedButton(
                      onPressed: () => startFastingEarlier(context, protocol),
                      child: const Text('Früher begonnen'),
                    ),
                  ],
                ),
              ],
            );
          }
          final st = FastingState(start: open.startAt, now: DateTime.now(), targetHours: open.targetHours);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          formatHm(st.elapsed),
                          style: t.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
                        ),
                        Text(
                          st.reached
                              ? 'Ziel von ${n1opt(open.targetHours)} h erreicht'
                              : 'noch ${formatHm(st.remaining)} · Ende ${timeOfDay(st.endsAt.hour * 60 + st.endsAt.minute)}',
                          style: t.textTheme.bodySmall,
                        ),
                        Text('Phase: ${st.phase.title}', style: t.textTheme.bodySmall),
                      ],
                    ),
                  ),
                  FilledButton.tonal(onPressed: () => endFasting(context), child: const Text('Beenden')),
                ],
              ),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(value: st.progress, minHeight: 8),
              ),
            ],
          );
        },
      ),
    );
  }
}
