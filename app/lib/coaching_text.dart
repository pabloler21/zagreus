import 'coach.dart';
import 'coaching.dart';

/// One sentence per pattern with its numbers, computed on the phone.
/// [previous] is comparePrevious's result and goes last. A [flagged] set skips
/// "steady", which would contradict its cards.
List<({String title, String body})> localFeedback(
  String exercise,
  Coaching coaching, {
  Pattern? previous,
  bool flagged = false,
}) {
  final patterns = [
    for (final p in coaching.patterns)
      if (!flagged || p.id != 'steady') p,
  ];
  // These two say nearly the same, so the deviation goes after the others.
  final twin = switch (exercise) {
    'squat_side' => 'range_shorter',
    'shoulder_press_front' => 'side_shorter',
    _ => null,
  };
  final grows = patterns.indexWhere((p) => p.id == 'deviation_grows');
  if (grows >= 0 && patterns.any((p) => p.id == twin)) {
    patterns.add(patterns.removeAt(grows));
  }
  return [
    for (final p in [...patterns, ?previous])
      _sentence(exercise, p, coaching.reps.length),
  ];
}

({String title, String body}) _sentence(String exercise, Pattern p, int total) {
  final from = p.from == null ? '' : formatAmount(p.from!, p.unit);
  final to = p.to == null ? '' : formatAmount(p.to!, p.unit);
  final inReps = total > 1 && p.reps.length == total
      ? 'En toda la serie'
      : 'En ${p.reps.length == 1 ? 'la rep' : 'las reps'} ${formatReps(p.reps)}';
  final mean = p.reps.length == 1 ? '' : ' en promedio';
  // What deviation_deg measures depends on the exercise.
  final deviation = switch (exercise) {
    'curl_side' => 'El desplazamiento del brazo',
    'shoulder_press_front' => 'La diferencia entre los brazos',
    'squat_side' => 'El ángulo de la rodilla abajo',
    _ => 'El cambio de la muñeca al volver arriba',
  };
  ({String title, String body}) say(String title, String body) =>
      (title: title, body: body);
  ({String title, String body}) before(String what) =>
      say('Frente a la serie anterior', '$what promedió $to; antes, $from.');
  ({String title, String body}) tempo(String title, String verb) =>
      say(title, '$inReps $verb en $to$mean; al principio, en $from.');
  return switch (p.id) {
    'side_shorter' => say(
      'El brazo ${formatSide(p.side!)} quedó más corto',
      '$inReps terminó unos $to más flexionado que el ${formatSide(p.side == 'left' ? 'right' : 'left')}.',
    ),
    'deviation_grows' => switch (exercise) {
      'curl_side' => say(
        'El brazo se movió más hacia el final',
        '$inReps se desplazó $to$mean; al principio, $from. Probá dejar el codo pegado al torso.',
      ),
      'shoulder_press_front' => say(
        'La diferencia entre brazos creció',
        '$inReps fue de $to$mean; al principio, de $from. Probá subir los dos brazos a la vez.',
      ),
      'squat_side' => say(
        'La sentadilla quedó menos profunda',
        '$inReps la rodilla llegó abajo a $to$mean; al principio, a $from. Probá bajar hasta la misma altura en cada rep.',
      ),
      _ => say(
        'La muñeca terminó más corrida hacia el final',
        '$inReps cambió $to$mean al volver arriba; al principio, $from. Probá terminar cada rep donde la empezaste.',
      ),
    },
    'range_shorter' => say(
      'El recorrido se acortó',
      '$inReps fue de $to$mean; al principio, de $from. Probá repetir el mismo recorrido en cada rep.',
    ),
    'torso_moves' => say(
      'El torso se balanceó',
      '$inReps el torso se movió $to$mean. Probá apoyar la espalda en la pared.',
    ),
    'lowering_brief' => say(
      'Bajada breve',
      'Bajaste en $to de promedio. Probá bajar más lento y compará cómo se siente.',
    ),
    'lifting_brief' => say('Subida breve', 'Subiste en $to de promedio.'),
    'lowering_faster' => tempo('La bajada se hizo más rápida', 'bajaste'),
    'lowering_slower' => tempo('La bajada se hizo más lenta', 'bajaste'),
    'lifting_faster' => tempo('La subida se hizo más rápida', 'subiste'),
    'lifting_slower' => tempo('La subida se hizo más lenta', 'subiste'),
    'previous_side_gap' => before('La diferencia entre los brazos'),
    'previous_deviation' => before(deviation),
    'previous_range' => before('El recorrido'),
    'previous_lowering' => before('La bajada'),
    _ => say(
      'Serie pareja',
      'Las mediciones cambiaron poco entre el principio y el final.',
    ),
  };
}
