import 'package:flutter_test/flutter_test.dart';
import 'package:zagreus/coaching.dart';
import 'package:zagreus/coaching_text.dart';

const exerciseIds = [
  'curl_side',
  'shoulder_press_front',
  'squat_side',
  'bench_side',
];

Pattern pattern(
  String id, {
  List<int> reps = const [5, 6],
  String? side,
  double? from,
  double? to,
  String unit = 'deg',
}) => (id: id, reps: reps, side: side, from: from, to: to, unit: unit);

final all = [
  pattern('side_shorter', reps: [4, 5, 6], side: 'left', to: 18),
  pattern('deviation_grows', from: 5, to: 14.5),
  pattern('range_shorter', from: 100, to: 80),
  pattern('torso_moves', to: 18),
  pattern('lowering_brief', to: 600, unit: 'ms'),
  pattern('lifting_brief', to: 400, unit: 'ms'),
  for (final id in [
    'lowering_faster',
    'lowering_slower',
    'lifting_faster',
    'lifting_slower',
  ])
    pattern(id, from: 1400, to: 800, unit: 'ms'),
  pattern('steady', unit: ''),
  pattern('previous_side_gap', reps: [], from: 14, to: 6),
  pattern('previous_deviation', reps: [], from: 14, to: 6),
  pattern('previous_range', reps: [], from: 90, to: 70),
  pattern('previous_lowering', reps: [], from: 1400, to: 800, unit: 'ms'),
];

/// A set carrying exactly [patterns].
Coaching coaching(List<Pattern> patterns) => Coaching.parse({
  'version': 1,
  'reps': [for (var i = 1; i <= 6; i++) RepEvidence(repId: i).toJson()],
  'patterns': [
    for (final p in patterns)
      {
        'id': p.id,
        'reps': p.reps,
        'side': p.side,
        'from': p.from,
        'to': p.to,
        'unit': p.unit,
      },
  ],
});

({String title, String body}) one(String exercise, Pattern p) =>
    localFeedback(exercise, coaching([]), previous: p).single;

void main() {
  test('every id says its numbers and never judges the technique', () {
    final forbidden = RegExp(
      r'correct|perfect|impecable|buena|bien|lesi|dolor|\d\.\d|!|\{',
      caseSensitive: false,
    );
    for (final exercise in exerciseIds) {
      for (final p in all) {
        final f = one(exercise, p);
        final text = '${f.title}. ${f.body}';
        expect(text, isNot(contains(forbidden)), reason: '$exercise ${p.id}');
        if (p.id == 'steady') continue;
        expect(f.body, contains(RegExp(r'\d')), reason: p.id);
        expect(f.title, isNot('Serie pareja'), reason: p.id);
      }
    }
  });

  test('fixed wording', () {
    expect(one('shoulder_press_front', all[0]), (
      title: 'El brazo izquierdo quedó más corto',
      body: 'En las reps 4, 5 y 6 terminó unos 18° más flexionado que el derecho.',
    ));
    expect(one('curl_side', all[4]), (
      title: 'Bajada breve',
      body: 'Bajaste en 0,6 s de promedio. Probá bajar más lento y compará cómo se siente.',
    ));
    expect(one('curl_side', all[5]).body, 'Subiste en 0,4 s de promedio.');
    expect(one('curl_side', pattern('steady', unit: '')), (
      title: 'Serie pareja',
      body: 'Las mediciones cambiaron poco entre el principio y el final.',
    ));
  });

  test('one rep is not an average', () {
    final body = one(
      'curl_side',
      pattern('range_shorter', reps: [4], from: 100, to: 80),
    ).body;
    expect(body, startsWith('En la rep 4 fue de 80°; al principio, de 100°.'));
  });

  test('a pattern over every rep names the whole set', () {
    final body = one(
      'curl_side',
      pattern('torso_moves', reps: [1, 2, 3, 4, 5, 6], to: 16.5),
    ).body;
    expect(body, startsWith('En toda la serie el torso se movió 16,5°'));
  });

  test('a flagged set skips steady by id', () {
    final set = coaching([pattern('steady', unit: '')]);
    expect(localFeedback('curl_side', set), hasLength(1));
    expect(localFeedback('curl_side', set, flagged: true), isEmpty);
  });

  test('tempo is told without advice', () {
    for (final p in all.where((p) => p.id.endsWith('er') && p.unit == 'ms')) {
      expect(one('curl_side', p).body, isNot(contains('Probá')));
    }
  });

  test('a deviation that repeats another pattern goes last but previous', () {
    final previous = all.last;
    for (final (exercise, twin) in [
      ('squat_side', all[2]),
      ('shoulder_press_front', all[0]),
    ]) {
      final list = localFeedback(
        exercise,
        coaching([all[1], twin, all[4]]),
        previous: previous,
      );
      expect(
        [for (final f in list) f.title],
        [
          one(exercise, twin).title,
          'Bajada breve',
          one(exercise, all[1]).title,
          'Frente a la serie anterior',
        ],
      );
    }
    expect(
      localFeedback('curl_side', coaching([all[1], all[2]])).first,
      one('curl_side', all[1]),
    );
  });
}
