import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zagreus/coach.dart';
import 'package:zagreus/provider.dart';
import 'package:zagreus/rules.dart';
import 'package:zagreus/session.dart';

Json demo(String exercise) => coachRequest(
  evaluate(
    jsonDecode(File('../eval/golden/coach_$exercise.json').readAsStringSync()),
    [for (final e in exercises) File('../rules/$e.yaml').readAsStringSync()],
    coaching: File('../rules/coaching.yaml').readAsStringSync(),
    exercise: exercise,
  ),
  shareHistory: false,
);

/// A point that only uses the placeholders this pattern has a value for.
Json point(Map p) => {
  'evidence': p['id'],
  'observation': p['id'] == 'steady'
      ? 'La serie se mantuvo pareja en lo medido.'
      : [
          if (p['side'] != null) 'El brazo {lado} quedó más corto.',
          if ((p['reps'] as List).isNotEmpty) 'Pasó en {reps}.',
          if (p['from'] != null) 'Cambió desde {desde}.',
          if (p['to'] != null) 'Quedó en {hasta}.',
        ].join(' '),
  'why': 'Se acumula cansancio y una repetición cambia el ritmo.',
  'suggestion': 'Probá empujar con los dos brazos a la vez.',
};

String body(Object? points, {String finish = 'stop', String? content}) =>
    jsonEncode({
      'choices': [
        {
          'finish_reason': finish,
          'message': {
            'content': content ?? jsonEncode({'points': points}),
          },
        },
      ],
    });

void main() {
  test('40 simulated responses: every valid one in, no invalid one', () {
    var accepted = 0, rejected = 0;
    for (final exercise in exercises.take(4)) {
      final request = demo(exercise);
      final points = [
        for (final p in (request['patterns'] as List).take(3)) point(p),
      ];
      final first = points.first;
      List<Json> changed(String key, String text) => [
        {...first, key: '${first[key]} $text'},
      ];
      final valid = [
        body(points),
        body([first]),
        body([points.last]),
        body(points.reversed.toList()),
      ];
      final invalid = [
        body(changed('observation', 'Fueron 18 grados.')),
        body(changed('suggestion', 'Cuidá el brazo izquierdo.')),
        body([
          {...first, 'evidence': 'arched_back'},
        ]),
        body(changed('why', 'Puede venir de una lesión.')),
        body(points, finish: 'length'),
        body([]),
      ];
      expect(valid.length + invalid.length, 10);
      for (final response in valid) {
        final found = parseCoach(request, 200, response);
        expect(found, isNotEmpty, reason: exercise);
        for (final p in found) {
          expect(
            '${p.observation} ${p.why} ${p.suggestion}',
            isNot(contains('{')),
          );
        }
        accepted++;
      }
      for (final response in invalid) {
        expect(
          () => parseCoach(request, 200, response),
          throwsA(isA<Failure>()),
          reason: '$exercise $response',
        );
        rejected++;
      }
    }
    expect((accepted, rejected), (16, 24));
  });
}
