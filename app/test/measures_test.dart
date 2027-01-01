import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';
import 'package:zagreus/measures.dart';
import 'package:zagreus/rules.dart';

/// (value, round(value, 1), round(value, 2), round(value)), printed by Python.
const python = [
  (0.125, 0.1, 0.12, 0),
  (0.375, 0.4, 0.38, 0),
  (0.625, 0.6, 0.62, 1),
  (0.875, 0.9, 0.88, 1),
  (1.125, 1.1, 1.12, 1),
  (2.625, 2.6, 2.62, 3),
  (100.375, 100.4, 100.38, 100),
  (0.005, 0.0, 0.01, 0),
  (0.015, 0.0, 0.01, 0),
  (0.025, 0.0, 0.03, 0),
  (0.285, 0.3, 0.28, 0),
  (1.005, 1.0, 1.0, 1),
  (0.35, 0.3, 0.35, 0),
  (0.005000001, 0.0, 0.01, 0),
  (0.25, 0.2, 0.25, 0),
  (0.75, 0.8, 0.75, 1),
  (2.25, 2.2, 2.25, 2),
  (0.05, 0.1, 0.05, 0),
  (0.15, 0.1, 0.15, 0),
  (12.35, 12.3, 12.35, 12),
  (0.5, 0.5, 0.5, 0),
  (1.5, 1.5, 1.5, 2),
  (2.5, 2.5, 2.5, 2),
  (800.5, 800.5, 800.5, 800),
];

Map card(String name) =>
    loadYaml(File('../rules/$name.yaml').readAsStringSync()) as Map;

void main() {
  test('rounding matches Python, ties included', () {
    for (final (value, deg, ratio, ms) in python) {
      expect(rounded(value, 'deg'), deg, reason: '$value');
      expect(rounded(value, 'ratio'), ratio, reason: '$value');
      expect(rounded(value, 'ms'), ms, reason: '$value');
    }
  });

  test('a hidden point in a needed frame gives null, never zero', () {
    Body body(double x) =>
        List.generate(33, (i) => Point(x + i * 7 % 13, 100.0 + i * 3));
    final frames = {0: body(10), 100: body(20), 200: body(10)};
    final cfg = card('deadlift');
    for (final fault in (cfg['faults'] as List).cast<Map>()) {
      double? read(FrameMap from) =>
          measureFault(from, cfg, fault, (0, 100, 200), 0);
      expect(read(frames), isNotNull, reason: fault['id']);
      final hidden = {...frames, 100: List<Point<double>?>.filled(33, null)};
      expect(read(hidden), isNull, reason: fault['id']);
    }
  });

  test('a limit is exceeded in the direction of its flag', () {
    expect(excess(12, {'flag': 'above', 'limit': 10}), 2);
    expect(excess(8, {'flag': 'below', 'limit': 10}), 2);
    expect(excess(10, {'flag': 'below', 'limit': 10}), 0);
    final outside = {
      'flag': 'outside',
      'limit': [70, 110],
    };
    expect([60, 90, 125].map((v) => excess(v, outside)), [10, 0, 15]);
  });
}
