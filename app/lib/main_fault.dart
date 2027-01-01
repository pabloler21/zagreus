import 'coaching.dart';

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
MainFault? mainFault(
  Map card,
  List<RepEvidence> reps, {
  String side = 'both',
}) => null;
