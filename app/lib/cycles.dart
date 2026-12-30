import 'dart:math';

typedef Sample = (int, double);
typedef Cycle = (int, int, int);

Iterable<List<Sample>> segments(List<(int, double?)> signal, Map config) sync* {
  final gaps = <int>[];
  var current = <Sample>[];
  for (final (t, v) in signal) {
    if (v == null) {
      if (current.isNotEmpty) gaps.add(t);
      continue;
    }
    if (current.isNotEmpty) {
      final (last, value) = current.last;
      final dt = t - last;
      if (dt <= 0 ||
          dt > config['max_gap_ms'] ||
          (v - value).abs() * 1000 > config['max_speed_deg_s'] * dt) {
        yield current;
        current = [];
      } else {
        for (final gap in gaps) {
          current.add((gap, value + (v - value) * (gap - last) / dt));
        }
      }
    }
    gaps.clear();
    current.add((t, v));
  }
  if (current.isNotEmpty) yield current;
}

List<Sample> smooth(List<Sample> points, int window) {
  final half = window / 2;
  var lo = 0, hi = 0;
  final result = <Sample>[];
  for (final (time, _) in points) {
    while (points[lo].$1 < time - half) {
      lo++;
    }
    while (hi < points.length && points[hi].$1 <= time + half) {
      hi++;
    }
    var sum = 0.0;
    for (var i = lo; i < hi; i++) {
      sum += points[i].$2;
    }
    result.add((time, sum / (hi - lo)));
  }
  return result;
}

Iterable<Cycle> cycles(List<Sample> points, String start, Map rules) sync* {
  if (points.isEmpty) return;
  final amplitude = rules['min_amplitude_deg'] as num;
  final turns = <(String, Sample)>[];
  var high = points.first, low = high, candidate = high;
  int direction = 0;
  for (final p in points) {
    final value = p.$2;
    if (direction == 0) {
      if (value > high.$2) high = p;
      if (value < low.$2) low = p;
      if (value - low.$2 >= amplitude) {
        turns.add(('min', low));
        direction = 1;
        candidate = p;
      } else if (high.$2 - value >= amplitude) {
        turns.add(('max', high));
        direction = -1;
        candidate = p;
      }
    } else if (direction * (value - candidate.$2) > 0) {
      candidate = p;
    } else if (direction * (candidate.$2 - value) >= amplitude) {
      turns.add((direction > 0 ? 'max' : 'min', candidate));
      candidate = p;
      direction = -direction;
    }
  }
  if (direction != 0 && (candidate.$2 - turns.last.$2.$2).abs() >= amplitude) {
    turns.add((direction > 0 ? 'max' : 'min', candidate));
  }
  for (
    var i = turns.isNotEmpty && turns.first.$1 != start ? 1 : 0;
    i + 2 < turns.length;
    i += 2
  ) {
    final a = turns[i].$2.$1, b = turns[i + 1].$2.$1, c = turns[i + 2].$2.$1;
    if (c - a >= rules['min_rep_ms']) yield (a, b, c);
  }
}

double? angle(Point<double> a, Point<double> b, Point<double> c) {
  final u = a - b, v = c - b;
  final norm = u.magnitude * v.magnitude;
  if (norm == 0) return null;
  return acos(((u.x * v.x + u.y * v.y) / norm).clamp(-1.0, 1.0)) * 180 / pi;
}
