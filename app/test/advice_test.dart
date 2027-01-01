import 'package:flutter_test/flutter_test.dart';
import 'package:zagreus/coach.dart';
import 'package:zagreus/session.dart';
import 'package:zagreus/workout.dart';

import 'capture_test.dart' show sample;

void main() {
  test('local advice orders by excess and history stays minimal', () async {
    final history = History();
    for (var i = 0; i < 3; i++) {
      final data = sample();
      data['replay'] = {'private': true};
      final report = Report.parse(data);
      expect(localAdvice(report).single.number, 1);
      await history.save(Entry.fromReport(report));
    }
    final entries = await history.all();
    expect(entries.length, 3);
    expect(
      entries.first.toJson().keys,
      unorderedEquals(['id', 'date', 'exercise', 'reps', 'score']),
    );
    await history.clear();
    expect(await history.all(), isEmpty);
  });
}
