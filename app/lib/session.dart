import 'coaching.dart';
import 'main_fault.dart';

typedef Json = Map<String, dynamic>;

/// One measured error of the card, as the UI words it.
typedef Fault = ({
  String id,
  String title,
  String trend,
  String phrase,
  String cue,
  String unit,

  /// The older pattern that tells the same story, such as `side_shorter`.
  String? twin,
});

class Failure implements Exception {
  final String message;
  const Failure(this.message);
}

class Rep {
  final int number, time;
  final double? score;
  final String? error, cue;
  final double? excess;

  /// Full interval and evidence; elbowRom only for the lying presses.
  final int? start, end;
  final double? value, elbowRom;
  const Rep(
    this.number,
    this.time,
    this.score,
    this.error,
    this.cue,
    this.excess, {
    this.start,
    this.end,
    this.value,
    this.elbowRom,
  });
}

class Report {
  final String? exercise;
  final String? message;
  final double? score;
  final List<Rep> reps;
  final Json raw;
  final Coaching? coaching;

  /// What the report opens with, null when no rep passed a limit.
  final MainFault? main;

  /// Compatible exercises of an ambiguous set, most reps first.
  final List<String> candidates;

  /// From the card of a recognised set, empty without one. [noun] names the
  /// first fault's value and [joint] is the one the reps are counted on.
  final List<Fault> faults;
  final String noun, joint, family;
  final Map<String, String> phases;
  Report._(
    this.exercise,
    this.message,
    this.score,
    this.reps,
    this.raw, {
    this.coaching,
    this.main,
    this.candidates = const [],
    this.faults = const [],
    this.noun = '',
    this.joint = '',
    this.family = '',
    this.phases = const {},
  });

  /// This unrecognised report, naming what else the set fits.
  Report withCandidates(List<String> others) =>
      Report._(null, message, null, [], raw, candidates: others);

