// One measured value per rep, from raw pose points in pixels. Mirrors
// analysis/measures.py: never interpolated or smoothed values, and a needed
// point that is missing makes the value null.
import 'dart:math';

import 'cycles.dart';
import 'rules.dart';

/// Unit of each measure: it decides the rounding.
const _units = {
  'wrist_leg': 'ratio',
  'hip_height': 'ratio',
  'lifting_ms': 'ms',
};
String unitOf(String measure) => _units[measure] ?? 'deg';

/// Python's round(value, 1): half to even on the exact binary value.
double decimal(num value) {
  // Exact binary ties at a tenth occur at odd multiples of 0.25.
  if ((value * 4) % 2 == 1) {
    final lower = (value * 10).floor();
    return (lower.isEven ? lower : lower + 1) / 10;
  }
  return double.parse(value.toStringAsFixed(1));
}

/// Rounded like its unit: 1 decimal for degrees, 2 for ratios, an integer for ms.
num rounded(num value, String unit) {
  if (unit == 'deg') return decimal(value);
  if (unit == 'ratio') {
    // Exact binary ties at a hundredth occur at odd multiples of 1/8.
    if ((value * 8) % 2 == 1) {
      final lower = (value * 100).floor();
      return (lower.isEven ? lower : lower + 1) / 100;
    }
    return double.parse(value.toStringAsFixed(2));
  }
  final low = value.floor();
  final rest = value - low;
  return rest > 0.5 || rest == 0.5 && low.isOdd ? low + 1 : low;
}

/// How far past a fault's limit, in the flag's direction. 0 inside it.
double excess(num value, Map fault) {
  final limit = fault['limit'];
  return max<num>(0, switch (fault['flag']) {
    'above' => value - (limit as num),
    'below' => (limit as num) - value,
    _ => max<num>(limit[0] - value, value - limit[1]),
  }).toDouble();
}

/// Indices of the three points of each angle on the left, vertex in the middle.
const _joints = {
  'elbow': [11, 13, 15],
  'knee': [23, 25, 27],
  'hip': [11, 23, 25],
  'armpit': [23, 11, 13],
};

List<int> jointIndices(String name, int side) => [
  for (final i in _joints[name]!) i + side,
];

/// Angle at a joint. [side] is 0 left, 1 right or 2 both (the mean of the two).
double? jointAngle(Body body, String name, int side) {
  if (side == 2) {
    final left = jointAngle(body, name, 0), right = jointAngle(body, name, 1);
    return left == null || right == null ? null : (left + right) / 2;
  }
  final [i, j, k] = _joints[name]!;
  final a = body[i + side], b = body[j + side], c = body[k + side];
  return a == null || b == null || c == null ? null : angle(a, b, c);
}

Point<double>? _centre(Body body, int index, int side) {
  final a = body[index + (side == 2 ? 0 : side)];
  final b = body[index + (side == 2 ? 1 : side)];
  return a == null || b == null
      ? null
      : Point((a.x + b.x) / 2, (a.y + b.y) / 2);
}

/// Signed angle of hip -> shoulder against the upward vertical, of one side's
/// torso or of the two centres for both.
double? torsoLean(Body body, int side) {
  final shoulder = _centre(body, 11, side), hip = _centre(body, 23, side);
  if (shoulder == null || hip == null) return null;
  final dx = shoulder.x - hip.x, dy = hip.y - shoulder.y;
  return dx == 0 && dy == 0 ? null : atan2(dx, dy) * (180 / pi);
}

double? _frontKnee(Body body) {
  var direction = 0.0;
  for (final (heel, toe) in const [(29, 31), (30, 32)]) {
    final a = body[heel], b = body[toe];
    if (a != null && b != null) direction += b.x - a.x;
  }
  final left = body[27], right = body[28];
  if (direction == 0 || left == null || right == null || left.x == right.x) {
    return null;
  }
  return jointAngle(body, 'knee', (left.x - right.x) * direction > 0 ? 0 : 1);
}

/// How far the hip bends out of the shoulder-ankle line, below (1) or above.
double? _hipLine(Body body, int side, int sign) {
  final s = body[11 + side], h = body[23 + side], a = body[27 + side];
  if (s == null || h == null || a == null || s.x == a.x) return null;
  final value = angle(s, h, a);
  if (value == null) return null;
  final lineY = s.y + (h.x - s.x) / (a.x - s.x) * (a.y - s.y);
  return sign * (h.y - lineY) > 0 ? 180 - value : 0;
}

/// Python's math.dist.
double distance(Point<double> a, Point<double> b) =>
    hypot(a.x - b.x, a.y - b.y);

/// From p to the segment a-b, which ends at its points.
double _segmentDistance(Point<double> p, Point<double> a, Point<double> b) {
  final dx = b.x - a.x, dy = b.y - a.y;
  final length = dx * dx + dy * dy;
  var along = length == 0
      ? 0.0
      : ((p.x - a.x) * dx + (p.y - a.y) * dy) / length;
  along = max(0.0, min(1.0, along));
  return distance(p, Point(a.x + along * dx, a.y + along * dy));
}

