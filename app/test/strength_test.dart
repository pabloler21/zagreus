import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zagreus/coaching.dart';
import 'package:zagreus/strength.dart';

/// Shared with tests/server/test_strength_cases.py: what the web says.
final shared = jsonDecode(
  File('../tests/server/strength_cases.json').readAsStringSync(),
) as Map<String, dynamic>;

Matcher near(num value) => closeTo(value, 1e-9);

void expectPlacement(Placement p, Map e, String reason) {
  expect(
    (p.id, p.name, p.position, p.division),
    (e['id'], e['name'], e['position'], e['division']),
    reason: reason,
  );
  expect(p.progress, near(e['progress']), reason: reason);
  final next = e['next'] as Map?, far = e['next_rank'] as Map?;
  expect(
    p.next,
    next == null
        ? null
        : (
            name: next['name'],
            division: next['division'],
            missingKg: next['missing_kg'],
          ),
    reason: reason,
  );
  expect(
    p.nextRank,
    far == null ? null : (name: far['name'], missingKg: far['missing_kg']),
    reason: reason,
  );
}

Placement at(
  int position,
  int? division, {
  NextStep? next,
  ({String name, double? missingKg})? nextRank,
  double progress = 0.5,
}) => Placement(
  id: 'gold',
  name: 'Oro',
  position: position,
  division: division,
  progress: progress,
  next: next,
  nextRank: nextRank,
);

/// A set whose reps carry these flags of the card.
Coaching coaching(List<List<String>> flags, {int version = 2}) {
  const faults = ['short_squat', 'torso_lean', 'incomplete_rise'];
  return Coaching.parse({
    'version': version,
    'patterns': [],
    'reps': [
      for (final (i, found) in flags.indexed)
        {
          ...RepEvidence(repId: i + 1).toJson(),
          if (version == 2) ...{
            'faults': {for (final id in faults) id: 1},
            'flags': [
              for (final id in faults)
                if (found.contains(id)) id,
            ],
          },
        },
    ],
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Strength scale;

  // First: the cache is still empty.
  test('loads the scale once, and a failed load is not kept', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMessageHandler('flutter/assets', (_) async => null);
    await expectLater(loadStrength(), throwsA(anything));
    messenger.setMockMessageHandler('flutter/assets', null);
    rootBundle.clear();
    scale = await loadStrength();
    expect(await loadStrength(), same(scale));
    expect(scale.ranks, 9);
    expect(scale.exercises, ['squat_side', 'bench_side', 'deadlift']);
  });

  test('marks a set as the server does', () async {
    final scale = await loadStrength();
    final marks = shared['marks'] as List;
    expect(marks.length, 480);
    for (final c in marks) {
      final reason = '${Map.of(c as Map)..remove('placement')}';
      final top = scale.estimateMax((c['kg'] as num).toDouble(), c['reps']);
      final ref = scale.referenceKg(
        c['exercise'],
        c['sex'],
        (c['weight_kg'] as num).toDouble(),
        c['age'],
      );
      expect(top, near(c['max']), reason: reason);
      expect(ref, near(c['reference']), reason: reason);
      expectPlacement(
        scale.place(100 * top / ref, strengthKg: top, referenceKg: ref),
        c['placement'],
        reason,
      );
    }
  });

  test('places every cut as the server does', () async {
    final scale = await loadStrength();
    final places = shared['places'] as List;
    expect(places.length, greaterThan(200));
    for (final c in places) {
      final pct = (c['pct'] as num).toDouble();
      expectPlacement(
        scale.place(
          pct,
          strengthKg: (c['strength_kg'] as num?)?.toDouble(),
          referenceKg: (c['reference_kg'] as num?)?.toDouble(),
        ),
        c['placement'],
        '$pct %, reference ${c['reference_kg']}',
      );
    }
  });

  test('counts the reps that were complete', () async {
    final scale = await loadStrength();
    final set = coaching([
      [],
      ['torso_lean'],
      ['short_squat'],
      ['torso_lean', 'incomplete_rise'],
    ]);
    expect(scale.fullReps('squat_side', set), 2);
    expect(scale.fullReps('curl_side', set), isNull);
    expect(scale.fullReps('squat_side', null), isNull);
    // Sets stored as version 1 say nothing about their reps.
    expect(scale.fullReps('squat_side', coaching([[]], version: 1)), isNull);
  });

  test('names the rank with its division', () {
    expect(rankLabel('Oro', 2), 'Oro II');
    expect(rankLabel('Oro', 4), 'Oro IV');
    expect(rankLabel('Ceraunia', null), 'Ceraunia');
  });

  test('says what is missing, agreeing with the number', () {
    String of(String name, int? division, double? kg) => missingLabel(
      at(4, 1, next: (name: name, division: division, missingKg: kg)),
    );
    expect(of('Ícor', null, 21), 'Faltan 21 kg de máximo estimado para Ícor');
    expect(
      of('Plata', 1, 1.5),
      'Faltan 1,5 kg de máximo estimado para Plata I',
    );
    expect(of('Oro', 4, 1), 'Falta 1 kg de máximo estimado para Oro IV');
    expect(of('Oro', 4, 0.5), 'Faltan 0,5 kg de máximo estimado para Oro IV');
    expect(of('Ámbar', 4, null), '');
    expect(missingLabel(at(9, null)), '');
  });

  test('names how far the rank above is, unless it is the next step', () {
    String far(String next, double? kg) => farLabel(
      at(
        3,
        2,
        next: (name: next, division: 1, missingKg: 1.5),
        nextRank: (name: 'Oro', missingKg: kg),
      ),
    );
    expect(far('Plata', 6), 'Oro a 6 kg');
    expect(far('Plata', 6.5), 'Oro a 6,5 kg');
    expect(far('Oro', 6), '');
    expect(far('Plata', null), '');
    expect(farLabel(at(9, null)), '');
  });

  test('fills one step per division, and one when there are none', () {
    List<double> steps(int? division, double progress) =>
        barSteps(at(3, division, progress: progress));
    expect(steps(2, 0.6875), [1, 1, 0.75, 0]);
    expect(steps(4, 0), [0, 0, 0, 0]);
    expect(steps(3, 0.25), [1, 0, 0, 0]);
    // A hair under the next rank: the last step is not full yet.
    expect(steps(1, 1 - 5e-8)[3], lessThan(1));
    expect(steps(null, 0.5), [0.5]);
    expect(steps(null, 1), [1]);
  });
}