  factory Report.parse(Json data, {MainFault? main}) {
    const invalid = FormatException('Invalid analysis report');
    if (data['schema'] != 2 || data['reps'] is! List) throw invalid;
    final reps = data['reps'] as List;
    final exercise = data['exercise'];
    if (exercise == null) {
      if (reps.isNotEmpty ||
          data['feedback'] != null ||
          data['coaching'] != null ||
          !const {
            'unknown',
            'ambiguous',
            'unsupported_view',
            'no_pose',
          }.contains(data['status'])) {
        throw invalid;
      }
      final candidates = data['candidates'] ?? const [];
      if (candidates is! List ||
          candidates.any((c) => c is! String) ||
          candidates.toSet().length != candidates.length ||
          candidates.isNotEmpty &&
              (data['status'] != 'ambiguous' || candidates.length < 2)) {
        throw invalid;
      }
      return Report._(
        null,
        data['message'] as String?,
        null,
        [],
        data,
        candidates: candidates.cast<String>(),
      );
    }
    String text(dynamic v) => v is String && v.isNotEmpty ? v : throw invalid;
    final card = data['card'];
    final faults = <Fault>[];
    var noun = '', joint = '', family = '', direction = '';
    var phases = const <String, String>{};
    if (card != null) {
      if (card is! Json || card['faults'] is! List || card['phases'] is! Map) {
        throw invalid;
      }
      for (final f in card['faults']) {
        if (f is! Map ||
            !const {'deg', 'ms', 'ratio'}.contains(f['unit']) ||
            f['twin'] is! String?) {
          throw invalid;
        }
        faults.add((
          id: text(f['id']),
          title: text(f['title']),
          trend: text(f['trend']),
          phrase: text(f['phrase']),
          cue: text(f['cue']),
          unit: f['unit'],
          twin: f['twin'],
        ));
      }
      noun = text(card['noun']);
      joint = text(card['joint']);
      family = text(card['family']);
      direction = text(card['flag']);
      phases = {
        for (final key in ['lifting', 'lowering'])
          key: text(card['phases'][key]),
      };
      if (faults.length != 3 ||
          faults.map((f) => f.id).toSet().length != 3 ||
          !const {'above', 'below'}.contains(direction)) {
        throw invalid;
      }
    }
    final feedback = data['feedback'];
    if (exercise is! String ||
        data['candidates'] != null ||
        data['status'] != 'recognized' ||
        reps.isEmpty ||
        feedback is! Json ||
        feedback['experimental'] != true) {
      throw invalid;
    }
    final measurements = feedback['reps'];
    if (measurements is! List || measurements.length != reps.length) {
      throw invalid;
    }
    double? score(dynamic v) {
      if (v == null) return null;
      if (v is! num || !v.isFinite || v < 0 || v > 10) throw invalid;
      return v.toDouble();
    }

    final evidence = card != null;
    if (evidence &&
        !{
          'left',
          'right',
          if (family != 'lying_press') 'both',
        }.contains(data['side'])) {
      throw invalid;
    }
    bool degrees(dynamic v) => v == null || v is num && v >= 0 && v <= 360;
    // Without a card every rep still has to name the same metric.
    String? metric = faults.firstOrNull?.id;
    var previousEnd = 0;
    final items = <Rep>[];
    for (var i = 0; i < reps.length; i++) {
      final r = reps[i], m = measurements[i];
      metric ??= text(m['metric']);
      if (r['n'] != i + 1 ||
          m['rep_id'] != i + 1 ||
          m['metric'] != metric ||
          r['turn_ms'] is! int ||
          m['t_ms'] != r['turn_ms']) {
        throw invalid;
      }
      final flags = m['flags'] as List;
      if (flags.length > 1) throw invalid;
      final f = flags.firstOrNull;
      if (f != null &&
          (f['error_id'] != metric ||
              f['cue'] is! String ||
              f['excess_deg'] is! num ||
              f['excess_deg'] <= 0 ||
              m['score'] == null)) {
        throw invalid;
      }
      if (evidence) {
        final start = r['start_ms'], turn = r['turn_ms'], end = r['end_ms'];
        final value = m['value_deg'], limit = m['threshold_deg'];
        final past = value is num && limit is num
            ? (direction == 'above' ? value - limit : limit - value)
            : null;
        if (start is! int ||
            end is! int ||
            start < previousEnd ||
            start >= turn ||
            turn >= end ||
            !degrees(value) ||
            !degrees(m['elbow_rom_deg']) ||
            limit is! num ||
            !limit.isFinite ||
            (m['score'] == null) != (value == null) ||
            (f != null) != (past != null && past > 0) ||
            f != null && !((f['excess_deg'] - past!).abs() <= 0.06)) {
          throw invalid;
        }
        previousEnd = end;
      }
      items.add(
        Rep(
          i + 1,
          r['turn_ms'],
          score(m['score']),
          f?['error_id'],
          f?['cue'],
          (f?['excess_deg'] as num?)?.toDouble(),
          start: r['start_ms'] as int?,
          end: r['end_ms'] as int?,
          value: (m['value_deg'] as num?)?.toDouble(),
          elbowRom: (m['elbow_rom_deg'] as num?)?.toDouble(),
        ),
      );
    }
    final assessed = items.where((r) => r.score != null).length;
    if (evidence &&
        (feedback['assessed'] != assessed ||
            feedback['total'] != items.length ||
            (feedback['score'] == null) != (assessed == 0))) {
      throw invalid;
    }
    Coaching? coaching;
    final described = data['coaching'];
    if (described != null) {
      if (described is! Json) throw invalid;
      coaching = Coaching.parse(described);
      if (coaching.reps.length != items.length) throw invalid;
      // Version 2 must talk about the faults of this card.
      if (evidence && coaching.version == 2) {
        final ids = [for (final f in faults) f.id];
        if (coaching.reps.any(
              (r) => r.faults.keys.join('\n') != ids.join('\n'),
            ) ||
            coaching.patterns.any((p) {
              final dot = p.id.indexOf('.');
              return dot > 0 &&
                  faults
                          .firstWhere((f) => f.id == p.id.substring(dot + 1))
                          .unit !=
                      p.unit;
            })) {
          throw invalid;
        }
      }
    }
    return Report._(
      exercise,
      null,
      score(feedback['score']),
      items,
      data,
      coaching: coaching,
      main: main,
      faults: faults,
      noun: noun,
      joint: joint,
      family: family,
      phases: phases,
    );
  }
}

abstract interface class Analyzer {
  Future<Report> analyze(
    String path,
    void Function(String) progress, {
    String? exercise,
  });

  /// Evaluates the last analysed set again as [exercise], without the video.
  Future<Report> choose(String exercise);
}
