import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';
import 'package:zagreus/coaching.dart';
import 'package:zagreus/rules.dart';
import 'package:zagreus/session.dart';

final source = File('../rules/coaching.yaml').readAsStringSync();
final rules = loadYaml(source) as Map;

Json rep(int n, Json values) => {
  ...const RepEvidence(repId: 0).toJson(),
  'rep_id': n,
  ...values,
};

/// A set whose reps all hold [values].
Coaching set_(Json values, {int version = 1, List<Json>? reps}) =>
    Coaching.parse({
      'version': version,
      'reps': reps ?? [rep(1, values), rep(2, values)],
      'patterns': [],
    });

Report run(String name, {String? coaching}) => evaluate(
  jsonDecode(File('../eval/golden/$name.json').readAsStringSync()),
  [for (final e in exercises) File('../rules/$e.yaml').readAsStringSync()],
  coaching: coaching,
);

Json copy(Json data) => jsonDecode(jsonEncode(data));

void main() {
  final report = run('coach_shoulder_press_front', coaching: source);

  test('coaching survives a round trip', () {
    final data = report.coaching!.toJson();
    expect(data, report.raw['coaching']);
    expect(Coaching.parse(copy(data)).toJson(), data);
    expect(report.coaching!.patterns.map((p) => p.id), [
      'side_shorter',
      'deviation_grows',
      'lowering_faster',
    ]);
  });

  test('coaching is optional and only for recognised sets', () {
    final plain = run('coach_shoulder_press_front');
    expect(plain.coaching, isNull);
    expect(plain.raw.containsKey('coaching'), isFalse);
    final empty = jsonDecode(
      File('assets/local/empty.json').readAsStringSync(),
    );
    final skipped = evaluate(empty, [], coaching: source);
    expect(skipped.coaching, isNull);
    expect(skipped.raw.containsKey('coaching'), isFalse);
    expect(
      () => Report.parse({...skipped.raw, 'coaching': report.raw['coaching']}),
      throwsFormatException,
    );
  });

  test('reject invalid coaching', () {
    final changes = <String, void Function(dynamic)>{
      'version': (c) => c['version'] = '1',
      'extra key': (c) => c['frames'] = [],
      'extra rep key': (c) => c['reps'][0]['points'] = [],
      'missing rep key': (c) => c['reps'][0].remove('hold_ms'),
      'rep order': (c) => c['reps'][0]['rep_id'] = 2,
      'rep count': (c) => (c['reps'] as List).removeLast(),
      'negative time': (c) => c['reps'][0]['lifting_ms'] = -1,
      'fractional time': (c) => c['reps'][0]['lifting_ms'] = 0.5,
      'negative degrees': (c) => c['reps'][0]['range_deg'] = -1,
      'short side': (c) => c['reps'][0]['short_side'] = 'both',
      'unknown pattern': (c) => c['patterns'][0]['id'] = 'arched_back',
      'previous pattern': (c) => c['patterns'][1]['id'] = 'previous_range',
      'repeated pattern': (c) => c['patterns'].add(c['patterns'][0]),
      'missing rep': (c) => c['patterns'][0]['reps'] = [7],
      'repeated rep': (c) => c['patterns'][0]['reps'] = [4, 4],
      'no side': (c) => c['patterns'][0]['side'] = null,
      'stray side': (c) => c['patterns'][1]['side'] = 'left',
      'unit': (c) => c['patterns'][0]['unit'] = 'ms',
      'trend without from': (c) => c['patterns'][1]['from'] = null,
      'no value': (c) => c['patterns'][0]['to'] = null,
    };
    for (final MapEntry(key: name, value: change) in changes.entries) {
      final data = copy(report.raw);
      change(data['coaching']);
      expect(() => Report.parse(data), throwsFormatException, reason: name);
    }
    final data = copy(report.raw);
    data['coaching']['patterns'][0]['to'] = double.nan;
    expect(() => Report.parse(data), throwsFormatException);
    expect(
      () => Report.parse({...report.raw, 'coaching': []}),
      throwsFormatException,
    );
  });

  test('a change must exceed its limit', () {
    for (final (key, id, base, limit, step) in [
      ('side_gap_deg', 'previous_side_gap', 2.0, 8, 0.1),
      ('deviation_deg', 'previous_deviation', 20.0, 8, 0.1),
      ('range_deg', 'previous_range', 90.0, 12, 0.1),
      // 0.3 of 1000 ms is above the 200 ms floor; of 500 ms it is below.
      ('lowering_ms', 'previous_lowering', 1000, 300, 1),
      ('lowering_ms', 'previous_lowering', 500, 200, 1),
    ]) {
      final before = set_({key: base});
      for (final sign in [1, -1]) {
        if (base + sign * limit < 0) continue;
        final at = set_({key: base + sign * limit});
        expect(comparePrevious(at, before, rules), isNull, reason: key);
        final value = base + sign * (limit + step);
        if (value < 0) continue;
        final found = comparePrevious(set_({key: value}), before, rules)!;
        expect(found.id, id);
        expect((found.from, found.to), (base, value));
        expect(found.unit, key.endsWith('_ms') ? 'ms' : 'deg');
        expect(found.side, isNull);
        expect(found.reps, isEmpty);
      }
    }
  });

  test('only the first change in order is returned', () {
    final values = <String, num>{
      'side_gap_deg': 1.0,
      'deviation_deg': 1.0,
      'range_deg': 100.0,
      'lowering_ms': 2000,
    };
    final changed = <String, num>{
      'side_gap_deg': 30.0,
      'deviation_deg': 30.0,
      'range_deg': 40.0,
      'lowering_ms': 500,
    };
    for (final id in [
      'previous_side_gap',
      'previous_deviation',
      'previous_range',
      'previous_lowering',
    ]) {
      expect(comparePrevious(set_(changed), set_(values), rules)!.id, id);
      final key = changed.keys.first;
      changed.remove(key);
      changed[key] = values[key]!;
      // Keep the remaining changes first.
      values.remove(key);
      values[key] = changed[key]!;
    }
    expect(comparePrevious(set_(changed), set_(values), rules), isNull);
  });

  test('missing values and other versions are not compared', () {
    final before = set_({'range_deg': 100.0});
    final after = {'range_deg': 40.0};
    expect(comparePrevious(set_({}), before, rules), isNull);
    expect(comparePrevious(before, set_({}), rules), isNull);
    expect(comparePrevious(set_(after, version: 2), before, rules), isNull);
    // A null rep does not count as zero.
    final partial = set_({}, reps: [rep(1, after), rep(2, {})]);
    expect(comparePrevious(partial, before, rules)!.to, 40);
  });

  test('mean times round halves to even', () {
    final before = set_({'lowering_ms': 2000});
    for (final (a, b, mean) in [(1000, 1001, 1000), (1001, 1002, 1002)]) {
      final now = set_(
        {},
        reps: [
          rep(1, {'lowering_ms': a}),
          rep(2, {'lowering_ms': b}),
        ],
      );
      expect(comparePrevious(now, before, rules)!.to, mean);
    }
  });
}
