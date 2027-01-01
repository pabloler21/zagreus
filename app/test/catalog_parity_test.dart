import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zagreus/rules.dart';

Map<String, dynamic> read(String name) =>
    jsonDecode(File('../eval/golden/$name.json').readAsStringSync())
        as Map<String, dynamic>;

/// Dart against the Python reference on every catalog case saved in the repo.
/// The labels themselves are checked against Python in tests/.
void main() {
  final labels = read('catalog_labels')['cases'] as Map;
  final reference = read('coach_reference');
  final rules = [
    for (final name in exercises)
      File('../rules/$name.yaml').readAsStringSync(),
  ];
  final coaching = File('../rules/coaching.yaml').readAsStringSync();

  for (final MapEntry(key: String name, value: label) in labels.entries) {
    test('catalog parity $name', () {
      final report = evaluate(
        read(name),
        rules,
        coaching: coaching,
        exercise: label['exercise'] as String,
      );
      expect(report.exercise, label['exercise']);
      final actual = report.raw['coaching'] as Map;
      // Numbers compare by value, so 90 and 90.0 are equal.
      expect(actual['reps'], reference[name]['reps']);
      expect(actual['patterns'], reference[name]['patterns']);
    });
  }
}
