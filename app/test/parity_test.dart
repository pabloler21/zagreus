import 'dart:io';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:zagreus/rules.dart';
import 'package:zagreus/cycles.dart';

void main() {
  final labels =
      jsonDecode(File('../eval/golden/labels.json').readAsStringSync())['cases']
          as Map;
  final rules = [
    for (final name in exercises)
      File('../rules/$name.yaml').readAsStringSync(),
  ];
  for (final entry in labels.entries) {
    test('offline parity ${entry.key}', () {
      final data = jsonDecode(
        File('../eval/golden/${entry.key}.json').readAsStringSync(),
      );
      final report = evaluate(data, rules);
      final expected = entry.value;
      expect(report.raw['status'], expected['status']);
      expect(report.exercise, expected['exercise']);
      expect(report.score, expected['mean']);
      expect(report.raw['side'], expected['side']);
      expect(report.reps.map((r) => r.time), expected['turns'] ?? []);
      expect(report.reps.map((r) => r.score), expected['scores'] ?? []);
      expect(report.reps.map((r) => [?r.error]), expected['flags'] ?? []);
    });
  }
  test('visibility gaps and high-speed jumps split the signal', () {
    final config = {'max_gap_ms': 300, 'max_speed_deg_s': 700};
    expect(
      segments([
        (0, 10.0),
        (100, null),
        (200, 50.0),
        (600, 20.0),
        (650, 100.0),
      ], config).toList(),
      [
        [(0, 10.0), (100, 30.0), (200, 50.0)],
        [(600, 20.0)],
        [(650, 100.0)],
      ],
    );
  });
}
