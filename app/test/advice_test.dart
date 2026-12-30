import 'package:flutter_test/flutter_test.dart';
import 'package:zagreus/session.dart';
import 'package:zagreus/coach.dart';
import 'package:zagreus/history.dart';

import 'capture_test.dart' show sample;

void main() {
  test(
    '20 simulated sessions cite only measured errors and keep history minimal',
    () async {
      final history = History();
      for (var i = 0; i < 20; i++) {
        final data = sample();
        final error = [
          'upper_arm_drift',
          'uneven_extension',
          'short_squat',
        ][i % 3];
        data['exercise'] = [
          'curl_side',
          'shoulder_press_front',
          'squat_side',
        ][i % 3];
        final m = data['feedback']['reps'][0];
        m['metric'] = error;
        m['flags'][0]['error_id'] = error;
        m['flags'][0]['excess_deg'] = i + 1;
        data['replay'] = {'private': true};
        final report = Report.parse(data);
        final ref = {'rep_id': 1, 'error_id': error};
        expect(
          validateAdvice(report, {
            'recommendations': [ref],
          }),
          localAdvice(report),
        );
        for (final rows in [
          [],
          [ref, ref],
          [
            {...ref, 'rep_id': 2},
          ],
          [
            {...ref, 'error_id': 'invented'},
          ],
          [
            {...ref, 'extra': 'text'},
          ],
        ]) {
          expect(
            () => validateAdvice(report, {'recommendations': rows}),
            throwsFormatException,
          );
        }
        expect(
          observations(report).single.keys,
          unorderedEquals(['rep_id', 'error_id', 'excess_deg']),
        );
        await history.save(Entry.fromReport(report));
      }
      final entries = await history.all();
      expect(entries.length, 20);
      expect(
        entries.first.toJson().keys,
        unorderedEquals(['id', 'date', 'exercise', 'reps', 'score']),
      );
      await history.clear();
      expect(await history.all(), isEmpty);
    },
  );
}
