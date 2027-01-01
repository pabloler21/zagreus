import 'strength.dart';
import 'workout.dart';

/// Why a set of an exercise with a rank does not count.
enum RankGap { reps, minor, load, perSide, tooHeavy, profile }

class Standings {
  final Strength scale;

  /// The best of all time of each exercise with a rank, null without one.
  final Map<String, Placement?> lifts;
  final Placement? overall;

  /// What the profile lacks: weight, age, sex.
  final List<String> missing;
  final bool minor;
  const Standings({
    required this.scale,
    required this.lifts,
    required this.overall,
    required this.missing,
    required this.minor,
  });

  /// Null when [entry] counts for the rank.
  RankGap? gap(Entry entry) => _gap(scale, entry, minor, missing);
}

RankGap? _gap(Strength scale, Entry entry, bool minor, List<String> missing) {
  // A mark already earned stays, whatever the profile says now.
  if (entry.mark != null) return minor ? RankGap.minor : null;
  final reps = scale.fullReps(entry.exercise, entry.coaching);
  if (entry.manual || reps == null || reps == 0) return RankGap.reps;
  if (minor) return RankGap.minor;
  final load = entry.load;
  if (load == null || load.kg <= 0) return RankGap.load;
  if (load.perSide) return RankGap.perSide;
  if (load.kg > 600) return RankGap.tooHeavy;
  return missing.isEmpty ? null : RankGap.profile;
}

/// Reads the sets and the profile, and stores the marks that were missing.
Future<Standings> loadStandings(History history) async {
  final scale = await loadStrength();
  final profile = await history.profile();
  final weight = profile.weightKg, age = profile.age;
  final sex = profile.sex == 'female' || profile.sex == 'male'
      ? profile.sex
      : null;
  final missing = [
    if (weight == null) 'weight',
    if (age == null) 'age',
    if (sex == null) 'sex',
  ];
  final minor = age != null && age < 18;
  final best = <String, ({double pct, RankMark mark})>{};
  for (final entry in await history.all()) {
    if (!scale.exercises.contains(entry.exercise) ||
        _gap(scale, entry, minor, missing) != null) {
      continue;
    }
    var mark = entry.mark;
    if (mark == null) {
      mark = (
        strengthKg: scale.estimateMax(
          entry.load!.kg,
          scale.fullReps(entry.exercise, entry.coaching)!,
        ),
        referenceKg: scale.referenceKg(entry.exercise, sex!, weight!, age!),
      );
      try {
        await history.setMark(entry.id, mark);
      } catch (_) {
        // It counts now and is computed again on the next reading.
      }
    }
    final pct = 100 * mark.strengthKg / mark.referenceKg;
    final found = best[entry.exercise];
    if (found == null || pct > found.pct) {
      best[entry.exercise] = (pct: pct, mark: mark);
    }
  }
  return Standings(
    scale: scale,
    lifts: {
      for (final exercise in scale.exercises)
        exercise: switch (best[exercise]) {
          null => null,
          final b => scale.place(
            b.pct,
            strengthKg: b.mark.strengthKg,
            referenceKg: b.mark.referenceKg,
          ),
        },
    },
    overall: best.length < scale.exercises.length
        ? null
        : scale.place(
            best.values.fold(0.0, (sum, b) => sum + b.pct) / best.length,
          ),
    missing: missing,
    minor: minor,
  );
}
