typedef Json = Map<String, dynamic>;

class Failure implements Exception {
  final String message;
  const Failure(this.message);
}

class Rep {
  final int number, time;
  final double? score;
  final String? error, cue;
  final double? excess;
  const Rep(
    this.number,
    this.time,
    this.score,
    this.error,
    this.cue,
    this.excess,
  );
}

class Report {
  final String? exercise;
  final String? message;
  final double? score;
  final List<Rep> reps;
  final Json raw;
  Report._(this.exercise, this.message, this.score, this.reps, this.raw);

  factory Report.parse(Json data) {
    const invalid = FormatException('Invalid analysis report');
    if (data['schema'] != 2 || data['reps'] is! List) throw invalid;
    final reps = data['reps'] as List;
    final exercise = data['exercise'];
    if (exercise == null) {
      if (reps.isNotEmpty ||
          data['feedback'] != null ||
          !const {
            'unknown',
            'ambiguous',
            'unsupported_view',
            'no_pose',
          }.contains(data['status'])) {
        throw invalid;
      }
      return Report._(null, data['message'] as String?, null, [], data);
    }
    const metrics = {
      'curl_side': 'upper_arm_drift',
      'squat_side': 'short_squat',
      'shoulder_press_front': 'uneven_extension',
    };
    final metric = metrics[exercise];
    final feedback = data['feedback'];
    if (metric == null ||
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

    final items = <Rep>[];
    for (var i = 0; i < reps.length; i++) {
      final r = reps[i], m = measurements[i];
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
      items.add(
        Rep(
          i + 1,
          r['turn_ms'],
          score(m['score']),
          f?['error_id'],
          f?['cue'],
          (f?['excess_deg'] as num?)?.toDouble(),
        ),
      );
    }
    return Report._(exercise, null, score(feedback['score']), items, data);
  }
}

abstract interface class Analyzer {
  Future<Report> analyze(String path, void Function(String) progress);
}
