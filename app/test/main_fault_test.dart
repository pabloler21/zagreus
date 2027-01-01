import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';
import 'package:zagreus/coaching.dart';
import 'package:zagreus/main_fault.dart';
import 'package:zagreus/offline.dart';
import 'package:zagreus/rules.dart';

/// Shared with tests/server/test_main_fault.py: what the web says.
final shared = jsonDecode(
  File('../tests/server/main_fault_cases.json').readAsStringSync(),
) as Map<String, dynamic>;

RepEvidence rep(Map data) => RepEvidence(
  repId: data['rep_id'],
  flags: (data['flags'] as List).cast<String>(),
  faults: {
    for (final e in (data['faults'] as Map).entries)
      e.key as String: (e.value as num?)?.toDouble(),
  },
);

/// As server/report.py writes it.
Map<String, dynamic>? written(MainFault? m) => m == null
    ? null
    : {
        'title': m.title,
        'where': m.where,
        'detail': m.detail,
        'cue': m.cue,
        'reps': m.reps,
        'worst': m.worst,
        'pause_at_turn': m.pauseAtTurn,
        'joint': m.joint,
        'angle': m.angle == null
            ? null
            : {
                'limit_deg': m.angle!.limit,
                'values': {
                  for (final e in m.angle!.values.entries) '${e.key}': e.value,
                },
              },
      };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Map card(String exercise) =>
      loadYaml(File('../rules/$exercise.yaml').readAsStringSync()) as Map;

  test('says what the web says', () {
    final cases = shared['cases'] as List;
    expect(cases.length, greaterThan(100));
    for (final c in cases) {
      final got = mainFault(card(c['exercise']), [
        for (final r in c['reps']) rep(r),
      ], side: c['side']);
      expect(written(got), c['main'], reason: c['name']);
    }
  });

  test('says where as the web does', () {
    for (final [List found, int total, String text]
        in shared['where'] as List) {
      final got = mainFault(card('squat_side'), [
        for (var n = 1; n <= total; n++)
          RepEvidence(
            repId: n,
            flags: [if (found.contains(n)) 'short_squat'],
            faults: const {'short_squat': 120},
          ),
      ])!;
      expect(got.where, text, reason: '$found of $total');
      expect(got.phrase, '${got.title} $text'.trim());
    }
  });

  test('skips a marked fault without its value, and reps without flags', () {
    final squat = card('squat_side');
    const blind = RepEvidence(
      repId: 1,
      flags: ['short_squat'],
      faults: {'short_squat': null},
    );
    const leaning = RepEvidence(
      repId: 2,
      flags: ['torso_lean'],
      faults: {'torso_lean': 60},
    );
    expect(mainFault(squat, const [blind]), isNull);
    expect(mainFault(squat, const [blind, leaning])!.reps, [2]);
    // Sets stored as version 1.
    expect(mainFault(squat, const [RepEvidence(repId: 1)]), isNull);
  });

  test('an evaluated set carries its main fault', () async {
    Future<MainFault?> of(String name) async => evaluate(
      jsonDecode(File('../eval/golden/$name.json').readAsStringSync()),
      await loadRules(),
      coaching: File('../rules/coaching.yaml').readAsStringSync(),
      exercise: 'squat_side',
    ).main;

    final short = (await of('cat_squat_side_short_squat'))!;
    expect(short.phrase, 'La sentadilla quedó corta en toda la serie');
    expect(short.worst, 1);
    expect(short.joint, 'knee');
    expect(short.angle!.limit, 115);
    expect(await of('coach_squat_side'), isNull);
  });

  test('loads the sixteen cards by exercise', () async {
    final cards = await loadCards();
    expect(cards.keys, exercises);
    for (final MapEntry(key: id, value: card) in cards.entries) {
      expect(card['exercise'], id);
    }
    expect(await loadCards(), same(cards));
  });
}
