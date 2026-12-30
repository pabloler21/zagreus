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
