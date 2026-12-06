/// Intermittent fasting: protocols, timer state, phases and statistics. Pure Dart, unit tested.
/// Rechenwege: docs/BERECHNUNGEN.md, Abschnitt „Intervallfasten“.
library;

class FastingProtocol {
  const FastingProtocol(this.id, this.label, this.fastHours);
  final String id;
  final String label;
  final double fastHours;

  double get eatingHours => 24 - fastHours;
}

const fastingProtocols = <FastingProtocol>[
  FastingProtocol('12_12', '12:12', 12),
  FastingProtocol('14_10', '14:10', 14),
  FastingProtocol('16_8', '16:8', 16),
  FastingProtocol('18_6', '18:6', 18),
  FastingProtocol('20_4', '20:4', 20),
  FastingProtocol('omad', 'Eine Mahlzeit (23:1)', 23),
  FastingProtocol('36', '36 Stunden', 36),
];

/// Id of the protocol with a user-chosen length (setting `fastingCustomHours`).
const customProtocolId = 'custom';

/// Allowed range for a fasting goal in hours (also checked by the database).
const minFastHours = 1.0;
const maxFastHours = 72.0;

FastingProtocol protocolById(String? id, {double? customHours}) {
  if (id == customProtocolId) {
    final h = (customHours ?? 16).clamp(minFastHours, maxFastHours).toDouble();
    return FastingProtocol(customProtocolId, 'Eigene Dauer', h);
  }
  return fastingProtocols.where((p) => p.id == id).firstOrNull ?? fastingProtocols[2];
}

class FastingState {
  const FastingState({required this.start, required this.now, required this.targetHours});
  final DateTime start;
  final DateTime now;
  final double targetHours;

  Duration get elapsed => now.isBefore(start) ? Duration.zero : now.difference(start);
  Duration get target => Duration(minutes: (targetHours * 60).round());
  Duration get remaining => elapsed >= target ? Duration.zero : target - elapsed;
  double get progress => target.inSeconds == 0 ? 1 : (elapsed.inSeconds / target.inSeconds).clamp(0, 1).toDouble();
  bool get reached => elapsed >= target;
  DateTime get endsAt => start.add(target);
  FastingPhase get phase => phaseAt(elapsed);
}

/// Hours and minutes, e.g. "15:42 h".
String formatHm(Duration d) {
  final h = d.inMinutes ~/ 60;
  final m = d.inMinutes % 60;
  return '$h:${m.toString().padLeft(2, '0')} h';
}

// ------------------------------------------------------------------ phases

/// A rough stage of a fast, counted from the last meal. Orientation only: when the body switches
/// depends on the last meal, activity and metabolism. No health promises, no diagnosis.
class FastingPhase {
  const FastingPhase(this.fromHours, this.title, this.text);
  final double fromHours;
  final String title;
  final String text;
}

const fastingPhases = <FastingPhase>[
  FastingPhase(0, 'Verdauung', 'Die letzte Mahlzeit wird verdaut, Blutzucker und Insulin steigen und sinken wieder.'),
  FastingPhase(
    4,
    'Speicher werden genutzt',
    'Der Blutzucker ist wieder im Normalbereich. Energie kommt jetzt vor allem aus den Kohlenhydratspeichern der Leber.',
  ),
  FastingPhase(
    12,
    'Mehr Fettverbrennung',
    'Die Kohlenhydratspeicher werden kleiner, der Körper nutzt zunehmend Fett als Energiequelle.',
  ),
  FastingPhase(
    18,
    'Ketonkörper steigen',
    'Die Leber bildet aus Fett vermehrt Ketonkörper als zusätzliche Energiequelle.',
  ),
  FastingPhase(
    24,
    'Lange Fastenzeit',
    'Ab hier nur mit Erfahrung. Viel trinken und bei Schwindel oder Unwohlsein das Fasten beenden.',
  ),
];

const fastingPhaseNote =
    'Grobe Anhaltspunkte ab der letzten Mahlzeit. Wann der Körper umschaltet, hängt von Mahlzeit, '
    'Bewegung und Stoffwechsel ab. Keine medizinische Aussage.';

const fastingSafetyNote =
    'Fasten ist nicht für alle geeignet, etwa in Schwangerschaft und Stillzeit, bei Essstörungen, unter 18 '
    'oder bei Diabetes mit Medikamenten. Im Zweifel vorher ärztlich abklären.';

