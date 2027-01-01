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
  RankGap? gap(Entry entry) => throw UnimplementedError();
}

/// Reads the sets and the profile, and stores the marks that were missing.
Future<Standings> loadStandings(History history) => throw UnimplementedError();
