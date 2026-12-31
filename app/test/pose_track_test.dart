import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zagreus/pose_track.dart';

void main() {
  final visible = List.generate(22, (i) => i == 2 ? null : [0.25, 0.75]);
  PoseTrack track(int w, int h) => PoseTrack.parse({
    'width': w,
    'height': h,
    'max_gap_ms': 300,
    'samples': [
      [0, visible],
      [72, null],
      [211, visible],
      [
        970,
        List.filled(22, [0.75, 0.25]),
      ],
    ],
  });
  for (final (w, h, screen, expected) in [
    (720, 1280, const Size(360, 640), const Rect.fromLTWH(0, 0, 360, 640)),
    (1280, 720, const Size(640, 360), const Rect.fromLTWH(0, 0, 640, 360)),
    (720, 1280, const Size(640, 640), const Rect.fromLTWH(140, 0, 360, 640)),
    (1280, 720, const Size(640, 640), const Rect.fromLTWH(0, 140, 640, 360)),
    (480, 480, const Size(320, 640), const Rect.fromLTWH(0, 160, 320, 320)),
  ]) {
    test('$w x $h in $screen preserves decoded aspect and follows seeks', () {
      final data = track(w, h);
      final box = data.bounds(screen);
      expect(box, expected);
      expect(data.project(Offset.zero, box), expected.topLeft);
      expect(data.project(const Offset(1, 1), box), expected.bottomRight);
      expect(data.at(0)![2], isNull);
      expect(data.at(70), isNull);
      expect(data.at(211)!.first, const Offset(0.25, 0.75));
      expect(data.at(600), isNull);
      expect(data.at(960)!.first, const Offset(0.75, 0.25));
      expect(data.at(1300), isNull);
      expect(data.at(1)!.first, const Offset(0.25, 0.75));
    });
  }
  test('tie, exact tolerance and gaps around irregular video samples', () {
    final data = PoseTrack.parse({
      'width': 1080,
      'height': 1920,
      'max_gap_ms': 300,
      'samples': [
        for (final t in [100, 220, 591])
          [
            t,
            List.filled(22, [t / 1000, 0.75]),
          ],
      ],
    });
    expect(
      [
        for (final ms in [0, 160, 161, 371, 440, 441, 740, 742])
          (data.at(ms)?.first?.dx ?? -1) * 1000,
      ],
      [100, 100, 220, -1000, -1000, 591, 591, -1000],
    );
    final box = data.bounds(const Size(400, 320));
    expect(box, const Rect.fromLTWH(110, 0, 180, 320));
    expect(data.project(const Offset(.25, .75), box), const Offset(155, 240));
    expect(data.project(const Offset(1, 1), box), const Offset(290, 320));
  });
  test('trail follows one joint and breaks on lost points and long gaps', () {
    List<List<double>?> body(double x, {bool lost = false}) => List.generate(
      22,
      (i) => i == 4 && lost
          ? null
          : i == 5
          ? [1 - x, .5]
          : [x, .5],
    );
    final data = PoseTrack.parse({
      'width': 100,
      'height': 100,
      'max_gap_ms': 300,
      'samples': [
        [0, body(.0)],
        [100, body(.1)],
        [200, body(.2)],
        [300, body(.3)],
        [400, body(.4, lost: true)],
        [500, body(.5)],
        [600, body(.6)],
        [1000, body(.7)],
        [1100, body(.8)],
        [1200, null],
        [1300, body(.9)],
      ],
    });
    List<(bool, List<double>)> xs(int joint, int from, int turn, int to) => [
      for (final (up, points) in data.trail(joint, from, turn, to))
        (up, [for (final p in points) (p.dx * 10).roundToDouble()]),
    ];
    void expectRuns(List<(bool, List<double>)> runs, List<String> expected) =>
        expect([for (final (up, x) in runs) '$up $x'], expected);
    expectRuns(xs(4, 0, 200, 1300), [
      'false [0.0, 1.0, 2.0]',
      'true [2.0, 3.0]',
      'true [5.0, 6.0]',
      'true [7.0, 8.0]',
    ]);
    // Seeking back shortens the path; nothing is remembered.
    expectRuns(xs(4, 0, 200, 150), ['false [0.0, 1.0]']);
    expect(xs(4, 0, 200, 0), isEmpty);
    // Samples before the rep start are left out.
    expectRuns(xs(4, 100, 200, 300), ['false [1.0, 2.0]', 'true [2.0, 3.0]']);
    // The other wrist has no lost point at 400.
    expectRuns(xs(5, 300, 200, 600), ['true [7.0, 6.0, 5.0, 4.0]']);
  });
  test('reject out-of-order timestamps', () {
    expect(
      () => PoseTrack.parse({
        'width': 1,
        'height': 1,
        'max_gap_ms': 10,
        'samples': [
          [2, null],
          [1, null],
        ],
      }),
      throwsFormatException,
    );
  });
}
