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

/// Python's sum() of floats (compensated), so both engines smooth and average
/// to the same bits.
double total(Iterable<double> values) {
  var sum = 0.0, low = 0.0;
  for (final x in values) {
    final next = sum + x;
    low += sum.abs() >= x.abs() ? (sum - next) + x : (x - next) + sum;
    sum = next;
  }
  return low != 0 && low.isFinite ? sum + low : sum;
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
    final sum = total([for (var i = lo; i < hi; i++) points[i].$2]);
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

/// x² as a double and what the rounding lost (Dekker's split).
(double, double) _square(double x) {
  final c = x * 134217729.0;
  final high = c - (c - x), low = x - high;
  final square = x * x;
  return (square, ((high * high - square) + 2 * high * low) + low * low);
}

/// Length of (x, y), corrected like Python's math.hypot so that both engines
/// get the same angle to the last bit: a tie between smoothed values would
/// otherwise move a rep to another frame.
double hypot(double x, double y) {
  final (a, aLost) = _square(x);
  final (b, bLost) = _square(y);
  final sum = a + b;
  if (sum == 0) return 0;
  final root = sqrt(sum);
  final sumLost = a >= b ? b - (sum - a) : a - (sum - b);
  final (square, lost) = _square(root);
  final rest = (sum - square) - lost + sumLost + aLost + bLost;
  return root + rest / (2 * root);
}

double? angle(Point<double> a, Point<double> b, Point<double> c) {
  final u = a - b, v = c - b;
  final norm = hypot(u.x, u.y) * hypot(v.x, v.y);
  if (norm == 0) return null;
  return acos(((u.x * v.x + u.y * v.y) / norm).clamp(-1.0, 1.0)) * (180 / pi);
}
