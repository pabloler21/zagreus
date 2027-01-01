import 'dart:async';

import 'strength.dart';
import 'workout.dart';

/// Why a set of an exercise with a rank does not count.
enum RankGap { reps, minor, table, load, perSide, tooHeavy, profile }

class Standings {
  final Strength scale;

  /// The best of all time of each exercise with a rank, null without one.
  final Map<String, Placement?> lifts;
  final Placement? overall;

  /// What the profile lacks: weight, age, sex.
  final List<String> missing;
  final bool minor;

  /// The profile answered a sex the scale has no table for.
  final bool noTable;
  const Standings({
    required this.scale,
    required this.lifts,
    required this.overall,
    required this.missing,
    required this.minor,
    required this.noTable,
  });

  /// Null when [entry] counts for the rank.
  RankGap? gap(Entry entry) => _gap(scale, entry, minor, noTable, missing);
}

RankGap? _gap(
  Strength scale,
  Entry entry,
  bool minor,
  bool noTable,
  List<String> missing,
) {
  // A mark already earned stays, whatever the profile says now.
  if (entry.mark != null) return minor ? RankGap.minor : null;
  final reps = scale.fullReps(entry.exercise, entry.coaching);
  if (entry.manual || reps == null || reps == 0) return RankGap.reps;
  if (minor) return RankGap.minor;
  if (noTable) return RankGap.table;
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
  // Profiles from before the form had limits can hold anything.
  T? within<T extends num>(T? value, (int, int) range) =>
      value != null && value >= range.$1 && value <= range.$2 ? value : null;
  final weight = within(profile.weightKg, Profile.weights);
  final age = within(profile.age, Profile.ages);
  final sex = profile.sex == 'female' || profile.sex == 'male'
      ? profile.sex
      : null;
  final missing = [
    if (weight == null) 'weight',
    if (age == null) 'age',
    if (profile.sex == null) 'sex',
  ];
  final noTable = profile.sex != null && sex == null;
  final minor = age != null && age < 18;
  final best = <String, ({double pct, RankMark mark})>{};
  for (final entry in await history.all()) {
    if (!scale.exercises.contains(entry.exercise) ||
        _gap(scale, entry, minor, noTable, missing) != null) {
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
      // Nobody waits for the disk. If it fails, the next reading tries again.
      unawaited(history.setMark(entry, mark).catchError((Object _) {}));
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
    noTable: noTable,
  );
}
