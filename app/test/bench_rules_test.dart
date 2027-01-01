import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zagreus/coach.dart';
import 'package:zagreus/rules.dart';
import 'package:zagreus/session.dart';
import 'package:zagreus/workout.dart';

Json demo() =>
    jsonDecode(File('../eval/golden/bench_side_demo.json').readAsStringSync());

Report run(Json data, [String exercise = 'bench_side']) => evaluate(data, [
  for (final name in exercises) File('../rules/$name.yaml').readAsStringSync(),
], exercise: exercise);

void main() {
  test('mirrored right arm measures like the left one', () {
    final data = demo();
    for (final frame in data['frames']) {
      final pts = frame['landmarks'] as List;
      for (var i = 11; i < 33; i += 2) {
        final swapped = pts[i];
        pts[i] = pts[i + 1];
        pts[i + 1] = swapped;
      }
      for (final p in pts) {
        p[0] = 1 - p[0];
      }
    }
    final report = run(data);
    expect(report.exercise, 'bench_side');
    expect(report.raw['side'], 'right');
    expect(report.reps.map((r) => r.value), [0, 20]);
    expect(report.reps.map((r) => r.elbowRom), [90, 90]);
    expect(report.reps.map((r) => (r.start, r.end)), [(0, 2000), (2000, 4000)]);
  });
  test('a hidden endpoint keeps the count without a score', () {
    final data = demo();
    data['frames'][0]['landmarks'] = null;
    final report = run(data);
    expect(report.reps, hasLength(2));
    expect(report.reps.first.value, isNull);
    expect(report.reps.first.score, isNull);
    expect(report.reps.first.error, isNull);
    expect(report.reps.first.elbowRom, isNotNull);
    expect(report.reps.last.score, isNotNull);
    expect(report.raw['feedback']['assessed'], 1);
  });
  test('only the lying presses carry the elbow range', () {
    final report = run(
      jsonDecode(File('../eval/golden/curl_side0.json').readAsStringSync()),
      'curl_side',
    );
    expect(report.exercise, 'curl_side');
    for (final m in report.raw['feedback']['reps']) {
      expect((m as Map).containsKey('elbow_rom_deg'), isFalse);
    }
    expect(report.reps.map((r) => r.elbowRom), everyElement(isNull));
    expect(report.reps.map((r) => r.value), everyElement(isNotNull));
    expect(report.reps.map((r) => r.start), everyElement(isNotNull));
  });
  test('a limit below flags the values under it', () {
    final data = run(demo()).raw;
    final card = {...data['card'] as Json, 'flag': 'below'};
    final feedback = jsonDecode(jsonEncode(data['feedback']));
    // 0 and 20 degrees against "below 10": the first rep is the one past it.
    final flag = feedback['reps'][1]['flags'][0];
    feedback['reps'][0]['flags'] = [
      {...flag as Json, 'excess_deg': 10},
    ];
    feedback['reps'][1]['flags'] = [];
    final below = {...data, 'card': card, 'feedback': feedback}
      ..remove('coaching');
    expect(Report.parse(below).reps.map((r) => r.excess), [10, null]);
    expect(
      () => Report.parse({...below, 'card': data['card']}),
      throwsFormatException,
    );
  });
  test('reject inconsistent bench evidence', () {
    final valid = jsonEncode(run(demo()).raw);
    final changes = <String, void Function(dynamic)>{
      'side': (d) => d['side'] = 'both',
      'foreign error': (d) =>
          d['feedback']['reps'][1]['flags'][0]['error_id'] = 'short_squat',
      'excess': (d) =>
          d['feedback']['reps'][1]['flags'][0]['excess_deg'] = 10.1,
      'missing flag': (d) => d['feedback']['reps'][1]['flags'] = [],
      'reversed times': (d) => d['reps'][0]['end_ms'] = 500,
      'negative start': (d) => d['reps'][0]['start_ms'] = -1,
      'overlap': (d) => d['reps'][1]['start_ms'] = 1900,
      'score without value': (d) =>
          d['feedback']['reps'][0]['value_deg'] = null,
      'value range': (d) => d['feedback']['reps'][0]['value_deg'] = 181,
      'rom range': (d) => d['feedback']['reps'][0]['elbow_rom_deg'] = -1,
      'threshold': (d) => d['feedback']['reps'][0]['threshold_deg'] = null,
      'invented rep': (d) => d['feedback']['reps'][1]['rep_id'] = 3,
      'assessed': (d) => d['feedback']['assessed'] = 1,
      'total': (d) => d['feedback']['total'] = 3,
      'mean': (d) => d['feedback']['score'] = null,
    };
    expect(Report.parse(jsonDecode(valid)).reps, hasLength(2));
    for (final change in changes.entries) {
      final data = jsonDecode(valid);
      change.value(data);
      expect(
        () => Report.parse(data),
        throwsFormatException,
        reason: change.key,
      );
    }
  });
  test('advice flags one rep and history receives no trajectory', () {
    final report = run(demo());
    expect(localAdvice(report).single.number, 2);
    final saved = Entry.fromReport(report).toJson();
    expect(saved.keys, isNot(contains('replay')));
    expect(jsonEncode(saved), isNot(contains('samples')));
    expect(jsonDecode(saved['times']), [
      [0, 1000, 2000],
      [2000, 3000, 4000],
    ]);
  });
}
