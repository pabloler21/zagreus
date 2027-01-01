import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zagreus/angle.dart';
import 'package:zagreus/main_fault.dart';
import 'package:zagreus/pose_track.dart';
import 'package:zagreus/session.dart';

import 'capture_test.dart' show sample;

void near(Offset p, Offset q) =>
    expect((p - q).distance, lessThan(1e-9), reason: '$p != $q');

void main() {
  test('limit point turns the moving end around the vertex', () {
    const a = Offset(0, -10), b = Offset.zero, c = Offset(10, 0);
    near(limitPoint('knee', a, b, c, 90), a);
    near(limitPoint('knee', a, b, c, 180), const Offset(-10, 0));
    // The elbow keeps a and turns c.
    near(limitPoint('elbow', a, b, c, 90), c);
    near(limitPoint('elbow', a, b, c, 180), const Offset(0, 10));
    // Same length, same side of the fixed segment.
    near(limitPoint('hip', const Offset(0, 20), b, c, 90), const Offset(0, 20));
    // A straight limb has no side: one is picked.
    near(
      limitPoint('knee', const Offset(-10, 0), b, c, 90),
      const Offset(0, 10),
    );
  });

  test('the turn shows within 150 ms', () {
    expect(
      [
        for (final ms in [849, 850, 1000, 1150, 1151]) turnShown(ms, 1000),
      ],
      [false, true, true, true, false],
    );
  });

  // Shoulder, elbow and wrist of the left side make a right angle.
  List<List<double>?> body({bool hidden = false}) => List.generate(
    22,
    (i) => switch (i) {
      0 => [.5, .2],
      2 => [.5, .5],
      4 => hidden ? null : [.8, .5],
      _ => [.1, .1],
    },
  );
  final track = PoseTrack.parse({
    'width': 100,
    'height': 100,
    'max_gap_ms': 300,
    'samples': [
      [600, body()],
      [700, body()],
      [1400, body(hidden: true)],
    ],
  });
  Report report({int turn = 700}) => Report.parse(
    {
      ...sample(),
      'side': 'left',
      'reps': [
        {'n': 1, 'turn_ms': turn},
      ],
      'feedback': {
        ...sample()['feedback'] as Json,
        'reps': [
          {...(sample()['feedback'] as Json)['reps'][0] as Map, 't_ms': turn},
        ],
      },
    },
    main: const MainFault(
      title: 'El codo',
      where: '',
      detail: '',
      cue: '',
      reps: [1],
      worst: 1,
      pauseAtTurn: true,
      joint: 'elbow',
      angle: (limit: 70, values: {1: 92.5}),
    ),
  );

  Future<Finder> pump(WidgetTester t, int ms, Report data) async {
    await t.pumpWidget(
      Center(
        child: SizedBox.square(
          dimension: 200,
          child: CustomPaint(painter: LimitAngle(track, ms, data)),
        ),
      ),
    );
    return find.byType(CustomPaint);
  }

  testWidgets('the measured angle is drawn only on the turn frame', (t) async {
    // The limit's value and the measured one, then the limit's alone.
    expect(
      await pump(t, 700, report()),
      paintsExactlyCountTimes(#drawParagraph, 2),
    );
    expect(
      await pump(t, 600, report()),
      paintsExactlyCountTimes(#drawParagraph, 1),
    );
    expect(await pump(t, 700, report(turn: 900)), paintsNothing);
  });

  testWidgets('nothing is drawn with a hidden point', (t) async {
    expect(await pump(t, 1400, report(turn: 1400)), paintsNothing);
  });
}
