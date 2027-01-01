import 'package:flutter_test/flutter_test.dart';
import 'package:zagreus/coaching.dart';
import 'package:zagreus/coaching_text.dart';
import 'package:zagreus/offline.dart';
import 'package:zagreus/rules.dart' show exercises;
import 'package:zagreus/session.dart';

Pattern pattern(
  String id, {
  List<int> reps = const [2, 4],
  String? side,
  double? from,
  double? to,
  String unit = 'deg',
}) => (id: id, reps: reps, side: side, from: from, to: to, unit: unit);

final all = [
  pattern('side_shorter', reps: [4, 5, 6], side: 'left', to: 18),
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

/// The real demo report of [exercise], with its card, carrying [patterns].
Report withPatterns(
  Report demo,
  List<Pattern> patterns, {
  List<String> flagged = const [],
}) {
  final ids = [for (final f in demo.faults) f.id];
  return Report.parse({
    ...demo.raw,
    'coaching': {
      'version': 2,
      'reps': [
        for (var i = 1; i <= demo.reps.length; i++)
          RepEvidence(
            repId: i,
            faults: {for (final id in ids) id: 1},
            flags: i == 1 ? flagged : const [],
          ).toJson(),
      ],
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
    },
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Map<String, Report> demos;
  setUpAll(() async {
    demos = {for (final name in exercises) name: await example('coach_$name')};
  });

  Finding one(String exercise, Pattern p) =>
      localFeedback(withPatterns(demos[exercise]!, []), previous: p).single;

  void clean(Finding f, String reason) {
    final text = '${f.title}. ${f.body}';
    expect(
      text,
      isNot(
        contains(
          RegExp(
            r'\bcorrect|perfect|impecable|\bbuen|\bbien\b|lesi|dolor|\d\.\d|!|\{|\}| {2}|null',
            caseSensitive: false,
          ),
        ),
      ),
      reason: reason,
    );
    expect(f.title, isNotEmpty, reason: reason);
    expect(f.body, isNot(startsWith(' ')), reason: reason);
    expect(f.body, endsWith('.'), reason: reason);
  }

  test('all 48 faults say their numbers in their three forms', () {
    var count = 0;
    for (final exercise in exercises) {
      final demo = demos[exercise]!;
      for (final (i, f) in demo.faults.indexed) {
        count++;
        final to = f.unit == 'ratio' ? 0.42 : (f.unit == 'ms' ? 500.0 : 12.0);
        final from = f.unit == 'ratio' ? 0.2 : (f.unit == 'ms' ? 900.0 : 5.0);
        final amount = switch (f.unit) {
          'ratio' => '42 % del largo del torso',
          'ms' => '0,5 s',
          _ => '12°',
        };
        for (final p in [
          pattern(
            'fault_always.${f.id}',
            reps: [for (final r in demo.reps) r.number],
            to: to,
            unit: f.unit,
          ),
          pattern('fault_some.${f.id}', to: to, unit: f.unit),
          pattern(
            i == 0 ? 'deviation_grows' : 'fault_grows.${f.id}',
            from: from,
            to: to,
            unit: f.unit,
          ),
        ]) {
          final found = localFeedback(withPatterns(demo, [p])).single;
          final reason = '$exercise ${p.id}';
          clean(found, reason);
          expect(found.body, contains('${f.phrase} $amount'), reason: reason);
          expect(found.body, endsWith(f.cue), reason: reason);
          expect(
            found.title,
            p.from == null ? f.title : f.trend,
            reason: reason,
          );
        }
      }
    }
    expect(count, 48);
  });

  test('every other id is clean for every exercise', () {
    for (final exercise in exercises) {
      for (final p in all) {
        final found = one(exercise, p);
        clean(found, '$exercise ${p.id}');
        if (p.id == 'steady') continue;
        expect(found.body, contains(RegExp(r'\d')), reason: p.id);
        expect(found.title, isNot('Serie pareja'), reason: p.id);
      }
    }
  });

  test('fixed wording', () {
    expect(one('shoulder_press_front', all[0]), (
      title: 'El brazo izquierdo quedó más corto',
      body: 'En las reps 4, 5 y 6 terminó unos 18° más flexionado que el derecho. Probá terminar la subida con una extensión pareja de ambos brazos.',
    ));
    expect(one('lateral_raise', all[0]), (
      title: 'El brazo izquierdo subió menos',
      body: 'En las reps 4, 5 y 6 subió unos 18° menos que el derecho. Probá subir los dos brazos a la vez.',
    ));
    expect(one('curl_side', all[3]), (
      title: 'Bajada breve',
      body: 'Bajaste en 0,6 s de promedio. Probá bajar más lento y compará cómo se siente.',
    ));
    expect(one('curl_side', all[4]).body, 'Subiste en 0,4 s de promedio.');
    expect(one('pulldown', all[3]), (
      title: 'Vuelta breve',
      body: 'La vuelta duró 0,6 s de promedio. Probá ir más lento y compará cómo se siente.',
    ));
    expect(one('row', all[7]).title, 'El tirón se hizo más rápido');
    expect(
      one('crunch', all[4]).body,
      'Subiste en 0,4 s de promedio. Probá subir más lento, sin envión.',
    );
    expect(one('curl_side', all[9]), (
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

  test('steady never sits next to a flag, on any fault', () {
    final demo = demos['curl_side']!;
    final steady = [pattern('steady', unit: '')];
    final set = withPatterns(demo, steady);
    expect(localFeedback(set), hasLength(1));
    expect(localFeedback(set, flagged: true), isEmpty);
    expect(
      localFeedback(withPatterns(demo, steady, flagged: [demo.faults.last.id])),
      isEmpty,
    );
  });

  test('tempo is told without advice', () {
    for (final p in all.where((p) => p.id.endsWith('er') && p.unit == 'ms')) {
      expect(one('curl_side', p).body, isNot(contains('Probá')));
    }
  });

  test('a fault growth goes before its always, with the advice once', () {
    final demo = demos['curl_side']!;
    for (final (i, f) in demo.faults.indexed) {
      final list = localFeedback(
        withPatterns(demo, [
          pattern('fault_always.${f.id}', to: 12, unit: f.unit),
          pattern(
            i == 0 ? 'deviation_grows' : 'fault_grows.${f.id}',
            from: 5,
            to: 12,
            unit: f.unit,
          ),
        ]),
      );
      expect([for (final x in list) x.title], [f.trend, f.title]);
      expect(list.first.body, endsWith(f.cue));
      expect(list.last.body, isNot(contains(f.cue)));
    }
  });

  test('a shorter range is told once', () async {
    final demo = await example('coach_crunch');
    final told = localFeedback(
      withPatterns(demo, [
        pattern('range_shorter', from: 30, to: 20),
        pattern('deviation_grows', from: 30, to: 20),
      ]),
    );
    expect(told.map((f) => f.title), ['El recorrido se acortó']);
  });
}
