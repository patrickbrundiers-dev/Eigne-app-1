part of '../database.dart';

extension FastingDao on AppDatabase {
  // ---------------------------------------------------------------- fasting

  Stream<List<FastingSession>> watchFasting({int limit = 30}) =>
      (select(fastingSessions)
            ..where((f) => f.deletedAt.isNull())
            ..orderBy([(f) => OrderingTerm.desc(f.startAt)])
            ..limit(limit))
          .watch();

  Future<FastingSession?> activeFast() =>
      (select(fastingSessions)
            ..where((f) => f.deletedAt.isNull() & f.endAt.isNull())
            ..orderBy([(f) => OrderingTerm.desc(f.startAt)])
            ..limit(1))
          .getSingleOrNull();

  /// Starts a fast. An already running fast is returned unchanged (never two at once).
  Future<String> startFast({required double targetHours, DateTime? at}) async {
    if (!(targetHours > 0 && targetHours <= 168)) throw ArgumentError('Fastendauer 1 bis 168 Stunden.');
    final start = at ?? DateTime.now();
    if (start.isAfter(DateTime.now().add(const Duration(minutes: 1)))) {
      throw ArgumentError('Der Beginn liegt in der Zukunft.');
    }
    return transaction(() async {
      final open = await activeFast();
      if (open != null) return open.id;
      await _checkNoOverlap(null, start, null);
      final id = newId();
      await into(fastingSessions)
          .insert(FastingSessionsCompanion.insert(id: Value(id), startAt: start, targetHours: targetHours));
      return id;
    });
  }

  Future<void> endFast({DateTime? at}) async {
    final open = await activeFast();
    if (open == null) return;
    final end = at ?? DateTime.now();
    if (end.isBefore(open.startAt)) throw ArgumentError('Das Ende liegt vor dem Beginn.');
    await (update(fastingSessions)..where((f) => f.id.equals(open.id))).write(
      FastingSessionsCompanion(endAt: Value(end), updatedAt: Value(DateTime.now())),
    );
  }

  Future<void> deleteFast(String id) => _tombstone(fastingSessions, id);

  Future<List<FastingSession>> _liveFasts() => (select(fastingSessions)..where((f) => f.deletedAt.isNull())).get();

  void _checkFast({required DateTime start, DateTime? end, required double targetHours}) {
    if (!(targetHours >= minFastHours && targetHours <= maxFastHours)) {
      throw ArgumentError('Fastenziel ${minFastHours.round()} bis ${maxFastHours.round()} Stunden.');
    }
    final error = checkFastTimes(start: start, end: end, now: DateTime.now());
    if (error != null) throw ArgumentError(error);
  }

  Future<void> _checkNoOverlap(String? exceptId, DateTime start, DateTime? end) async {
    final now = DateTime.now();
    for (final f in await _liveFasts()) {
      if (f.id == exceptId) continue;
      if (end == null && f.endAt == null) throw ArgumentError('Es läuft schon eine Fastenzeit.');
      if (fastsOverlap(start, end, f.startAt, f.endAt, now)) {
        throw ArgumentError('Überschneidet sich mit einer anderen Fastenzeit.');
      }
    }
  }

  /// Adds a finished fast afterwards ("nachtragen").
  Future<String> addFast({required DateTime start, required DateTime end, required double targetHours}) {
    _checkFast(start: start, end: end, targetHours: targetHours);
    return transaction(() async {
      await _checkNoOverlap(null, start, end);
      final id = newId();
      await into(fastingSessions).insert(
        FastingSessionsCompanion.insert(id: Value(id), startAt: start, endAt: Value(end), targetHours: targetHours),
      );
      return id;
    });
  }

  /// Changes a fast's start, end (null = still running) and goal. Never creates overlapping fasts.
  Future<void> updateFast(String id, {required DateTime start, DateTime? end, required double targetHours}) {
    _checkFast(start: start, end: end, targetHours: targetHours);
    return transaction(() async {
      await _checkNoOverlap(id, start, end);
      await (update(fastingSessions)..where((f) => f.id.equals(id))).write(
        FastingSessionsCompanion(
          startAt: Value(start),
          endAt: Value(end),
          targetHours: Value(targetHours),
          updatedAt: Value(DateTime.now()),
        ),
      );
    });
  }
}
