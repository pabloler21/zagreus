import 'dart:math';

import 'cycles.dart';
import 'measures.dart';
import 'rules.dart';

// Mirrors analysis/bench.py. [side] is the arm kept for the whole set
// (0 left, 1 right) and bodies are in pixels, null where not visible.

bool _complete(Body p, int side) =>
    jointAngle(p, 'elbow', side) != null && p[23 + side] != null;

/// Require a complete descent and ascent (motion) before testing the view.
(bool, bool) benchMatches(FrameMap frames, Cycle cycle, int side, Map cfg) {
  final (a, b, c) = cycle;
  final r = cfg['recognition'] as Map;
  final maxGap = cfg['signal']['max_gap_ms'];
  final shoulder = 11 + side, opposite = 12 - side, hip = 23 + side;
  final elbow = 13 + side, wrist = 15 + side;
  final window = [
    for (final e in frames.entries)
      if (e.key >= a && e.key <= c) e,
  ];
  // For counting only, a hidden high point can use nearby evidence inside
  // this rep. Never borrow the other phase of a neighbouring repetition.
  final visible = window.where((e) => _complete(e.value, side)).toList();
  final turn = visible.where((e) => e.key == b).firstOrNull?.value;
  if (turn == null) return (false, false);
  final first = visible.first, last = visible.last;
  final start = first.value, end = last.value;
  if (first.key >= b ||
      last.key <= b ||
      first.key - a > maxGap ||
      c - last.key > maxGap ||
      Iterable.generate(visible.length - 1)
          .any((i) => visible[i + 1].key - visible[i].key > maxGap) ||
      min(jointAngle(start, 'elbow', side)!, jointAngle(end, 'elbow', side)!) <
          r['min_top_angle_deg']) {
    return (false, false);
  }
  final scale = start[shoulder]!.distanceTo(start[hip]!);
  if (scale == 0) return (false, false);
  final direction = start[hip]!.x - start[shoulder]!.x;
  final widths = <double>[];
  for (final e in window) {
    final p = e.value;
    final s = p[shoulder], h = p[hip];
    if (p[elbow] != null && p[wrist] != null && p[wrist]!.y >= p[elbow]!.y) {
      return (false, false);
    }
    if (s == null) continue;
    if (s.distanceTo(start[shoulder]!) / scale >
        r['max_shoulder_travel_ratio']) {
      return (false, false);
    }
    if (h == null) continue;
    final length = s.distanceTo(h);
    if (length == 0 ||
        (h.x - s.x) * direction <= 0 ||
        (h.y - s.y).abs() / length > r['max_torso_tilt_ratio'] ||
        (h.y - s.y).abs() / length < (r['min_torso_tilt_ratio'] ?? 0) ||
        (length - scale).abs() / scale > r['max_torso_change_ratio']) {
      return (false, false);
    }
    if (p[opposite] != null) {
      widths.add(s.distanceTo(p[opposite]!) / length);
    }
  }
  double height(Body p) => p[shoulder]!.y - p[wrist]!.y;
  final drop = min(height(start), height(end)) - height(turn);
  if (drop / scale < r['min_wrist_drop_ratio']) return (false, false);
  // A full press without the far shoulder leaves the camera view unproven.
  return (
    true,
    widths.isNotEmpty && widths.reduce(max) <= r['max_shoulder_width_ratio'],
  );
}
