import 'coach.dart';
import 'coaching.dart';
import 'measures.dart';

/// The fault a report opens with. Mirrors _main in server/report.py.
class MainFault {
  final String title, where, detail, cue;

  /// Marked reps, ascending, and the one furthest past the limit.
  final List<int> reps;
  final int worst;
  final bool pauseAtTurn;

  /// Joint of the measure: elbow, knee, hip, armpit or null.
  final String? joint;

  /// Only for a one-sided joint angle read at the turn, with one limit.
  final ({num limit, Map<int, double> values})? angle;

  const MainFault({
    required this.title,
    required this.where,
    required this.detail,
    required this.cue,
    required this.reps,
    required this.worst,
    required this.pauseAtTurn,
    this.joint,
    this.angle,
  });

  String get phrase => '$title $where'.trim();
}

/// The scored fault if it marked a rep, else the next one of the [card].
/// [side] is left, right or both.
MainFault? mainFault(Map card, List<RepEvidence> reps, {String side = 'both'}) {
  // A marked fault without its value cannot be told.
  Map<int, double> marked(Map fault) => {
    for (final r in reps)
      if (r.flags.contains(fault['id'])) r.repId: ?r.faults[fault['id']],
  };
  for (final Map fault in card['faults']) {
    final values = marked(fault);
    if (values.isEmpty) continue;
    final found = values.keys.toList()..sort();
    // The first of a tie.
    final worst = found.reduce(
      (a, b) => excess(values[b]!, fault) > excess(values[a]!, fault) ? b : a,
    );
    final String measure = fault['measure'], at = fault['at'];
    final flag = fault['flag'], limit = fault['limit'];
    String amount(num value) => formatAmount(value, unitOf(measure));
    final joint = const {'elbow', 'knee', 'hip', 'armpit'}.contains(measure)
        ? measure
        : null;
    return MainFault(
      title: fault['title'],
      where: _where(found, reps.length),
      detail:
          'En la rep ${_two(worst)}, ${fault['phrase']} '
          '${amount(values[worst]!)}. El límite '
          '${flag == 'outside' ? 'va de ${amount(limit[0])} a ${amount(limit[1])}' : 'es ${amount(limit)}'}.',
      cue: fault['cue'],
      reps: found,
      worst: worst,
      pauseAtTurn: at == 'turn' || at == 'change',
      joint: joint,
      angle:
          joint != null && at == 'turn' && side != 'both' && flag != 'outside'
          ? (limit: limit as num, values: values)
          : null,
    );
  }
  return null;
}

String _two(int n) => '$n'.padLeft(2, '0');

String _where(List<int> found, int total) {
  final n = found.length;
  if (total == 1) return '';
  if (n == total) return 'en toda la serie';
  if (n == 1) return 'en la rep ${_two(found.first)}';
  final last = const {2: 'dos', 3: 'tres', 4: 'cuatro', 5: 'cinco'}[n];
  // Ascending and distinct: the last n are those starting at total - n + 1.
  if (last != null && found.first == total - n + 1) {
    return 'en las últimas $last';
  }
  return 'en $n de $total reps';
}
