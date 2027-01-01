import 'dart:math';

import 'package:flutter/services.dart';
import 'package:yaml/yaml.dart';

import 'coaching.dart';
import 'workout.dart';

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
  final Map _data;
  Strength.parse(Map data) : _data = data;

  List get _ranks => _data['ranks'] as List;
  Map get _reference => _data['reference'] as Map;

  int get ranks => _ranks.length;

  /// From the lowest to the highest.
  List<String> get names => [for (final r in _ranks) r['name'] as String];

  /// Those with a rank.
  Iterable<String> get exercises => _reference.keys.cast<String>();

  /// Brzycki. Reps over the cap count as the cap.
  double estimateMax(double kg, int reps) =>
      kg * 36 / (37 - min(reps, _data['max_estimate_reps'] as int));

  /// [sex] is female or male.
  double referenceKg(String exercise, String sex, double weightKg, int age) {
    final table = _reference[exercise][sex] as Map;
    return _interpolate(table['bodyweight_kg'], weightKg) *
        _interpolate(table['age'], age);
  }

  /// Straight lines between the points, the end value outside them.
  static double _interpolate(Map points, num x) {
    final keys = points.keys.cast<num>().toList(); // increasing in the file
    double at(num key) => (points[key] as num).toDouble();
    x = x.clamp(keys.first, keys.last);
    for (var i = 1; i < keys.length; i++) {
      final a = keys[i - 1], b = keys[i];
      if (x <= b) return at(a) + (at(b) - at(a)) * (x - a) / (b - a);
    }
    return at(keys.last);
  }

  /// [strengthKg] and [referenceKg] go together: without them, no missing kilos.
  Placement place(double pct, {double? strengthKg, double? referenceKg}) {
    double from(int i) => (_ranks[i]['from_pct'] as num).toDouble();
    pct = _round6(pct);
    var at = 0;
    while (at + 1 < ranks && pct >= from(at + 1)) {
      at++;
    }
    final rank = _ranks[at] as Map;
    final above = at + 1 < ranks ? _ranks[at + 1] as Map : null;

    double? missingKg(double target) {
      if (referenceKg == null) return null;
      final short = target * referenceKg / 100 - strengthKg!;
      // Up to the next half kilo; the rounding keeps 21.0 from being 21.5.
      return max(_round6(short * 2).ceil(), 1) / 2;
    }

    int? division;
    NextStep? next;
    if (rank['divisions'] as bool) {
      final width = (from(at + 1) - from(at)) / 4;
      final starts = [
        for (var k = 0; k < 4; k++) _round6(from(at) + width * k),
      ];
      division = 5 - starts.where((start) => pct >= start).length;
      if (division > 1) {
        next = (
          name: rank['name'],
          division: division - 1,
          missingKg: missingKg(starts[5 - division]),
        );
      }
    }
    if (next == null && above != null) {
      next = (
        name: above['name'],
        division: above['divisions'] as bool ? 4 : null,
        missingKg: missingKg(from(at + 1)),
      );
    }
    return Placement(
      id: rank['id'],
      name: rank['name'],
      position: at + 1,
      division: division,
      progress: above == null
          ? 1
          : (pct - from(at)) / (from(at + 1) - from(at)),
      next: next,
      nextRank: above == null
          ? null
          : (name: above['name'], missingKg: missingKg(from(at + 1))),
    );
  }

  /// The reps that count; null without a rank or without measurements.
  int? fullReps(String exercise, Coaching? coaching) {
    final faults = _data['incomplete_faults'][exercise] as List?;
    // Version 1 sets carry no flags: nothing says their reps were complete.
    if (faults == null || coaching == null || coaching.version == 1) {
      return null;
    }
    return coaching.reps.where((r) => !r.flags.any(faults.contains)).length;
  }
}

double _round6(double x) => double.parse(x.toStringAsFixed(6));

Strength? _strength;

Future<Strength> loadStrength() async => _strength ??= Strength.parse(
  loadYaml(await rootBundle.loadString('assets/local/strength.yaml')) as Map,
);

String rankLabel(String name, int? division) => division == null
    ? name
    : '$name ${const ['I', 'II', 'III', 'IV'][division - 1]}';

/// Empty at the top of the ladder and in the overall rank, which has no kilos.
String missingLabel(Placement p) {
  final next = p.next;
  final kg = next?.missingKg;
  if (next == null || kg == null) return '';
  final verb = kg == 1 ? 'Falta' : 'Faltan';
  return '$verb ${decimalText(kg)} kg de máximo estimado para '
      '${rankLabel(next.name, next.division)}';
}

/// Empty when the next step already is that rank, and without kilos.
String farLabel(Placement p) {
  final far = p.nextRank;
  final kg = far?.missingKg;
  if (far == null || kg == null || p.next?.name == far.name) return '';
  return '${far.name} a ${decimalText(kg)} kg';
}

/// How full each step of the bar is: one per division, or the whole rank.
List<double> barSteps(Placement p) {
  final division = p.division;
  if (division == null) return [p.progress];
  final current = 4 - division;
  // Rounding cleans the float noise without filling a step early.
  final part = ((p.progress * 4 - current) * 1e9).round() / 1e9;
  return [
    for (var step = 0; step < 4; step++)
      step < current
          ? 1.0
          : step > current
          ? 0.0
          : part.clamp(0.0, 1.0).toDouble(),
  ];
}
