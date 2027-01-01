import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zagreus/rules.dart';

Map<String, dynamic> read(String name) =>
    jsonDecode(File('../eval/golden/$name.json').readAsStringSync())
        as Map<String, dynamic>;

/// One frame on times, 0.1 degrees on angles, 0.01 on ratios, everything else
/// exact. [units] gives the unit of each fault id.
void close(Map actual, Map expected, Map<String, String> units) {
  expect(actual.keys.toSet(), expected.keys.toSet());
  final unit = expected['unit'];
  for (final MapEntry(key: String key, :value) in expected.entries) {
    if (key == 'faults') {
      expect((actual[key] as Map).keys, (value as Map).keys);
      for (final MapEntry(key: String id, value: item) in value.entries) {
        final tolerance = const {
          'ms': 67,
          'deg': 0.1,
          'ratio': 0.01,
        }[units[id]]!;
        expect(
          actual[key][id],
          item == null ? isNull : closeTo(item as num, tolerance + 1e-9),
          reason: id,
        );
      }
      continue;
    }
    final span = key == 'from' || key == 'to';
    final double? tolerance = key.endsWith('_ms') || (span && unit == 'ms')
        ? 67
        : key.endsWith('_deg') || (span && unit == 'deg')
        ? 0.1
        : span && unit == 'ratio'
        ? 0.01
        : null;
    if (tolerance == null || value == null) {
      expect(actual[key], value, reason: key);
    } else {
      expect(actual[key], closeTo(value as num, tolerance + 1e-9), reason: key);
    }
  }
}

void main() {
  final labels = read('coaching_labels')['cases'] as Map;
  final reference = read('coach_reference');
  final plain = read('labels')['cases'] as Map;
  final catalog = read('catalog_labels')['cases'] as Map;
  // The Python reference runs every entry with its exercise chosen.
  final chosen = <String, String>{
    for (final e in {...labels, ...catalog}.entries)
      e.key as String: e.value['exercise'] as String,
    for (final e in plain.entries)
      if (e.value['status'] == 'recognized')
        e.key as String: e.value['exercise'] as String,
  };
  final rules = [
    for (final name in exercises)
      File('../rules/$name.yaml').readAsStringSync(),
  ];
  final coaching = File('../rules/coaching.yaml').readAsStringSync();

  test('the reference covers every labelled and recognised case', () {
    expect(reference.keys.toSet(), chosen.keys.toSet());
  });
  for (final entry in reference.entries) {
    test('coaching parity ${entry.key}', () {
      final report = evaluate(
        read(entry.key),
        rules,
        coaching: coaching,
        exercise: chosen[entry.key],
      );
      final actual = report.raw['coaching'] as Map;
      // Numbers compare by value, so 90 and 90.0 are equal.
      expect(actual['reps'], entry.value['reps']);
      expect(actual['patterns'], entry.value['patterns']);
      final label = labels[entry.key] as Map?;
      if (label == null) return;
      expect(report.exercise, label['exercise']);
      for (final key in ['reps', 'patterns']) {
        final found = actual[key] as List, expected = label[key] as List;
        expect(found, hasLength(expected.length));
        for (var i = 0; i < expected.length; i++) {
          close(found[i] as Map, expected[i] as Map, {
            for (final f in report.faults) f.id: f.unit,
          });
        }
      }
    });
  }
}
