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
  final patterns = [...coaching.patterns, if (shareHistory) ?change];
  return {
    'exercise': report.exercise,
    'goal': goal?.name,
    // The model copies them as written, in the middle of a sentence.
    'phases': report.phases.map((k, v) => MapEntry(k, v.toLowerCase())),
    'faults': _named(report, coaching, patterns),
    'reps': [for (final r in coaching.reps) r.toJson()],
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
    if (shareHistory) ...{
      'load': ?weight(load),
      'previous_load': ?weight(previous?.load),
    },
  };
}

/// The card faults the patterns talk about. One that no rep took past its limit
/// is never worded as committed.
List<Json> _named(Report report, Coaching coaching, List<Pattern> patterns) {
  if (report.faults.isEmpty) return const [];
  final first = report.faults.first.id;
  final ids = <String>{}, growing = <String>{};
  for (final p in patterns) {
    final dot = p.id.indexOf('.');
    if (dot > 0) ids.add(p.id.substring(dot + 1));
    if (p.id.startsWith('fault_grows.')) growing.add(p.id.substring(dot + 1));
    if (p.id == 'deviation_grows') growing.add(first);
    if (p.id == 'deviation_grows' || p.id == 'previous_deviation') {
      ids.add(first);
    }
    if (p.id == 'side_shorter' || p.id == 'previous_side_gap') {
      ids.addAll([
        for (final f in report.faults)
          if (f.twin == 'side_shorter') f.id,
      ]);
    }
  }
  return [
    for (final f in report.faults)
      if (ids.contains(f.id))
        {
          'id': f.id,
          'title': coaching.reps.any((r) => r.flags.contains(f.id))
              ? f.title
              : growing.contains(f.id)
              ? f.trend
              : f.phrase,
          'phrase': f.phrase,
        },
  ];
}

/// "4", "4 y 5", "4, 5 y 6".
String formatReps(List<int> reps) => reps.length < 2
    ? reps.join()
    : '${reps.sublist(0, reps.length - 1).join(', ')} y ${reps.last}';

/// One decimal with a comma, as in every measurement. Only the score uses a point.
String formatDecimal(num value) =>
    value.toStringAsFixed(1).replaceAll('.', ',');

/// [unit] as in a pattern: "0,8 s" for "ms", "18°" or "18,5°" for "deg" and,
/// for "ratio", "42 % del largo del torso".
String formatAmount(num value, String unit) {
  if (unit == 'ratio') return '${(value * 100).round()} % del largo del torso';
  final ms = unit == 'ms';
  final text = formatDecimal(ms ? value / 1000 : value);
  if (ms) return '$text s';
  return '${text.endsWith(',0') ? text.substring(0, text.length - 2) : text}°';
}

String formatSide(String side) => side == 'left' ? 'izquierdo' : 'derecho';

final _mark = RegExp(r'\{(lado|reps|desde|hasta)\}');
const _count =
    'cero|dos|tres|cuatro|cinco|seis|siete|ocho|nueve|diez|once|doce|trece|'
    r'catorce|quince|dieci\w+|veint\w+|treinta|cuarenta|cincuenta|sesenta|'
    r'setenta|ochenta|noventa|cien\w*|medio|media';
const _unit =
    r'(?:(?:grados?|(?:mili)?segundos?|kilos?|kg|(?:centi)?metros?|cm|libras?|'
    r'minutos?|veces|vez|por[\s-]+ciento|reps?|repeticion(?:es)?)\b|%)';
// A unit after a placeholder would relabel the number. Only reps may follow.
final _relabelled = RegExp(
  r'\{(?:lado|reps|desde|hasta)\}[\s\p{P}]*(?!rep)' + _unit,
  unicode: true,
);
// Matched against lowercase text without accents.
const _adjective = '(?:correcta|perfecta|impecable|buena|excelente|adecuada)';
const _form = '(?:tecnica|forma|ejecucion|postura)';
final _banned = [
  // Sides only come from {lado}.
  RegExp('izquierd|derech'),
  // Medical terms; "medicion" is not one.
  RegExp(
    'lesi|lastim|dolor|diagn|tratamiento|tendin|hernia|inflam|medic(?!ion)|'
    'molesti|contractur|kinesi|fisioterap|lumbar|riesgo|preven|proteg|desgarr|'
    'tiron(?:es)?\\s+muscular',
  ),
  // Spelled quantities. "una repeticion" is normal prose.
  RegExp('\\b(?:$_count)[\\s-]+(?:(?:primer|ultim)[oa]s[\\s-]+)?$_unit'),
  RegExp('\\bun[\\s-]+par[\\s-]+de[\\s-]+$_unit'),
  RegExp(r'\bun[\s-]+(?:grado|segundo|kilo)\b'),
  RegExp(
    r'\b(?:segunda|tercera?|cuarta|quinta|sexta|septima|octava|novena|decima)'
    r'[\s-]+(?:rep|repeticion)\b',
  ),
  // No claim that the technique or the execution is right.
  RegExp('\\b$_form\\s+$_adjective\\b|\\b$_adjective\\s+$_form\\b'),
  RegExp(r'\bperfect|\bhiciste\s+(?:\w+\s+){0,3}?bien\b|\bbien\s+hech'),
  RegExp(
    '\\b$_form\\b'
    r'(?:\s+\w+){0,3}?\s+'
    r'(?:es|fue|esta|estuvo|se\s+ve|se\s+vio|parece|muy|bastante)\s+'
    '(?:(?:muy|bastante)\\s+)?$_adjective\\b',
  ),
  RegExp(
    r'\bejecu\w+(?:\s+\w+){0,3}?\s+(?:correctamente|perfect(?:o|a|amente))\b',
  ),
];

// Invisible characters can split a banned word.
final _invisible = RegExp(r'(?!\n)[\p{Cc}\p{Cf}]', unicode: true);

String _plain(String text) {
  var out = text.toLowerCase().replaceAll(RegExp(r'\p{Mn}', unicode: true), '');
  for (final (accented, letter) in [
    ('[áàâä]', 'a'),
    ('[éèêë]', 'e'),
    ('[íìîï]', 'i'),
    ('[óòôö]', 'o'),
    ('[úùûü]', 'u'),
  ]) {
    out = out.replaceAll(RegExp(accented), letter);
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
          final String text = row[key];
          // The measured side written out is as good as its placeholder. The
          // other side stays banned.
          final raw = side == null
              ? text
              : text.replaceAll(RegExp('\\b${formatSide(side)}\\b'), '{lado}');
          final rest = raw.replaceAll(_mark, ' ');
          if (raw.trim().isEmpty ||
              raw.length > 220 ||
              rest.contains(RegExp(r'[{}]|\p{N}', unicode: true)) ||
              raw.contains(_invisible) ||
              _relabelled.hasMatch(_plain(raw)) ||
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
