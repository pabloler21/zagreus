import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zagreus/coach.dart';
import 'package:zagreus/coaching.dart';
import 'package:yaml/yaml.dart';
import 'package:zagreus/provider.dart';
import 'package:zagreus/rules.dart';
import 'package:zagreus/session.dart';
import 'package:zagreus/storage.dart';
import 'package:zagreus/workout.dart';

import 'capture_test.dart' show sample;
import 'coach_simulation_test.dart' show demo;

const Pattern grows = (
  id: 'deviation_grows',
  reps: [4, 5, 6],
  side: null,
  from: 4.0,
  to: 18.0,
  unit: 'deg',
);
const Pattern before = (
  id: 'previous_lowering',
  reps: [],
  side: null,
  from: 1500,
  to: 800,
  unit: 'ms',
);

Json coaching({List<Json>? patterns, int version = 1}) => {
  'version': version,
  'reps': [
    RepEvidence(
      repId: 1,
      loweringMs: 800,
      faults: version == 1 ? const {} : const {'drift': null},
    ).toJson(),
  ],
  'patterns':
      patterns ??
      [
        {
          'id': 'lowering_brief',
          'reps': [1],
          'side': null,
          'from': null,
          'to': 800,
          'unit': 'ms',
        },
      ],
};

Report report([Json? described]) => Report.parse({
  ...sample(),
  'replay': {'marker_replay': 'MARKER'},
  'profile': 'MARKER',
  'date': 'MARKER',
  'coaching': ?described,
});

Entry entry(
  int day, {
  String id = 'MARKER_id',
  String exercise = 'curl_side',
  bool manual = false,
  Load? load,
  Json? described,
}) => Entry(
  DateTime.utc(2026, 1, day),
  exercise,
  1,
  9.9,
  id: id,
  manual: manual,
  load: load,
  coaching: described == null ? null : Coaching.parse(described),
);

Json request(List<Pattern> patterns) => {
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
};

Json answer({
  String evidence = 'deviation_grows',
  String observation = 'Pasó en {reps}, de {desde} a {hasta}.',
  String why = 'Se acumula cansancio.',
  String suggestion = 'Fijá el codo al costado.',
}) => {
  'points': [
    {
      'evidence': evidence,
      'observation': observation,
      'why': why,
      'suggestion': suggestion,
    },
  ],
};

