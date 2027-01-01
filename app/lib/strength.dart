import 'coaching.dart';

typedef NextStep = ({String name, int? division, double? missingKg});

/// Where someone stands on the scale of rules/strength.yaml.
class Placement {
  final String id, name;

  /// From 1, the lowest rank.
  final int position;

  /// 4 to 1, the highest; null in a rank without them.
  final int? division;

  /// 0 to 1 inside the rank.
  final double progress;

  /// The next division or rank; null at the top. Without kilos in the overall.
  final NextStep? next;
  final ({String name, double? missingKg})? nextRank;

  const Placement({
    required this.id,
    required this.name,
    required this.position,
    required this.division,
    required this.progress,
    required this.next,
    required this.nextRank,
  });
}

/// The scale and its arithmetic. Mirrors server/strength.py.
class Strength {
  Strength.parse(Map data);

  int get ranks => throw UnimplementedError();

  /// Those with a rank.
  Iterable<String> get exercises => throw UnimplementedError();

  double estimateMax(double kg, int reps) => throw UnimplementedError();

  /// [sex] is female or male.
  double referenceKg(String exercise, String sex, double weightKg, int age) =>
      throw UnimplementedError();

  Placement place(double pct, {double? strengthKg, double? referenceKg}) =>
      throw UnimplementedError();

  /// The reps that count; null without a rank or without measurements.
  int? fullReps(String exercise, Coaching? coaching) =>
      throw UnimplementedError();
}

Future<Strength> loadStrength() => throw UnimplementedError();

String rankLabel(String name, int? division) => throw UnimplementedError();
String missingLabel(Placement p) => throw UnimplementedError();
String farLabel(Placement p) => throw UnimplementedError();
List<double> barSteps(Placement p) => throw UnimplementedError();
