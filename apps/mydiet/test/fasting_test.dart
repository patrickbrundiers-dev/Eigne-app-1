import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mydiet_ai/src/core/fasting.dart';
import 'package:mydiet_ai/src/data/database.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('Fastenpläne', () {
    test('Feste Pläne, eigene Dauer und Rückfall auf 16:8', () {
      expect(protocolById('12_12').eatingHours, 12);
      expect(protocolById(null).id, '16_8');
      final custom = protocolById(customProtocolId, customHours: 15.5);
      expect(custom.fastHours, 15.5);
      expect(custom.eatingHours, 8.5);
      expect(protocolById(customProtocolId, customHours: 500).fastHours, maxFastHours);
      expect(protocolById(customProtocolId).fastHours, 16);
    });
  });

  group('Fastenphasen', () {
    test('Phase nach Stunden seit der letzten Mahlzeit', () {
      expect(phaseAt(Duration.zero).title, 'Verdauung');
      expect(phaseAt(const Duration(hours: 3, minutes: 59)).title, 'Verdauung');
      expect(phaseAt(const Duration(hours: 4)).title, 'Speicher werden genutzt');
      expect(phaseAt(const Duration(hours: 13)).title, 'Mehr Fettverbrennung');
      expect(phaseAt(const Duration(hours: 20)).title, 'Ketonkörper steigen');
      expect(phaseAt(const Duration(hours: 40)).title, 'Lange Fastenzeit');
      expect(phaseIndexAt(const Duration(hours: 16)), 2);
      final s = FastingState(start: DateTime(2026, 1, 1, 20), now: DateTime(2026, 1, 2, 9), targetHours: 16);
      expect(s.phase.title, 'Mehr Fettverbrennung');
      // Phasen sind aufsteigend sortiert
      for (var i = 1; i < fastingPhases.length; i++) {
        expect(fastingPhases[i].fromHours, greaterThan(fastingPhases[i - 1].fromHours));
      }
    });
  });

  group('Prüfungen', () {
    final now = DateTime(2026, 6, 10, 12);
    test('Zeiten', () {
      expect(checkFastTimes(start: DateTime(2026, 6, 9, 20), end: DateTime(2026, 6, 10, 12), now: now), isNull);
      expect(checkFastTimes(start: DateTime(2026, 6, 9, 20), now: now), isNull);
      expect(checkFastTimes(start: DateTime(2026, 6, 10, 14), now: now), contains('Zukunft'));
      expect(
        checkFastTimes(start: DateTime(2026, 6, 9, 20), end: DateTime(2026, 6, 10, 13), now: now),
        contains('Zukunft'),
      );
      expect(
        checkFastTimes(start: DateTime(2026, 6, 9, 20), end: DateTime(2026, 6, 9, 19), now: now),
        contains('vor dem Beginn'),
      );
      expect(checkFastTimes(start: DateTime(2026, 6, 1), end: DateTime(2026, 6, 9), now: now), contains('7 Tage'));
    });

    test('Überschneidung', () {
      final a = DateTime(2026, 6, 8, 20), b = DateTime(2026, 6, 9, 12);
      expect(fastsOverlap(a, b, DateTime(2026, 6, 9, 11), DateTime(2026, 6, 9, 20), now), isTrue);
      expect(fastsOverlap(a, b, b, DateTime(2026, 6, 9, 20), now), isFalse); // Ende = Beginn ist erlaubt
      expect(fastsOverlap(a, null, DateTime(2026, 6, 10, 8), null, now), isTrue); // laufend bis jetzt
    });
  });

  group('Statistik', () {
    final now = DateTime(2026, 6, 10, 12);
    final sessions = <FastSpan>[
      (start: DateTime(2026, 6, 9, 20), end: DateTime(2026, 6, 10, 12), targetHours: 16), // 16 h, erreicht
      (start: DateTime(2026, 6, 8, 20), end: DateTime(2026, 6, 9, 10), targetHours: 16), // 14 h
      (start: DateTime(2026, 6, 7, 18), end: DateTime(2026, 6, 8, 14), targetHours: 18), // 20 h, erreicht
      (start: DateTime(2026, 6, 10, 13), end: null, targetHours: 16), // läuft, zählt nicht
      (start: DateTime(2026, 4, 1, 20), end: DateTime(2026, 4, 2, 12), targetHours: 16), // zu alt
    ];

    test('Kennzahlen der letzten 30 Tage', () {
      final s = fastingStats(sessions, now);
      expect(s.count, 3);
      expect(s.reached, 2);
      expect(s.reachedShare, closeTo(2 / 3, 1e-9));
      expect(s.averageHours, closeTo(50 / 3, 1e-9));
      expect(s.longestHours, 20);
      expect(s.totalHours, 50);
      final none = fastingStats(const [], now);
      expect(none.count, 0);
      expect(none.averageHours, isNull);
      expect(none.reachedShare, isNull);
    });

    test('Stunden je Tag zählen am Tag des Endes', () {
      final days = fastHoursByDay([
        ...sessions,
        (start: DateTime(2026, 6, 10, 0), end: DateTime(2026, 6, 10, 2), targetHours: 1),
      ], now);
      expect(days, hasLength(7));
      expect(days.first.day, DateTime(2026, 6, 4));
      expect(days.last.day, DateTime(2026, 6, 10));
      expect(days.last.hours, 18); // 16 h + 2 h
      expect(days[5].hours, 14);
      expect(days[4].hours, 20);
      expect(days[0].hours, 0);
    });
  });

  group('Datenbank', () {
    late AppDatabase db;
    setUp(() => db = AppDatabase(NativeDatabase.memory()));
    tearDown(() => db.close());

    test('Nachtragen, Bearbeiten, Löschen ohne Überschneidung', () async {
      final now = DateTime.now();
      final s1 = DateTime(now.year, now.month, now.day - 3, 20);
      final id = await db.addFast(start: s1, end: s1.add(const Duration(hours: 16)), targetHours: 16);
      // Überschneidet sich mit der ersten
      expect(
        () => db.addFast(
          start: s1.add(const Duration(hours: 10)),
          end: s1.add(const Duration(hours: 20)),
          targetHours: 16,
        ),
        throwsArgumentError,
      );
      final s2 = s1.add(const Duration(days: 1));
      final id2 = await db.addFast(start: s2, end: s2.add(const Duration(hours: 14)), targetHours: 16);
      // Bearbeiten: länger, aber nicht in die zweite hinein
      await db.updateFast(id, start: s1, end: s1.add(const Duration(hours: 18)), targetHours: 18);
      expect(
        () => db.updateFast(id, start: s1, end: s2.add(const Duration(hours: 1)), targetHours: 18),
        throwsArgumentError,
      );
      expect(() => db.updateFast(id, start: s1, end: s1, targetHours: 18), throwsArgumentError);
      expect(
        () => db.updateFast(id, start: s1, end: s1.add(const Duration(hours: 18)), targetHours: 0),
        throwsArgumentError,
      );
      final all = await db.watchFasting().first;
      final first = all.firstWhere((f) => f.id == id);
      expect(first.endAt, s1.add(const Duration(hours: 18)));
      expect(first.targetHours, 18);
      await db.deleteFast(id2);
      expect((await db.watchFasting().first).map((f) => f.id), [id]);
    });

    test('Laufendes Fasten: Beginn ändern, kein zweites offenes, nicht über ein früheres', () async {
      final now = DateTime.now();
      final prev = now.subtract(const Duration(hours: 30));
      await db.addFast(start: prev, end: prev.add(const Duration(hours: 16)), targetHours: 16);
      // Start vor dem Ende des letzten Fastens überschneidet sich
      expect(() => db.startFast(targetHours: 16, at: now.subtract(const Duration(hours: 20))), throwsArgumentError);
      final id = await db.startFast(targetHours: 16, at: now.subtract(const Duration(hours: 2)));
      await db.updateFast(id, start: now.subtract(const Duration(hours: 5)), targetHours: 18);
      final open = (await db.activeFast())!;
      expect(open.startAt, now.subtract(const Duration(hours: 5)));
      expect(open.targetHours, 18);
      expect(open.endAt, isNull);
      // Ein nachgetragenes Fasten darf nicht in das laufende hineinreichen
      expect(
        () => db.addFast(
          start: now.subtract(const Duration(hours: 6)),
          end: now.subtract(const Duration(hours: 4)),
          targetHours: 16,
        ),
        throwsArgumentError,
      );
    });
  });
}
