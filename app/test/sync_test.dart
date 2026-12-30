import 'package:flutter_test/flutter_test.dart';
import 'package:zagreus/history.dart';
import 'package:zagreus/session.dart';
import 'package:zagreus/sync.dart';

void main() {
  test(
    'same timestamp separate IDs, repeated exchange and conflicts',
    () async {
      final one = Entry(DateTime.utc(2026), 'curl_side', 3, 8);
      final two = Entry(one.date, 'squat_side', 4, null);
      final added = await reconcile(
        [one],
        [one.toJson(), two.toJson(), two.toJson()],
      );
      expect(added.single.id, two.id);
      await expectLater(
        reconcile(
          [one],
          [
            {...one.toJson(), 'reps': 4},
          ],
        ),
        throwsA(isA<Failure>()),
      );
      await expectLater(
        reconcile([], [
          {...two.toJson(), 'video': 'private'},
        ]),
        throwsFormatException,
      );
      await expectLater(
        exchange(History(), Uri.parse('http://example.invalid/sync'), 'x' * 32),
        throwsA(isA<Failure>()),
      );
    },
  );
}
