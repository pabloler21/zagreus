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

typedef Answer = (String, String, String, String);

Json point(Answer a) => {
  'evidence': a.$1,
  'observation': a.$2,
  'why': a.$3,
  'suggestion': a.$4,
};

/// Per demo, two good answers and two spoiled ones: one field of the first good
/// point replaced.
const answers = <String, ({List<List<Answer>> valid, List<(String, String)> invalid})>{
  'curl_side': (
    valid: [
      [
        (
          'deviation_grows',
          'En {reps} el brazo se desplazó más: pasó de {desde} a {hasta}.',
          'Quizás el cansancio te lleva a ayudarte con el hombro.',
          'Dejá el codo quieto al costado y subí con control.',
        ),
        (
          'fault_grows.torso_swing',
          'El torso se balanceó más en {reps}: de {desde} a {hasta}.',
          'Tal vez tomás envión para terminar la subida.',
          'Probá con la espalda apoyada en la pared.',
        ),
      ],
      [
        (
          'torso_moves',
          'El torso se movió en promedio {hasta} en las repeticiones {reps}.',
          'El peso puede estar pidiendo envión.',
          'Arrancá cada subida con el cuerpo quieto.',
        ),
      ],
    ],
    invalid: [
      ('evidence', 'fault_grows.arched_back'),
      ('observation', 'El brazo se movió 20 grados.'),
    ],
  ),
  'shoulder_press_front': (
    valid: [
      [
        (
          'side_shorter',
          'El brazo {lado} quedó más corto en {reps}, con una diferencia de {hasta}.',
          'Puede que ese lado se canse antes.',
          'Empujá mirando que los dos codos lleguen a la misma altura.',
        ),
        (
          'lowering_faster',
          'La bajada pasó de {desde} a {hasta} en {reps}.',
          'Quizás al final soltás el peso.',
          'Bajá más lento, frenando todo el recorrido.',
        ),
      ],
      [
        (
          'fault_grows.incomplete_extension',
          'En {reps} los codos llegaron arriba con menos extensión: de {desde} a {hasta}.',
          'Podría acumularse cansancio hacia el final.',
          'Terminá de estirar arriba antes de bajar.',
        ),
      ],
    ],
    invalid: [
      ('suggestion', 'Empujá más con el brazo izquierdo.'),
      ('evidence', 'fault_always.incomplete_extension'),
    ],
  ),
  'squat_side': (
    valid: [
      [
        (
          'deviation_grows',
          'La rodilla llegó abajo a {desde} al principio y a {hasta} en {reps}.',
          'Puede que acortes la bajada cuando te cansás.',
          'Marcá la misma profundidad en cada bajada, sin apurarte.',
        ),
      ],
      [
        (
          'range_shorter',
          'El recorrido pasó de {desde} a {hasta} en {reps}.',
          'Podría acumularse cansancio hacia el final.',
          'Usá una referencia detrás para bajar siempre hasta el mismo lugar.',
        ),
      ],
    ],
    invalid: [
      ('why', 'Puede venir de una lesión en la rodilla.'),
      ('suggestion', 'Bajá en tres segundos.'),
    ],
  ),
  'bench_side': (
    valid: [
      [
        (
          'lowering_brief',
          'La bajada duró en promedio {hasta} en {reps}.',
          'Quizás dejás caer la barra para ganar rebote.',
          'Bajá más lento y frená antes de empujar.',
        ),
        (
          'deviation_grows',
          'La muñeca cambió al volver arriba: de {desde} a {hasta} en {reps}.',
          'Podría acumularse cansancio hacia el final.',
          'Volvé cada vez al mismo punto sobre el pecho.',
        ),
      ],
      [
        (
          'lifting_brief',
          'La subida duró en promedio {hasta}.',
          'Puede que empujes con apuro.',
          'Subí con control hasta arriba.',
        ),
      ],
    ],
    invalid: [
      ('evidence', 'fault_always.short_range'),
      ('observation', 'La muñeca se corrió 13° al final.'),
    ],
  ),
  'incline_press': (
    valid: [
      [
        (
          'fault_always.incomplete_extension',
          'En {reps} el codo llegó arriba a {hasta}.',
          'Tal vez cortás arriba para no perder tensión.',
          'Estirá los brazos del todo antes de volver a bajar.',
        ),
      ],
      [
        (
          'deviation_grows',
          'La muñeca cambió al volver arriba de {desde} a {hasta} en {reps}.',
          'Podría acumularse cansancio hacia el final.',
          'Fijá un punto en el techo y terminá ahí cada empuje.',
        ),
      ],
    ],
    invalid: [
      ('suggestion', 'Apoyá más fuerte el pie derecho.'),
      ('why', 'Puede haber dolor en el hombro.'),
    ],
  ),
  'push_up': (
    valid: [
      [
        (
          'fault_always.hip_sag',
          'La cadera bajó de la línea del cuerpo {hasta} en promedio, en {reps}.',
          'Puede que aflojes el abdomen durante la serie.',
          'Apretá abdomen y glúteos antes de cada bajada.',
        ),
        (
          'fault_grows.shallow_depth',
          'El codo llegó abajo a {desde} al principio y a {hasta} en {reps}.',
          'Podría acumularse cansancio hacia el final.',
          'Bajá hasta la misma marca aunque hagas menos repeticiones.',
        ),
      ],
      [
        (
          'range_shorter',
          'El recorrido se acortó de {desde} a {hasta} en {reps}.',
          'Podría acumularse cansancio hacia el final.',
          'Probá con las manos en un banco para completar cada bajada.',
        ),
      ],
    ],
    invalid: [
      ('evidence', 'fault_always.bent_knees'),
      ('suggestion', 'Hacé 8 repeticiones más lentas.'),
    ],
  ),
  'pull_up': (
    valid: [
      [
        (
          'fault_always.short_pull',
          'En {reps} los codos llegaron arriba a {hasta}.',
          'El peso del cuerpo puede ser mucho para completar la subida.',
          'Probá con una banda de ayuda y llevá el pecho hacia la barra.',
        ),
      ],
      [
        (
          'fault_grows.uneven_pull',
          'La diferencia entre los brazos pasó de {desde} a {hasta} en {reps}.',
          'Puede que un lado tire más cuando llega el cansancio.',
          'Pensá en bajar los dos codos a la vez.',
        ),
        (
          'range_shorter',
          'El recorrido fue de {desde} a {hasta} en {reps}.',
          'Podría acumularse cansancio hacia el final.',
          'Cortá la serie cuando ya no llegues a la misma altura.',
        ),
      ],
    ],
    invalid: [
      ('observation', 'El brazo izquierdo tiró menos en {reps}.'),
      ('evidence', 'fault_some.incomplete_hang'),
    ],
  ),
  'row': (
    valid: [
      [
        (
          'fault_always.torso_rise',
          'La inclinación del torso cambió {hasta} en promedio en {reps}.',
          'Quizás levantás el pecho para tomar envión.',
          'Bajá el peso y dejá el torso quieto mientras tirás.',
        ),
      ],
      [
        (
          'fault_grows.short_pull',
          'El codo llegó arriba a {desde} y después a {hasta} en {reps}.',
          'Podría acumularse cansancio hacia el final.',
          'Llevá el codo hacia la cadera en cada tirón.',
        ),
        (
          'range_shorter',
          'El recorrido pasó de {desde} a {hasta}.',
          'Podría acumularse cansancio hacia el final.',
          'Frená un momento arriba para marcar el final.',
        ),
      ],
    ],
    invalid: [
      ('why', 'La zona lumbar puede terminar lastimada.'),
      ('observation', 'El torso cambió veintiséis grados en {reps}.'),
    ],
  ),
  'pulldown': (
    valid: [
      [
        (
          'fault_always.short_pull',
          'Los codos llegaron abajo a {hasta} en {reps}.',
          'Puede que la carga no te deje terminar el tirón.',
          'Bajá la carga y llevá los codos hacia las costillas.',
        ),
      ],
      [
        (
          'fault_grows.lateral_lean',
          'El torso se inclinó hacia un lado: de {desde} a {hasta} en {reps}.',
          'Tal vez te ayudás con el cuerpo cuando te cansás.',
          'Sentate centrado y mantené el pecho quieto.',
        ),
      ],
    ],
    invalid: [
      ('suggestion', 'Inclinate hacia la izquierda para compensar.'),
      ('evidence', 'fault_grows.uneven_pull'),
    ],
  ),
  'deadlift': (
    valid: [
      [
        (
          'fault_always.incomplete_lockout',
          'En {reps} la cadera llegó arriba a {hasta}.',
          'Quizás empezás a bajar antes de terminar de pararte.',
          'Apretá los glúteos arriba y quedate un momento.',
        ),
      ],
      [
        (
          'deviation_grows',
          'Al empezar a subir, el torso se inclinó otros {hasta} en {reps}; antes era {desde}.',
          'La cadera puede adelantarse cuando pesa más el cansancio.',
          'Empujá el piso con las piernas y subí pecho y cadera juntos.',
        ),
      ],
    ],
    invalid: [
      ('evidence', 'fault_always.round_back'),
      ('why', 'Es un riesgo de hernia.'),
    ],
  ),
  'lunge': (
    valid: [
      [
        (
          'fault_always.torso_lean',
          'El torso llegó abajo con una inclinación de {hasta} en {reps}.',
          'Puede que busques equilibrio yendo hacia adelante.',
          'Mirá al frente y bajá la cadera entre los pies.',
        ),
      ],
      [
        (
          'deviation_grows',
          'La rodilla de adelante llegó abajo a {desde} al principio y a {hasta} en {reps}.',
          'Podría acumularse cansancio hacia el final.',
          'Bajá hasta la misma altura usando un apoyo como referencia.',
        ),
        (
          'range_shorter',
          'El recorrido pasó de {desde} a {hasta}.',
          'Podría acumularse cansancio hacia el final.',
          'Terminá la serie antes de acortar la zancada.',
        ),
      ],
    ],
    invalid: [
      ('suggestion', 'Adelantá un poco más la pierna derecha.'),
      ('suggestion', 'Bajá la rodilla hasta 90 en cada zancada.'),
    ],
  ),
  'hip_thrust': (
    valid: [
      [
        (
          'fault_always.foot_position',
          'En {reps} la rodilla llegó arriba a {hasta}.',
          'Los pies pueden haber quedado lejos o cerca del banco.',
          'Acomodá los pies para que la tibia quede vertical arriba.',
        ),
      ],
      [
        (
          'fault_grows.short_range',
          'El recorrido de la cadera fue de {desde} y pasó a {hasta} en {reps}.',
          'Podría acumularse cansancio hacia el final.',
          'Subí la cadera hasta la misma altura en cada repetición.',
        ),
      ],
    ],
    invalid: [
      ('why', 'Podría causarte una lesión en la cadera.'),
      ('evidence', 'fault_always.incomplete_extension'),
    ],
  ),
  'lateral_raise': (
    valid: [
      [
        (
          'fault_always.bent_elbows',
          'Los codos quedaron arriba en {hasta} en {reps}.',
          'Quizás doblás los brazos para que el peso se sienta menos.',
          'Usá menos carga y mantené los codos apenas flexionados.',
        ),
      ],
      [
        (
          'fault_grows.raise_height',
          'Los brazos llegaron arriba a {desde} al principio y a {hasta} en {reps}.',
          'Puede que el envión del final los lleve más alto.',
          'Frená cuando las manos lleguen a la altura de los hombros.',
        ),
      ],
    ],
    invalid: [
      ('observation', 'En la cuarta repetición los brazos subieron a {hasta}.'),
      ('evidence', 'side_shorter'),
    ],
  ),
  'triceps_pushdown': (
    valid: [
      [
        (
          'fault_always.incomplete_extension',
          'El codo llegó abajo a {hasta} en {reps}.',
          'La carga puede ser alta para estirar del todo.',
          'Bajá la carga y estirá el brazo hasta el final del empuje.',
        ),
      ],
      [
        (
          'deviation_grows',
          'El brazo se desplazó de {desde} a {hasta} en {reps}.',
          'Podría acumularse cansancio hacia el final.',
          'Pegá el codo al costado y movelo solo desde ahí.',
        ),
      ],
    ],
    invalid: [
      ('suggestion', 'Si hay tendinitis, cambiá de agarre.'),
      ('evidence', 'fault_grows.torso_swing'),
    ],
  ),
  'crunch': (
    valid: [
      [
        (
          'fault_always.hip_lift',
          'La cadera se movió un {hasta} en {reps}.',
          'Puede que te impulses con las piernas para subir.',
          'Dejá la cadera apoyada y subí solo los hombros.',
        ),
      ],
      [
        (
          'deviation_grows',
          'El recorrido del torso fue de {desde} y pasó a {hasta} en {reps}.',
          'Podría acumularse cansancio hacia el final.',
          'Soltá el aire al subir y buscá la misma altura cada vez.',
        ),
        (
          'range_shorter',
          'El recorrido se acortó de {desde} a {hasta}.',
          'Podría acumularse cansancio hacia el final.',
          'Hacé una pausa arriba en lugar de apurar el final.',
        ),
      ],
    ],
    invalid: [
      ('observation', 'La cadera se movió un 24 % del largo del torso.'),
      ('why', 'Puede venir de un dolor en el cuello.'),
    ],
  ),
  'leg_raise': (
    valid: [
      [
        (
          'fault_always.short_raise',
          'La cadera llegó arriba a {hasta} en {reps}.',
          'Quizás la palanca de las piernas extendidas es mucha todavía.',
          'Subí más lento y llevá los pies un poco más arriba.',
        ),
      ],
      [
        (
          'fault_grows.bent_knees',
          'La rodilla quedó arriba en {desde} al principio y en {hasta} en {reps}.',
          'Doblar las rodillas puede ser una forma de aliviar el esfuerzo.',
          'Mantené las piernas estiradas y cortá la serie si no podés.',
        ),
      ],
    ],
    invalid: [
      ('suggestion', 'Levantá primero la pierna izquierda.'),
      ('evidence', 'fault_always.rushed'),
    ],
  ),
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
  test('64 simulated responses over the 16 demos', () {
    expect(answers.keys, unorderedEquals(exercises));
    var accepted = 0, rejected = 0;
    final filled = <String>[];
    for (final MapEntry(key: exercise, value: sim) in answers.entries) {
      final request = demo(exercise);
      for (final points in sim.valid) {
        final found = parseCoach(
          request,
          200,
          body([for (final p in points) point(p)]),
        );
        expect(found, hasLength(points.length), reason: exercise);
        for (final p in found) {
          filled.add('${p.observation} ${p.why} ${p.suggestion}');
        }
        accepted++;
      }
      for (final (key, text) in sim.invalid) {
        final response = body([
          {...point(sim.valid.first.first), key: text},
        ]);
        expect(
          () => parseCoach(request, 200, response),
          throwsA(isA<Failure>()),
          reason: '$exercise $response',
        );
        rejected++;
      }
    }
    expect((accepted, rejected), (32, 32));
    expect(filled, everyElement(isNot(contains('{'))));
    expect(
      filled,
      contains(
        startsWith('La cadera se movió un 24 % del largo del torso en '),
      ),
    );
  });
}