void main() {
  test('only the closed list of keys leaves the phone', () {
    // A rank mark is derived from the profile: none of it may leave either.
    final previous = entry(
      1,
      load: (kg: 10, perSide: true),
    ).withMark((strengthKg: 111.5, referenceKg: 222.5));
    Json build(bool share) => coachRequest(
      report(coaching()),
      goal: Goal.muscle,
      load: (kg: 12.5, perSide: false),
      previous: previous,
      change: before,
      shareHistory: share,
    );
    const allowed = {
      'exercise',
      'goal',
      'reps',
      'patterns',
      'load',
      'previous_load',
      'kg',
      'per_side',
      'id',
      'side',
      'from',
      'to',
      'unit',
      'rep_id',
      'lowering_ms',
      'lifting_ms',
      'hold_ms',
      'range_deg',
      'deviation_deg',
      'left_deg',
      'right_deg',
      'side_gap_deg',
      'short_side',
      'torso_deg',
      'phases',
      'lifting',
      'lowering',
      'faults',
      'flags',
      'title',
      'phrase',
    };
    void check(Object? value) {
      if (value is Map) {
        expect(allowed.containsAll(value.keys), isTrue, reason: '$value');
        value.values.forEach(check);
      } else if (value is List) {
        value.forEach(check);
      }
    }

    // A measured set: the only other keys are its card's fault ids.
    for (final exercise in exercises) {
      final data = demo(exercise);
      for (final r in data['reps'] as List) {
        expect((r as Json).remove('faults').keys, hasLength(3));
      }
      check(data);
      expect(data.keys, [
        'exercise',
        'goal',
        'phases',
        'faults',
        'reps',
        'patterns',
      ]);
      for (final f in data['faults'] as List) {
        expect((f as Map).keys, ['id', 'title', 'phrase']);
      }
      expect(jsonEncode(data), isNot(contains('score')));
    }

    for (final share in [false, true]) {
      final data = build(share);
      check(data);
      expect(
        jsonEncode(data),
        isNot(matches(RegExp('MARKER|2026|9\\.9|score|111|222|strength'))),
      );
    }
    final closed = build(false);
    expect(closed.keys, [
      'exercise',
      'goal',
      'phases',
      'faults',
      'reps',
      'patterns',
    ]);
    // Without a card there is nothing to name.
    expect(closed['faults'], isEmpty);
    expect(closed['goal'], 'muscle');
    expect(closed['patterns'], hasLength(1));
    final open = build(true);
    expect(open['load'], {'kg': 12.5, 'per_side': false});
    expect(open['previous_load'], {'kg': 10.0, 'per_side': true});
    expect((open['patterns'] as List).last['id'], 'previous_lowering');
  });

  test('only the faults the patterns talk about are named', () {
    Map titles(Json data) => {
      for (final f in data['faults'] as List) f['id']: f['title'],
    };
    // side_shorter and deviation_grows talk about the first fault; the second
    // only got worse inside its limit, so it is not worded as committed.
    expect(titles(demo('shoulder_press_front')), {
      'uneven_extension': 'Los brazos terminaron desparejos',
      'incomplete_extension': 'La extensión se acortó',
    });
    expect(demo('pulldown')['phases'], {
      'lifting': 'tirón',
      'lowering': 'vuelta',
    });

    // The side gap is pull_up's third fault, here even and never flagged.
    final even = evaluate(
      jsonDecode(File('../eval/golden/coach_pull_up.json').readAsStringSync()),
      [File('../rules/pull_up.yaml').readAsStringSync()],
      coaching: File('../rules/coaching.yaml').readAsStringSync(),
      exercise: 'pull_up',
    );
    final reps = (even.coaching!.toJson()['reps'] as List).take(2).toList();
    final data = coachRequest(
      Report.parse({
        ...even.raw,
        'reps': (even.raw['reps'] as List).take(2).toList(),
        'feedback': {
          ...even.raw['feedback'] as Json,
          'reps': (even.raw['feedback']['reps'] as List).take(2).toList(),
          'total': 2,
          'assessed': 2,
        },
        'coaching': {
          'version': 2,
          'reps': reps,
          'patterns': [
            {
              'id': 'lowering_brief',
              'reps': [1],
              'side': null,
              'from': null,
              'to': 800,
              'unit': 'ms',
            },
          ],
        },
      }),
      change: (
        id: 'previous_side_gap',
        reps: const [],
        side: null,
        from: 20,
        to: 0,
        unit: 'deg',
      ),
      shareHistory: true,
    );
    expect(titles(data), {
      'uneven_pull': 'la diferencia entre los brazos fue de',
    });
  });

  test('the request takes the edited load', () async {
    final history = History();
    await history.save(entry(2, id: 'a', load: (kg: 10, perSide: false)));
    await history.setLoad('a', (kg: 15, perSide: false));
    final data = coachRequest(
      report(coaching()),
      load: (await history.find('a'))!.load,
      shareHistory: true,
    );
    expect(data['load'], {'kg': 15.0, 'per_side': false});
  });

  test('no request without measured patterns', () {
    for (final r in [report(), report(coaching(patterns: []))]) {
      expect(
        () => coachRequest(r, shareHistory: false),
        throwsA(isA<Failure>()),
      );
    }
  });

  test('placeholders are filled from the request', () {
    final found = validateCoach(request([grows]), answer()).single;
    expect(found.observation, 'Pasó en 4, 5 y 6, de 4° a 18°.');
    expect(found.pattern.id, 'deviation_grows');
    const side = (
      id: 'side_shorter',
      reps: [4, 5],
      side: 'left',
      from: null,
      to: 12.5,
      unit: 'deg',
    );
    expect(
      validateCoach(
        request([side]),
        answer(
          evidence: 'side_shorter',
          observation: ' El brazo {lado} en {reps}: {hasta}. ',
        ),
      ).single.observation,
      'El brazo izquierdo en 4 y 5: 12,5°.',
    );
    expect(
      validateCoach(
        request([before]),
        answer(
          evidence: 'previous_lowering',
          observation: 'De {desde} a {hasta}.',
        ),
      ).single.observation,
      'De 1,5 s a 0,8 s.',
    );
    expect(formatAmount(0.42, 'ratio'), '42 % del largo del torso');
    expect(formatReps([4]), '4');
    expect(formatSide('right'), 'derecho');
  });

  test('normal prose is accepted', () {
    for (final text in [
      'Subí con los dos brazos a la vez.',
      'En una repetición frená un momento.',
      'La medición muestra eso.',
      'Cuidá la técnica en las próximas repeticiones.',
      'Mantené la espalda recta en las primeras repeticiones.',
      'a' * 220,
      'Si buscás técnica, una buena opción es bajar el peso.',
      'Trabajá la técnica con la carga correcta.',
      'Buscá la misma altura que en la primera repetición.',
      'Frená en la última repetición.',
      'Hacé {reps} repeticiones así.',
      'Sostené las repeticiones {reps}.',
      'A veces pasa.',
      'Muchas veces ayuda frenar.',
      'Bajá con control.\nSubí igual.',
    ]) {
      expect(
        validateCoach(request([grows]), answer(suggestion: text)),
        hasLength(1),
        reason: text,
      );
    }
  });

  test('only the compound ids of the request are evidence', () {
    final data = demo('crunch');
    Json cite(String id) => answer(evidence: id, observation: 'En {reps}.');
    expect(validateCoach(data, cite('fault_always.hip_lift')), hasLength(1));
    for (final id in [
      'fault_always.short_range', // in the card, not in this set
      'fault_some.hip_lift',
      'fault_always.hip_lift.x',
      'fault_always',
      'hip_lift',
    ]) {
      expect(
        () => validateCoach(data, cite(id)),
        throwsFormatException,
        reason: id,
      );
    }
    // A fault_always has no `from`.
    expect(
      () => validateCoach(
        data,
        answer(evidence: 'fault_always.hip_lift', observation: '{desde}.'),
      ),
      throwsFormatException,
    );
  });

  test('every card wording passes, and the prompt names every exercise', () {
    final prompt = File('assets/coach/prompt.txt').readAsStringSync();
    for (final exercise in exercises) {
      expect(prompt, contains('$exercise ('));
      final card = loadYaml(File('../rules/$exercise.yaml').readAsStringSync());
      for (final fault in card['faults']) {
        for (final key in ['title', 'trend', 'phrase', 'cue']) {
          expect(
            validateCoach(request([grows]), answer(suggestion: fault[key])),
            hasLength(1),
            reason: '$exercise ${fault[key]}',
          );
        }
      }
    }
  });

  test('only the measured side may be written out', () {
    const Pattern side = (
      id: 'side_shorter',
      reps: [2],
      side: 'left',
      from: null,
      to: 20.0,
      unit: 'deg',
    );
    List<CoachPoint> check(String text) => validateCoach(
      request([side]),
      answer(evidence: 'side_shorter', observation: text),
    );
    expect(
      check('El brazo izquierdo quedó corto, {hasta}.').single.observation,
      'El brazo izquierdo quedó corto, 20°.',
    );
    for (final text in [
      'El brazo derecho quedó corto, {hasta}.',
      'El lado izquierdo y el derecho, {hasta}.',
    ]) {
      expect(() => check(text), throwsFormatException, reason: text);
    }
  });

  test('anything unverified is rejected', () {
    for (final text in [
      '',
      '   ',
      'a' * 221,
      'Bajá en 3.',
      'Bajá en ②.',
      'Bajá en ٣.',
      'Usá {peso}.',
      'Usá {lado}.',
      'Usá {reps.',
      'El brazo Izquierdo.',
      'La DERECHA.',
      'Consultá a un medico.',
      'Consultá a un Médico.',
      'Evita lesiónes.',
      'Si hay dolor, frená.',
      'Bajá tres grados más.',
      'Contá dos segundos.',
      'Contá un segundo.',
      'Mirá la cuarta repetición.',
      'Las tres últimas repeticiones.',
      'Usá veinte kilos.',
      'Tu tecnica es correcta.',
      'La técnica se ve muy buena.',
      'Impecable técnica.',
      'Probá cuidar la espalda baja para prevenir molestias.',
      'Así protegés la zona lumbar y evitás un tirón muscular.',
      'Bajá el riesgo de una contractura.',
      'Consultá a un kinesiólogo.',
      'La forma es correcta, seguí así.',
      'La ejecución fue muy buena.',
      'Lo hiciste perfecto.',
      'Hiciste bien el movimiento.',
      '{reps} segundos.',
      '{reps} kilos.',
      '{hasta} kilos.',
      '{hasta}-grados.',
      '{desde}, centímetros.',
      '{hasta}%.',
      '{hasta} por ciento.',
      '{reps} libras.',
      '{reps} minutos.',
      '{reps} veces.',
      'izq\u200buierdo',
      'izquier\u00addo',
      'le\u200bsión',
      'dol\u2060or',
      'lèsión',
      'dôlor',
      'le\ufe0fsión',
      'Bajá\tlento.',
      '\u200b',
      'La técnica es excelente.',
      'La técnica estuvo adecuada.',
      'Técnica adecuada.',
      'Ejecutaste la serie correctamente.',
      'La ejecución fue perfecta.',
      'Probá tres veces.',
      'Subí cinco centímetros.',
      'Alejate dos metros.',
      'Sumá cinco libras.',
      'Descansá dos minutos.',
      'Un diez por ciento.',
      'Bajá dos-segundos.',
      'Cero grados.',
      'Contá un par de segundos.',
      'Podés lastimarte.',
      'Una tendinitis.',
      'Una hernia.',
      'Se inflama.',
      'En la segunda repetición.',
    ]) {
      expect(
        () => validateCoach(request([grows]), answer(suggestion: text)),
        throwsFormatException,
        reason: text,
      );
    }
    final point = (answer()['points'] as List).single as Json;
    for (final response in [
      null,
      <String, dynamic>{},
      {'points': []},
      {
        'points': [point, point],
      },
      {
        'points': [
          {...point, 'extra': 'x'},
        ],
      },
      {...answer(), 'extra': 1},
      answer(evidence: 'steady'),
      answer(observation: 'Sin marcas.'),
    ]) {
      expect(
        () => validateCoach(request([grows]), response),
        throwsFormatException,
        reason: '$response',
      );
    }
    expect(
      () => validateCoach(request([grows]), answer(why: '\u200b')),
      throwsFormatException,
    );
    // A previous_* pattern has no reps to show.
    expect(
      () => validateCoach(
        request([before]),
        answer(evidence: 'previous_lowering', observation: 'En {reps}.'),
      ),
      throwsFormatException,
    );
  });

  test('the body asks for privacy and a strict schema', () {
    final schema = jsonDecode(
      File('assets/coach/schema.json').readAsStringSync(),
    );
    final body = coachBody('a/b', 'prompt', schema, {'exercise': 'curl_side'});
    expect(body['model'], 'a/b');
    expect(body['max_tokens'], 3000);
    expect(body['reasoning'], {'effort': 'low'});
    // For a model that does not reason.
    expect(
      coachBody('a/b', 'prompt', schema, {}, reasoning: false),
      isNot(contains('reasoning')),
    );
    expect(body['provider'], {
      'data_collection': 'deny',
      'require_parameters': true,
    });
    expect(body['response_format']['json_schema']['strict'], isTrue);
  });

  test('failures are distinct and never carry the provider text', () {
    String message(int status, Object body) {
      try {
        parseCoach(request([grows]), status, jsonEncode(body));
      } on Failure catch (e) {
        expect(e.message, endsWith('El informe local sigue acá.'));
        expect(e.message, isNot(contains('SECRET')));
        return e.message;
      }
      fail('accepted');
    }

    Json error(int code) => {
      'error': {'code': code, 'message': 'SECRET'},
    };
    final codes = [400, 401, 402, 403, 404, 408, 429, 500];
    expect({for (final c in codes) message(c, error(c))}, hasLength(8));
    expect(message(503, error(503)), message(404, error(404)));
    expect(message(200, error(429)), message(429, error(429)));
    expect(
      message(200, {
        'choices': [
          {'finish_reason': 'error', 'error': error(402)['error']},
        ],
      }),
      message(402, error(402)),
    );
    expect(
      message(200, {
        'choices': [
          {'finish_reason': 'length'},
        ],
      }),
      contains('cortada'),
    );
    expect(message(200, 'SECRET'), contains('no pasó la revisión'));
  });

  test('coaching is stored without points and survives bad values', () {
    final data = sample();
    data['replay'] = {'private': true};
    data['coaching'] = coaching();
    final stored = Entry.fromReport(Report.parse(data)).toJson();
    expect(jsonDecode(stored['coaching']).keys, [
      'version',
      'reps',
      'patterns',
    ]);
    final read = Entry.parse(stored);
    expect(read.coaching!.patterns.single.id, 'lowering_brief');
    expect(read.withLoad(null).coaching, same(read.coaching));
    for (final bad in ['{', '[]', '{"version":1}', 7]) {
      expect(Entry.parse({...stored, 'coaching': bad}).coaching, isNull);
    }
  });

  test('previous is the latest older measured set of the same kind', () async {
    final history = History();
    final current = entry(10, id: 'now', described: coaching());
    for (final e in [
      // Sets measured by an older version still compare.
      entry(5, id: 'wanted', described: coaching(version: 2)),
      entry(3, id: 'older', described: coaching()),
      current,
      entry(11, id: 'newer', described: coaching()),
      entry(9, id: 'manual', manual: true, described: coaching()),
      entry(9, id: 'other', exercise: 'squat_side', described: coaching()),
      entry(9, id: 'unmeasured'),
    ]) {
      await history.save(e);
    }
    expect((await history.previous(current))!.id, 'wanted');
    expect(await history.previous(entry(1, described: coaching())), isNull);
  });

  test('preferences live in memory too and survive clearing sets', () async {
    final history = History();
    expect(await history.goal(), isNull);
    expect(await history.coachAccepted(), isFalse);
    await history.setGoal(Goal.strength);
    await history.acceptCoach();
    await history.clear();
    expect(await history.goal(), Goal.strength);
    expect(await history.coachAccepted(), isTrue);
  });

  // The app's own statements on a real SQLite, through Python's stdlib.
  test('v1 to v4 databases migrate to v5 keeping their data', () async {
    const preferences =
        'CREATE TABLE preferences(key TEXT PRIMARY KEY,value INTEGER NOT NULL)';
    const sets =
        'CREATE TABLE sets(id TEXT PRIMARY KEY,date TEXT NOT NULL,exercise TEXT NOT NULL,reps INTEGER NOT NULL,score REAL)';
    const notice = "INSERT INTO preferences VALUES('notice_v1',1)";
    final old = {
      1: [
        'CREATE TABLE sets(date TEXT PRIMARY KEY,exercise TEXT NOT NULL,reps INTEGER NOT NULL,score REAL)',
        preferences,
        notice,
        "INSERT INTO sets VALUES('2026-01-01T00:00:00.000Z','curl_side',7,9.0)",
      ],
      2: [
        sets,
        preferences,
        notice,
        "INSERT INTO sets VALUES('i','2026-01-01T00:00:00.000Z','curl_side',7,9.0)",
      ],
      3: [
        sets,
        'ALTER TABLE sets ADD COLUMN manual INTEGER NOT NULL DEFAULT 0',
        'ALTER TABLE sets ADD COLUMN load_kg REAL',
        'ALTER TABLE sets ADD COLUMN per_side INTEGER',
        'ALTER TABLE sets ADD COLUMN times TEXT',
        'CREATE TABLE profile(id INTEGER PRIMARY KEY CHECK(id=1),height_cm REAL,weight_kg REAL,weighed_at TEXT,age INTEGER,sex TEXT)',
        preferences,
        notice,
        "INSERT INTO sets VALUES('i','2026-01-01T00:00:00.000Z','curl_side',7,9.0,1,12.5,1,'[[1,2,3]]')",
        "INSERT INTO profile VALUES(1,178,74.5,'w',28,'x')",
      ],
    };
    old[4] = [
      ...old[3]!,
      'ALTER TABLE sets ADD COLUMN coaching TEXT',
      "UPDATE sets SET coaching='${jsonEncode(coaching())}'",
    ];
    const script = '''
import json, sqlite3, sys
db = sqlite3.connect(":memory:")
db.row_factory = sqlite3.Row
for statement in json.loads(sys.argv[1]):
    db.execute(statement)
names = [r[0] for r in db.execute("SELECT name FROM sqlite_master WHERE type='table'")]
print(json.dumps({n: {"columns": [c[1] for c in db.execute(f"PRAGMA table_info({n})")],
    "rows": [dict(r) for r in db.execute(f"SELECT * FROM {n}")]} for n in names}))
''';
    Future<Map> run(List<String> statements) async {
      final result = await Process.run(
        Platform.isWindows ? 'python' : 'python3',
        ['-c', script, jsonEncode(statements)],
      );
      expect(result.exitCode, 0, reason: '${result.stderr}');
      return jsonDecode(result.stdout as String);
    }

    final fresh = await run(LocalHistory.migration(0));
    expect(
      fresh['sets']['columns'],
      containsAll(['coaching', 'strength_kg', 'reference_kg']),
    );
    for (final MapEntry(key: version, value: seed) in old.entries) {
      final db = await run([...seed, ...LocalHistory.migration(version)]);
      expect(db.keys.toSet(), fresh.keys.toSet(), reason: 'v$version');
      for (final table in fresh.keys) {
        expect(
          db[table]['columns'],
          fresh[table]['columns'],
          reason: 'v$version $table',
        );
      }
      expect(db['preferences']['rows'], [
        {'key': 'notice_v1', 'value': 1},
      ]);
      final row = db['sets']['rows'].single as Map<String, dynamic>;
      final read = Entry.parse(row);
      expect(
        (read.date, read.exercise, read.reps, read.score),
        (DateTime.utc(2026), 'curl_side', 7, 9.0),
      );
      expect(read.coaching, version == 4 ? isNotNull : isNull);
      expect(read.mark, isNull);
      if (version == 1) expect(read.id, matches(RegExp(r'^[0-9a-f]{32}$')));
      if (version > 1) expect(read.id, 'i');
      if (version >= 3) {
        expect(read.load, (kg: 12.5, perSide: true));
        expect(read.manual, isTrue);
        expect(read.times, [(start: 1, turn: 2, end: 3)]);
        expect(db['profile']['rows'].single['weight_kg'], 74.5);
      }
    }
  });
}
