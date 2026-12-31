import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';
import 'package:zagreus/cycles.dart';
import 'package:zagreus/rules.dart';

void main() {
  final labels =
      jsonDecode(File('../eval/golden/labels.json').readAsStringSync())['cases']
          as Map;
  final rules = {
    for (final name in exercises)
      name: File('../rules/$name.yaml').readAsStringSync(),
  };
  test('legacy profiles never score bench as a shoulder press', () {
    final data = jsonDecode(
      File('../eval/golden/bench_side.json').readAsStringSync(),
    );
    final report = evaluate(data, [
      rules['curl_side']!,
      rules['shoulder_press_front']!,
      rules['squat_side']!,
    ]);
    expect(report.raw['status'], 'unknown');
    expect(report.exercise, isNull);
    expect(report.reps, isEmpty);
    expect(report.raw['feedback'], isNull);
  });
  for (final entry in labels.entries) {
    test('offline parity ${entry.key}', () {
      final data = jsonDecode(
        File('../eval/golden/${entry.key}.json').readAsStringSync(),
      );
      final report = evaluate(data, rules.values.toList());
      final expected = entry.value;
      expect(report.raw['schema'], 2);
      expect(report.raw['status'], expected['status']);
      expect(report.exercise, expected['exercise']);
      expect(report.score, expected['mean']);
      expect(report.raw['side'], expected['side']);
      final events = report.raw['reps'] as List;
      if (expected['status'] != 'recognized') {
        expect(events, isEmpty);
        expect(report.reps, isEmpty);
        expect(report.raw['feedback'], isNull);
        return;
      }
      final config = loadYaml(rules[report.exercise]!) as Map;
      expect(config['view'], expected['view']);
      final intervals = expected['intervals'] as List;
      expect([
        for (final r in events) [r['start_ms'], r['turn_ms'], r['end_ms']],
      ], intervals);
      final feedback = report.raw['feedback'] as Map;
      final reps = feedback['reps'] as List;
      expect(feedback['experimental'], isTrue);
      expect(feedback['total'], intervals.length);
      expect(feedback['assessed'], expected['assessed']);
      expect(feedback['score'], expected['mean']);
      expect(reps, hasLength(intervals.length));
      expect(reps.map((r) => r['value_deg']), expected['value_deg']);
      if (expected.containsKey('elbow_rom_deg')) {
        expect(reps.map((r) => r['elbow_rom_deg']), expected['elbow_rom_deg']);
      }
      expect(report.reps.map((r) => r.time), intervals.map((i) => i[1]));
      expect(report.reps.map((r) => r.score), expected['scores'] ?? []);
      expect(report.reps.map((r) => [?r.error]), expected['flags'] ?? []);
      expect(report.reps.map((r) => r.excess), expected['excess_deg']);
      for (var i = 0; i < reps.length; i++) {
        final r = reps[i] as Map;
        expect(events[i]['n'], i + 1);
        expect(r['rep_id'], i + 1);
        expect(r['t_ms'], intervals[i][1]);
        expect(r['metric'], expected['metric']);
        expect(r['threshold_deg'], expected['threshold_deg']);
        expect(r['score'], expected['scores'][i]);
        final flags = r['flags'] as List;
        expect(flags.map((f) => f['error_id']), expected['flags'][i]);
        if (flags.isNotEmpty) {
          expect(flags.single['excess_deg'], expected['excess_deg'][i]);
          expect(flags.single['cue'], config['experiment']['cue']);
        }
      }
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
