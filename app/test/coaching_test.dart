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
      'reps': [
        for (final r in reps ?? [rep(1, values), rep(2, values)])
          version == 1
              ? r
              : {
                  ...r,
                  'faults': {'drift': r['deviation_deg']},
                  'flags': [],
                },
      ],
      'patterns': [],
    });

Report run(String name, {String? coaching}) => evaluate(
  jsonDecode(File('../eval/golden/$name.json').readAsStringSync()),
  [for (final e in exercises) File('../rules/$e.yaml').readAsStringSync()],
  coaching: coaching,
  exercise: name.replaceFirst('coach_', ''),
);

Json copy(Json data) => jsonDecode(jsonEncode(data));

void main() {
  final report = run('coach_shoulder_press_front', coaching: source);

  test('coaching survives a round trip', () {
    final data = report.coaching!.toJson();
    expect(data, report.raw['coaching']);
    expect(Coaching.parse(copy(data)).toJson(), data);
    expect(report.coaching!.version, 2);
    expect(
      report.coaching!.patterns.map((p) => p.id),
      containsAllInOrder([
        'side_shorter',
        'deviation_grows',
        'lowering_faster',
      ]),
    );
    expect(report.coaching!.reps.first.faults.keys, [
      for (final f in report.faults) f.id,
    ]);
    expect(report.noun, 'la diferencia entre los brazos');
    expect((report.joint, report.family), ('elbow', 'front_press'));
    expect(report.phases, {'lifting': 'Subida', 'lowering': 'Bajada'});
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
      'version': (c) => c['version'] = '2',
      'future version': (c) => c['version'] = 3,
      'no faults': (c) => c['reps'][0].remove('faults'),
      'v1 with faults': (c) => c['version'] = 1,
      'foreign fault': (c) => c['reps'][0]['faults']['arched_back'] = 1,
      'negative fault': (c) => c['reps'][0]['faults']['uneven_extension'] = -1,
      'unknown flag': (c) => c['reps'][0]['flags'] = ['arched_back'],
      'repeated flag': (c) =>
          c['reps'][3]['flags'] = ['uneven_extension', 'uneven_extension'],
      'unmeasured flag': (c) {
        c['reps'][0]['faults']['lateral_lean'] = null;
        c['reps'][0]['flags'] = ['lateral_lean'];
      },
      'fault of another card': (c) =>
          c['patterns'][0]['id'] = 'fault_some.short_squat',
      'compound unit': (c) => c['patterns'].add({
        'id': 'fault_some.lateral_lean',
        'reps': [1, 2],
        'side': null,
        'from': null,
        'to': 12,
        'unit': 'ms',
      }),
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

  test('compound patterns are kept as they are', () {
    final data = copy(report.coaching!.toJson());
    data['patterns'] = [
      for (final (id, from) in [
        ('fault_always.uneven_extension', null),
        ('fault_some.incomplete_extension', null),
        ('fault_grows.lateral_lean', 2),
      ])
        {
          'id': id,
          'reps': [1],
          'side': null,
          'from': from,
          'to': 20,
          'unit': 'deg',
        },
    ];
    expect(Coaching.parse(data).toJson(), data);
  });

  test('a version 1 set is compared with a version 2 one', () {
    final before = set_({'deviation_deg': 20.0});
    final now = set_({'deviation_deg': 40.0}, version: 2);
    for (final (a, b) in [(now, before), (before, now)]) {
      expect(comparePrevious(a, b, rules)!.id, 'previous_deviation');
    }
    expect(before.toJson()['version'], 1);
    expect(before.reps.first.toJson().containsKey('faults'), isFalse);
  });

  test('missing values are not compared', () {
    final before = set_({'range_deg': 100.0});
    final after = {'range_deg': 40.0};
    expect(comparePrevious(set_({}), before, rules), isNull);
    expect(comparePrevious(before, set_({}), rules), isNull);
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