/// Distance from the wrist to the thigh or shin, over the torso length.
double? _wristLeg(Body body, int side) {
  final s = body[11 + side], w = body[15 + side];
  final h = body[23 + side], k = body[25 + side], a = body[27 + side];
  if (s == null || w == null || h == null || k == null || a == null || s == h) {
    return null;
  }
  final nearest = min(_segmentDistance(w, h, k), _segmentDistance(w, k, a));
  return nearest / distance(h, s);
}

/// The value of one measure in one frame.
double? _value(Body body, String measure, String joint, int side) {
  switch (measure) {
    case 'trunk':
      return torsoLean(body, side)?.abs();
    case 'lateral':
      return torsoLean(body, 2)?.abs();
    case 'side_gap':
      final left = jointAngle(body, joint, 0);
      final right = jointAngle(body, joint, 1);
      return left == null || right == null ? null : (left - right).abs();
    case 'front_knee':
      return _frontKnee(body);
    case 'hip_sag':
      return _hipLine(body, side, 1);
    case 'hip_pike':
      return _hipLine(body, side, -1);
    case 'wrist_leg':
      return _wristLeg(body, side);
    default:
      return jointAngle(body, measure, side);
  }
}

/// Angle between shoulder -> wrist at the start and at the end of the rep.
double? _wristReturn(FrameMap frames, Map cfg, Cycle cycle, int side) {
  final (a, _, c) = cycle;
  final maxGap = cfg['signal']['max_gap_ms'];
  final track = frames.entries.toList();
  final first = track.indexWhere((e) => e.key >= a);
  final last = track.lastIndexWhere((e) => e.key <= c);
  if (first >= last || track[first].key != a || track[last].key != c) {
    return null;
  }
  bool complete(Body p) =>
      jointAngle(p, 'elbow', side) != null && p[23 + side] != null;

  Point<double>? vector(int index) {
    final MapEntry(key: t, value: p) = track[index];
    // Smoothing or trimming a gap can move a hidden peak onto its visible
    // neighbour. Neither that substitute nor an interpolated peak is evidence.
    if (!complete(p) ||
        jointAngle(p, 'elbow', side)! <
            cfg['recognition']['min_top_angle_deg']) {
      return null;
    }
    for (var i = max(0, index - 1); i < min(track.length, index + 2); i++) {
      if (!complete(track[i].value) && (track[i].key - t).abs() <= maxGap) {
        return null;
      }
    }
    final v = p[15 + side]! - p[11 + side]!;
    return v.x == 0 && v.y == 0 ? null : v;
  }

  final u = vector(first), v = vector(last);
  if (u == null || v == null) return null;
  final cross = u.x * v.y - u.y * v.x;
  final dot = u.x * v.x + u.y * v.y;
  return atan2(cross.abs(), dot) * (180 / pi);
}

/// Unrounded value a fault of the card [cfg] is judged on, at its moment of the
/// rep. [side] is 0 left, 1 right or 2 both. `lifting_ms` is coaching's.
double? measureFault(
  FrameMap frames,
  Map cfg,
  Map fault,
  Cycle cycle,
  int side,
) {
  final measure = fault['measure'] as String, at = fault['at'] as String;
  if (measure == 'lifting_ms') return null;
  if (measure == 'wrist_return') return _wristReturn(frames, cfg, cycle, side);
  final (start, turn, end) = cycle;
  if (measure == 'hip_height') {
    final shoulder = frames[start]?[11 + side], hip = frames[start]?[23 + side];
    final low = frames[turn]?[23 + side];
    if (shoulder == null || hip == null || low == null || shoulder == hip) {
      return null;
    }
    return (low.y - hip.y).abs() / shoulder.distanceTo(hip);
  }
  final joint = cfg['rep_signal']['joint'] as String;
  double? value(int t) {
    final body = frames[t];
    return body == null ? null : _value(body, measure, joint, side);
  }

  List<(int, double)> seen(int to) => [
    for (final t in frames.keys)
      if (t >= start && t <= to)
        if (value(t) case final v?) (t, v),
  ];

  switch (at) {
    case 'turn':
      return value(turn);
    case 'range':
      final found = [for (final (_, v) in seen(end)) v];
      return found.length < 2 ? null : found.reduce(max) - found.reduce(min);
    case 'first_max' || 'first_rise':
      final found = seen(turn);
      if (found.isEmpty ||
          found.first.$1 != start ||
          found.last.$1 != turn ||
          Iterable.generate(found.length - 1).any(
            (i) => found[i + 1].$1 - found[i].$1 > cfg['signal']['max_gap_ms'],
          )) {
        return null;
      }
      final highest = [for (final (_, v) in found) v].reduce(max);
      return at == 'first_max' ? highest : highest - found.first.$2;
    case 'change':
      // Signed where the sign matters.
      double? signed(int t) => measure == 'trunk'
          ? (frames[t] == null ? null : torsoLean(frames[t]!, side))
          : value(t);
      final a = signed(start), b = signed(turn);
      return a == null || b == null ? null : (b - a).abs();
    default:
      // A rep that ends with the recording may not have reached its rest.
      final maxGap = cfg['signal']['max_gap_ms'];
      if (!frames.entries.any(
        (e) =>
            e.key > end &&
            e.key <= end + maxGap &&
            jointAngle(e.value, joint, side) != null,
      )) {
        return null;
      }
      final a = value(start), b = value(end);
      if (a == null || b == null) return null;
      return at == 'rest_min' ? min(a, b) : max(a, b);
  }
}
