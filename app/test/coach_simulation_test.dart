import 'package:flutter_test/flutter_test.dart';
import 'package:zagreus/coach.dart';
import 'package:zagreus/session.dart';

import 'capture_test.dart' show sample;

// A test-only model of a possible service. Local advice is never metered.
class _Trial {
  final deliveries = <String, List<Rep>>{};
  final int limit;
  _Trial(this.limit);

  List<Rep> deliver(String setId, Report report, Json? response) {
    final prior = deliveries[setId];
    if (prior != null) return prior;
    if (deliveries.length >= limit ||
        response == null ||
        observations(report).isEmpty) {
      return localAdvice(report);
    }
    try {
      return deliveries[setId] = validateAdvice(report, response);
    } on FormatException {
      return localAdvice(report);
    }
  }
}

void main() {
  test('only verified deliveries use the simulated trial, once per set', () {
    final trial = _Trial(2);
    final report = Report.parse(sample());
    final valid = {
      'recommendations': [
        {'rep_id': 1, 'error_id': 'upper_arm_drift'},
      ],
    };
    final rejected = {
      'recommendations': [
        {'rep_id': 2, 'error_id': 'invented'},
      ],
    };
    final unknown = Report.parse({
      'schema': 2,
      'exercise': null,
      'status': 'unknown',
      'reps': [],
    });
    expect(trial.deliver('unknown', unknown, valid), isEmpty);
    for (final response in [null, rejected]) {
      expect(trial.deliver('first', report, response), localAdvice(report));
    }
    expect(trial.deliveries, isEmpty);
    final first = trial.deliver('first', report, valid);
    expect(first, localAdvice(report));
    expect(trial.deliver('first', report, valid), same(first));
    expect(trial.deliveries.length, 1);
    trial.deliver('second', report, valid);
    expect(trial.deliver('third', report, valid), localAdvice(report));
    expect(trial.deliveries.keys, ['first', 'second']);
  });
}
