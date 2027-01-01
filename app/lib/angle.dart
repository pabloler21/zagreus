import 'dart:math';

import 'package:material_ui/material_ui.dart';

import 'coach.dart';
import 'pose_track.dart';
import 'session.dart';
import 'style.dart';

/// Where the moving end would be with the angle a-b-c at the limit: it turns
/// around b, keeping its length and its side of the other segment.
Offset limitPoint(String joint, Offset a, Offset b, Offset c, num limitDeg) {
  // The elbow is measured with the upper arm still; the rest, with c's segment.
  final (moving, fixed) = joint == 'elbow' ? (c, a) : (a, c);
  final f = fixed - b, m = moving - b;
  final side = f.dx * m.dy - f.dy * m.dx < 0 ? -1 : 1;
  final angle = f.direction + side * limitDeg * pi / 180;
  return b + Offset.fromDirection(angle, m.distance);
}

/// Whether a time is close enough to the turn to draw its angle.
bool turnShown(int ms, int turnMs) => (ms - turnMs).abs() <= 150;

// The left side's points in a, b, c order; the right one is each plus one.
const _points = {
  'elbow': [11, 13, 15],
  'knee': [23, 25, 27],
  'hip': [11, 23, 25],
  'armpit': [13, 11, 23],
};

/// Where the limit would have put a marked rep around its turn, and its angle
/// there.
class LimitAngle extends CustomPainter {
  final PoseTrack track;
  final int time;
  final Report report;
  const LimitAngle(this.track, this.time, this.report);

  @override
  void paint(Canvas canvas, Size size) {
    final joint = report.main?.joint, angle = report.main?.angle;
    final indices = _points[joint];
    if (angle == null || indices == null) return;
    final frame = track.nearest(time);
    if (frame == null) return;
    final (shown, body) = frame;
    final rep = report.reps
        .where(
          (r) => angle.values[r.number] != null && turnShown(shown, r.time),
        )
        .firstOrNull;
    if (body == null || rep == null) return;
    final box = track.bounds(size);
    final offset = report.raw['side'] == 'right' ? 1 : 0;
    final [a, b, c] = [
      for (final i in indices)
        switch (body[i + offset - 11]) {
          null => null,
          final p => track.project(p, box),
        },
    ];
    if (a == null || b == null || c == null) return;
    // In a leg raise the legs move, not the trunk: the limit turns c.
    final legs = report.exercise == 'leg_raise';
    final end = limitPoint(joint!, legs ? c : a, b, legs ? a : c, angle.limit);
    canvas.save();
    canvas.clipRect(box);
    stroke(canvas, [b, end], false);
    canvas.restore();

    /// Text on a scrim, kept inside the video.
    void tag(num value, Offset at, double fontSize) {
      final text = TextPainter(
        text: TextSpan(
          text: formatAmount(value, 'deg'),
          style: mono.copyWith(
            fontSize: fontSize,
            color: bone,
            fontWeight: FontWeight.w500,
            letterSpacing: 0,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final w = text.width + 12, h = text.height + 4;
      final left = max(box.left, min(at.dx, box.right - w));
      final top = max(box.top, min(at.dy - h / 2, box.bottom - h));
      canvas.drawRect(Rect.fromLTWH(left, top, w, h), Paint()..color = scrim);
      text.paint(canvas, Offset(left + 6, top + 2));
      text.dispose();
    }

    // Measured on this frame only: a few away it is already several degrees off.
    if (shown == rep.time) {
      tag(angle.values[rep.number]!, b + const Offset(12, 0), 20);
    }
    tag(angle.limit, end, 14);
  }

  @override
  bool shouldRepaint(LimitAngle old) =>
      old.track != track || old.time != time || old.report != report;
}