FastingPhase phaseAt(Duration elapsed) {
  final h = elapsed.inMinutes / 60;
  return fastingPhases.lastWhere((p) => h >= p.fromHours, orElse: () => fastingPhases.first);
}

/// Index of [phaseAt] in [fastingPhases].
int phaseIndexAt(Duration elapsed) => fastingPhases.indexOf(phaseAt(elapsed));

// ------------------------------------------------------------------ validation

/// Checks a fast's times. Returns a German error text or null. [end] null = still running.
String? checkFastTimes({required DateTime start, DateTime? end, required DateTime now}) {
  final tolerance = now.add(const Duration(minutes: 1));
  if (start.isAfter(tolerance)) return 'Der Beginn liegt in der Zukunft.';
  if (end != null) {
    if (end.isAfter(tolerance)) return 'Das Ende liegt in der Zukunft.';
    if (!end.isAfter(start)) return 'Das Ende liegt vor dem Beginn.';
    if (end.difference(start) > const Duration(hours: 168)) return 'Eine Fastenzeit darf höchstens 7 Tage dauern.';
  }
  return null;
}

/// Whether two fasts overlap; a running fast ([aEnd]/[bEnd] null) lasts until [now].
bool fastsOverlap(DateTime aStart, DateTime? aEnd, DateTime bStart, DateTime? bEnd, DateTime now) {
  final ae = aEnd ?? now, be = bEnd ?? now;
  return aStart.isBefore(be) && bStart.isBefore(ae);
}

// ------------------------------------------------------------------ statistics

typedef FastSpan = ({DateTime start, DateTime? end, double targetHours});

/// Average length of finished fasts in hours, or null.
double? averageFastHours(Iterable<({DateTime start, DateTime? end})> sessions) {
  final done = [
    for (final s in sessions)
      if (s.end != null && s.end!.isAfter(s.start)) s.end!.difference(s.start).inMinutes / 60,
  ];
  if (done.isEmpty) return null;
  return done.reduce((a, b) => a + b) / done.length;
}

class FastingStats {
  const FastingStats({
    required this.days,
    required this.count,
    required this.reached,
    required this.averageHours,
    required this.longestHours,
    required this.totalHours,
  });

  /// Window in days, counted back from today (inclusive).
  final int days;

  /// Finished fasts that ended in the window.
  final int count;

  /// Of those, how many lasted at least their goal.
  final int reached;
  final double? averageHours;
  final double? longestHours;
  final double totalHours;

  /// Share of fasts that reached their goal (0–1), null without fasts.
  double? get reachedShare => count == 0 ? null : reached / count;
}

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

/// Statistics over finished fasts that ended within the last [days] calendar days (today included).
/// A running fast does not count yet.
FastingStats fastingStats(Iterable<FastSpan> sessions, DateTime now, {int days = 30}) {
  final from = DateTime(now.year, now.month, now.day - days + 1);
  final hours = <double>[];
  var reached = 0;
  for (final s in sessions) {
    final end = s.end;
    if (end == null || !end.isAfter(s.start) || end.isBefore(from) || end.isAfter(now)) continue;
    final h = end.difference(s.start).inMinutes / 60;
    hours.add(h);
    if (h + 1e-9 >= s.targetHours) reached++;
  }
  final total = hours.fold(0.0, (a, b) => a + b);
  return FastingStats(
    days: days,
    count: hours.length,
    reached: reached,
    averageHours: hours.isEmpty ? null : total / hours.length,
    longestHours: hours.isEmpty ? null : hours.reduce((a, b) => a > b ? a : b),
    totalHours: total,
  );
}

/// Fasting hours per day for the last [days] days (oldest first). Each finished fast counts for the day it
/// ended (so a fast from 20:00 to 12:00 belongs to the next day); several fasts on one day add up.
List<({DateTime day, double hours})> fastHoursByDay(Iterable<FastSpan> sessions, DateTime now, {int days = 7}) {
  final today = _day(now);
  final out = [for (var i = days - 1; i >= 0; i--) (day: DateTime(today.year, today.month, today.day - i), hours: 0.0)];
  for (final s in sessions) {
    final end = s.end;
    if (end == null || !end.isAfter(s.start)) continue;
    final i = out.indexWhere((e) => e.day == _day(end));
    if (i < 0) continue;
    out[i] = (day: out[i].day, hours: out[i].hours + end.difference(s.start).inMinutes / 60);
  }
  return out;
}
