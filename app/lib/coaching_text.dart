import 'coach.dart';
import 'coaching.dart';
import 'session.dart';

typedef Finding = ({String title, String body});

const _unknown = (
  id: '',
  title: 'La medición quedó fuera de rango',
  trend: 'La medición cambió hacia el final',
  phrase: 'la medición fue de',
  cue: '',
  unit: '',
  twin: null,
);

const _shorter = 'El recorrido se acortó';

/// One sentence per pattern with its numbers, worded from the report's card.
/// [previous] is comparePrevious's result and goes last. A [flagged] set, or one
/// with any rep past any limit, skips "steady": it would contradict the marks.
List<Finding> localFeedback(
  Report report, {
  Pattern? previous,
  bool flagged = false,
}) {
  final coaching = report.coaching!;
  final marked = flagged || coaching.reps.any((r) => r.flags.isNotEmpty);
  // A card whose range fault grew already tells this.
  final shorter = report.faults.any(
    (f) =>
        f.trend == _shorter &&
        coaching.patterns.any(
          (p) =>
              p.id == 'fault_grows.${f.id}' ||
              p.id == 'deviation_grows' && f.id == report.faults.first.id,
        ),
  );
  final patterns = [
    for (final p in coaching.patterns)
      if ((!marked || p.id != 'steady') &&
          !(p.id == 'range_shorter' && shorter))
        p,
  ];
  // A fault's growth says more than "always": it goes first.
  for (final growth in patterns.where(_grows).toList()) {
    final id = growth.id == 'deviation_grows'
        ? report.faults.firstOrNull?.id
        : growth.id.substring(growth.id.indexOf('.') + 1);
    final always = patterns.indexWhere((p) => p.id == 'fault_always.$id');
    if (always >= 0 && always < patterns.indexOf(growth)) {
      patterns.remove(growth);
      patterns.insert(always, growth);
    }
  }
  // Each piece of advice is given once.
  final said = <String>{};
  String advice(Fault? f) =>
      f == null || f.cue.isEmpty || !said.add(f.cue) ? '' : ' ${f.cue}';
  return [
    for (final p in [...patterns, ?previous]) _sentence(report, p, advice),
  ];
}

bool _grows(Pattern p) =>
    p.id == 'deviation_grows' || p.id.startsWith('fault_grows.');

String _capital(String text) => text[0].toUpperCase() + text.substring(1);

Finding _sentence(Report report, Pattern p, String Function(Fault?) advice) {
  final from = p.from == null ? '' : formatAmount(p.from!, p.unit);
  final to = p.to == null ? '' : formatAmount(p.to!, p.unit);
  final reps = report.coaching!.reps;
  final inReps = reps.length > 1 && p.reps.length == reps.length
      ? 'En toda la serie'
      : 'En ${p.reps.length == 1 ? 'la rep' : 'las reps'} ${formatReps(p.reps)}';
  final mean = p.reps.length == 1 ? '' : ' en promedio';
  Finding say(String title, String body) => (title: title, body: body);
  // The advice of the fault this pattern stands in for.
  String twin() =>
      advice(report.faults.where((f) => f.twin == p.id).firstOrNull);

  final dot = p.id.indexOf('.');
  if (dot > 0 || p.id == 'deviation_grows') {
    final f =
        (dot < 0
            ? report.faults.firstOrNull
            : report.faults
                  .where((f) => f.id == p.id.substring(dot + 1))
                  .firstOrNull) ??
        _unknown;
    final told = '$inReps, ${f.phrase} $to$mean';
    return _grows(p)
        ? say(f.trend, '$told; al principio, $from.${advice(f)}')
        : say(f.title, '$told.${advice(f)}');
  }

  // What a phase is called in this exercise: Bajada, Vuelta, Tirón, Empuje.
  final key = p.id.contains('lifting') ? 'lifting' : 'lowering';
  final name = report.phases[key] ?? (key == 'lifting' ? 'Subida' : 'Bajada');
  final male = name == 'Tirón' || name == 'Empuje';
  final phase = '${male ? 'el' : 'la'} ${name.toLowerCase()}';
  final verb = switch (name) {
    'Bajada' => 'bajaste',
    'Subida' => 'subiste',
    _ => null,
  };
  Finding before(String what) =>
      say('Frente a la serie anterior', '$what promedió $to; antes, $from.');
  Finding tempo(String speed) => say(
    '${_capital(phase)} se hizo más $speed${male ? 'o' : 'a'}',
    verb == null
        ? '$inReps $phase duró $to$mean; al principio, $from.'
        : '$inReps $verb en $to$mean; al principio, en $from.',
  );
  final brief = verb == null
      ? '${_capital(phase)} duró $to de promedio.'
      : '${_capital(verb)} en $to de promedio.';

  switch (p.id) {
    case 'side_shorter':
      final left = p.side == 'left';
      final side = formatSide(p.side!);
      final other = formatSide(left ? 'right' : 'left');
      // Pushing, the short side stays more bent; pulling, less.
      var longer = 0.0;
      for (final n in p.reps) {
        final r = reps[n - 1];
        if (r.leftDeg != null && r.rightDeg != null) {
          longer += (r.leftDeg! - r.rightDeg!) * (left ? 1 : -1);
        }
      }
      final cue = twin();
      return report.joint == 'armpit'
          ? say(
              'El brazo $side subió menos',
              '$inReps subió unos $to menos que el $other.$cue',
            )
          : say(
              'El brazo $side quedó más corto',
              '$inReps terminó unos $to ${longer > 0 ? 'menos' : 'más'} flexionado que el $other.$cue',
            );
    case 'range_shorter':
      return say(
        _shorter,
        '$inReps fue de $to$mean; al principio, de $from. Probá repetir el mismo recorrido en cada rep.',
      );
    case 'torso_moves':
      return say(
        'El torso se balanceó',
        '$inReps el torso se movió $to$mean.${twin()}',
      );
    case 'lowering_brief':
      return say(
        '$name breve',
        '$brief Probá ${verb == null ? 'ir' : 'bajar'} más lento y compará cómo se siente.',
      );
    case 'lifting_brief':
      return say('$name breve', '$brief${twin()}');
    case 'lowering_faster' || 'lifting_faster':
      return tempo('rápid');
    case 'lowering_slower' || 'lifting_slower':
      return tempo('lent');
    case 'previous_side_gap':
      return before('La diferencia entre los brazos');
    case 'previous_deviation':
      return before(
        _capital(report.noun.isEmpty ? 'la medición' : report.noun),
      );
    case 'previous_range':
      return before('El recorrido');
    case 'previous_lowering':
      return before(_capital(phase));
    default:
      return say(
        'Serie pareja',
        'Las mediciones cambiaron poco entre el principio y el final.',
      );
  }
}
