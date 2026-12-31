import 'coaching.dart';
import 'session.dart';
import 'workout.dart';

List<Rep> localAdvice(Report report) {
  final flags = report.reps.where((r) => r.error != null).toList();
  flags.sort((a, b) => b.excess!.compareTo(a.excess!));
  return flags;
}

class CoachPoint {
  final Pattern pattern;
  final String observation, why, suggestion;
  const CoachPoint(this.pattern, this.observation, this.why, this.suggestion);
}

/// Everything that leaves the phone. [change] is comparePrevious's result.
Json coachRequest(
  Report report, {
  Goal? goal,
  Load? load,
  Entry? previous,
  Pattern? change,
  required bool shareHistory,
}) {
  final coaching = report.coaching;
  if (coaching == null || coaching.patterns.isEmpty) {
    throw const Failure(
      'Esta serie no tiene datos suficientes para el coach. El informe local sigue acá.',
    );
  }
  Json? weight(Load? value) =>
      value == null ? null : {'kg': value.kg, 'per_side': value.perSide};
  return {
    'exercise': report.exercise,
    'goal': goal?.name,
    'reps': [for (final r in coaching.reps) r.toJson()],
    'patterns': [
      for (final p in [...coaching.patterns, if (shareHistory) ?change])
        {
          'id': p.id,
          'reps': p.reps,
          'side': p.side,
          'from': p.from,
          'to': p.to,
          'unit': p.unit,
        },
    ],
    if (shareHistory) ...{
      'load': ?weight(load),
      'previous_load': ?weight(previous?.load),
    },
  };
}

/// "4", "4 y 5", "4, 5 y 6".
String formatReps(List<int> reps) => reps.length < 2
    ? reps.join()
    : '${reps.sublist(0, reps.length - 1).join(', ')} y ${reps.last}';

/// [unit] as in a pattern: "0,8 s" for "ms", "18°" or "18,5°" for "deg".
String formatAmount(num value, String unit) {
  final ms = unit == 'ms';
  final text = (ms ? value / 1000 : value)
      .toStringAsFixed(1)
      .replaceAll('.', ',');
  if (ms) return '$text s';
  return '${text.endsWith(',0') ? text.substring(0, text.length - 2) : text}°';
}

String formatSide(String side) => side == 'left' ? 'izquierdo' : 'derecho';

final _mark = RegExp(r'\{(lado|reps|desde|hasta)\}');
const _count =
    'dos|tres|cuatro|cinco|seis|siete|ocho|nueve|diez|once|doce|trece|catorce|'
    r'quince|dieci\w+|veint\w+|treinta|cuarenta|cincuenta|sesenta|setenta|'
    r'ochenta|noventa|cien\w*|medio|media';
// Matched against lowercase text without accents.
final _banned = [
  // Sides only come from {lado}.
  RegExp('izquierd|derech'),
  // Medical terms; "medicion" is not one.
  RegExp('lesi|dolor|diagn|tratamiento|medic(?!ion)'),
  // Spelled quantities. "una repeticion" is normal prose.
  RegExp(
    '\\b(?:$_count)\\s+(?:(?:primer|ultim)[oa]s\\s+)?'
    r'(?:grados?|(?:mili)?segundos?|kilos?|kg|reps?|repeticion(?:es)?)\b',
  ),
  RegExp(r'\bun\s+(?:grado|segundo|kilo)\b'),
  RegExp(
    r'\b(?:primera?|segunda|tercera?|cuarta|quinta|sexta|septima|octava|novena|decima)'
    r'\s+(?:rep|repeticion)\b',
  ),
  // No claim that the technique is right.
  RegExp(
    r'\btecnica\b(?:\W+\w+){0,3}?\W+(?:correcta|perfecta|impecable|buena)\b',
  ),
  RegExp(r'\b(?:correcta|perfecta|impecable|buena|excelente)\s+tecnica\b'),
];

String _plain(String text) {
  var out = text.toLowerCase().replaceAll(RegExp(r'[\u0300-\u036f]'), '');
  for (final (accented, letter) in [
    ('á', 'a'),
    ('é', 'e'),
    ('í', 'i'),
    ('ó', 'o'),
    ('ú', 'u'),
    ('ü', 'u'),
  ]) {
    out = out.replaceAll(accented, letter);
  }
  return out;
}

/// Accepts the whole response or nothing, and fills the placeholders with the
/// values of the request's pattern.
List<CoachPoint> validateCoach(Json request, Object? response) {
  const invalid = FormatException('Unverified recommendation');
  if (response is! Map || response.length != 1) throw invalid;
  final rows = response['points'];
  if (rows is! List || rows.isEmpty || rows.length > 3) throw invalid;
  final patterns = {for (final p in request['patterns'] as List) p['id']: p};
  return [
    for (final row in rows)
      () {
        const keys = ['evidence', 'observation', 'why', 'suggestion'];
        if (row is! Map ||
            row.length != keys.length ||
            !keys.every((k) => row[k] is String)) {
          throw invalid;
        }
        // Removing it also rejects a repeated evidence.
        final p = patterns.remove(row['evidence']);
        if (p == null) throw invalid;
        final reps = (p['reps'] as List).cast<int>();
        final String? side = p['side'];
        final num? from = p['from'], to = p['to'];
        final String unit = p['unit'];
        final values = {
          'lado': side == null ? null : formatSide(side),
          'reps': reps.isEmpty ? null : formatReps(reps),
          'desde': from == null ? null : formatAmount(from, unit),
          'hasta': to == null ? null : formatAmount(to, unit),
        };
        String fill(String key) {
          final String raw = row[key];
          final rest = raw.replaceAll(_mark, ' ');
          if (raw.trim().isEmpty ||
              raw.length > 220 ||
              rest.contains(RegExp(r'[{}]|\p{N}', unicode: true)) ||
              _banned.any(_plain(rest).contains)) {
            throw invalid;
          }
          return raw.trim().replaceAllMapped(
            _mark,
            (m) => values[m[1]] ?? (throw invalid),
          );
        }

        if (p['id'] != 'steady' && !_mark.hasMatch(row['observation'])) {
          throw invalid;
        }
        return CoachPoint(
          (
            id: p['id'],
            reps: reps,
            side: side,
            from: from?.toDouble(),
            to: to?.toDouble(),
            unit: unit,
          ),
          fill('observation'),
          fill('why'),
          fill('suggestion'),
        );
      }(),
  ];
}
