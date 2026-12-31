import 'dart:math';

import 'package:yaml/yaml.dart';

import 'bench.dart';
import 'coaching.dart';
import 'cycles.dart';
import 'session.dart';

const exercises = [
  'curl_side',
  'shoulder_press_front',
  'squat_side',
  'bench_side',
];
typedef Body = List<Point<double>?>;
typedef FrameMap = Map<int, Body>;
typedef Match = ({Map cfg, int side, List<Cycle> reps});

double median(List<double> values) {
  values.sort();
  final i = values.length ~/ 2;
  return (values[i] + values[(values.length - 1) ~/ 2]) / 2;
}

double? joint(Body body, int i) {
  final a = body[i], b = body[i + 2], c = body[i + 4];
  if (a == null || b == null || c == null) return null;
  return angle(a, b, c);
}

(bool, bool) matches(FrameMap frames, Cycle cycle, int side, Map cfg) {
  final (a, b, c) = cycle;
  final poses = [frames[a]!, frames[b]!, frames[c]!];
  final r = cfg['recognition'] as Map;
  final leg = cfg['rep_signal']['angle'] == 'knee';
  final sides = side == 2 ? [0, 1] : [side];
  bool valid(Body p) {
    final needed = {
      11,
      12,
      if (!leg) ...[23, 24],
      for (final i in sides)
        for (final j in (leg ? [23, 25, 27] : [11, 13, 15])) j + i,
    };
    return needed.every((i) => p[i] != null);
  }

  if (!poses.every(valid)) return (false, false);
  final [start, turn, end] = poses;
  double width(Body p) => (p[11]!.x - p[12]!.x).abs();
  if (leg) {
    final hip = 23 + side, ankle = 27 + side;
    final torso = start[hip]!.y - (start[11]!.y + start[12]!.y) / 2;
    if (torso <= 0) return (false, false);
    final drop = turn[hip]!.y - max(start[hip]!.y, end[hip]!.y);
    final stable = poses.every(
      (p) =>
          p[ankle]!.distanceTo(start[ankle]!) / torso <=
          r['max_ankle_travel_ratio'],
    );
    return (
      stable && drop / torso >= r['min_hip_drop_ratio'],
      median(poses.map(width).toList()) / torso <=
          r['max_shoulder_width_ratio'],
    );
  }
  double torso(Body p) => (p[23]!.y + p[24]!.y - p[11]!.y - p[12]!.y) / 2;
  if (poses.any((p) => torso(p) <= 0)) return (false, false);
  final span = median([
    for (final e in frames.entries)
      if (e.key >= a && e.key <= c && valid(e.value) && torso(e.value) > 0)
        width(e.value) / torso(e.value),
  ]);
  double height(Body p, int i, int j) =>
      (p[11 + i]!.y - p[j + i]!.y) / torso(p);
  if (side != 2) {
    return (
      max(height(start, side, 15), height(end, side, 15)) <=
              -r['min_wrist_drop_ratio'] &&
          height(turn, side, 15).abs() <= r['max_wrist_offset_ratio'] &&
          height(turn, side, 13) <= -r['min_elbow_drop_ratio'],
      span <= r['max_shoulder_width_ratio'],
    );
  }
  double elbowSpan(Body p) => (p[13]!.x - p[14]!.x).abs() / torso(p);
  return (
    sides.every(
      (i) =>
          height(turn, i, 15) >= r['min_wrist_rise_ratio'] &&
          height(turn, i, 13) >= r['min_elbow_rise_ratio'] &&
          height(start, i, 13) < 0 &&
          height(end, i, 13) < 0,
    ),
    span >= r['min_shoulder_width_ratio'] &&
        (elbowSpan(start) + elbowSpan(end)) / 2 >= r['min_elbow_span_ratio'],
  );
}

double? measure(Body start, Body turn, int side, Map cfg) {
  if (cfg['rep_signal']['angle'] == 'knee') return joint(turn, 23 + side);
  double? arm(Body p) => angle(p[23 + side]!, p[11 + side]!, p[13 + side]!);
  final a = side == 2 ? joint(turn, 11) : arm(start);
  final b = side == 2 ? joint(turn, 12) : arm(turn);
  return a == null || b == null ? null : (a - b).abs();
}

double decimal(num value) {
  // Exact binary ties at a tenth occur at odd multiples of 0.25.
  if ((value * 4) % 2 == 1) {
    final lower = (value * 10).floor();
    return (lower.isEven ? lower : lower + 1) / 10;
  }
  return double.parse(value.toStringAsFixed(1));
}

Report evaluate(Json data, List<String> rules, {String? coaching}) {
  final w = (data['width'] as num).toDouble(),
      h = (data['height'] as num).toDouble();
  final frames = data['frames'] as List;
  final accepted = <Match>[];
  final candidates = <String>{};
  final hasPose = frames.any((f) => f['landmarks'] != null);
  Report skip(String state) => Report.parse({
    'schema': 2,
    'status': state,
    'exercise': null,
    'reps': [],
    'message': switch (state) {
      'ambiguous' => 'Hay más de un movimiento posible. Elegí el ejercicio o grabá una sola variante.',
      'unsupported_view' => 'Filmá de costado el press de banca, el curl o la sentadilla. Para el press de hombros, filmá de frente.',
      'no_pose' => 'No detectamos una persona en cuadro.',
      _ => 'No pudimos identificar la serie. Puede ser un ejercicio sin análisis o una repetición incompleta. Elegí una guía o volvé a grabar.',
    },
  });
  if (!hasPose) return skip('no_pose');
  for (final source in rules) {
    final cfg = loadYaml(source) as Map;
    final signal = cfg['signal'] as Map;
    final axis = cfg['rep_signal'];
    final base = axis['angle'] == 'knee' ? 23 : 11;
    final totals = [0.0, 0.0];
    final poses = <int, Body>{};
    for (final frame in frames) {
      final pts = frame['landmarks'] as List?;
      final t = frame['t_ms'] as int;
      if (t < 0 ||
          poses.isNotEmpty && t <= poses.keys.last ||
          pts != null && pts.length != 33) {
        throw const FormatException();
      }
      if (pts != null) {
        for (var i = 0; i < 2; i++) {
          for (var j = base + i; j <= base + i + 4; j += 2) {
            totals[i] += pts[j][3] as num;
          }
        }
      }
      poses[t] = List.generate(
        33,
        (i) => pts == null || pts[i][3] < signal['min_visibility']
            ? null
            : Point<double>(pts[i][0] * w, pts[i][1] * h),
      );
    }
    final side = axis['side'] == 'both_mean'
        ? 2
        : totals[0] >= totals[1]
        ? 0
        : 1;
    double? sample(Body p) {
      if (side != 2) return joint(p, base + side);
      final a = joint(p, base), b = joint(p, base + 1);
      return a == null || b == null ? null : (a + b) / 2;
    }

    final reps = <Cycle>[];
    final samples = [for (final e in poses.entries) (e.key, sample(e.value))];
    for (final group in segments(samples, signal)) {
      final points = smooth(group, signal['smooth_window_ms']);
      for (final cycle in cycles(points, axis['rep_starts_at'], cfg['reps'])) {
        final (motion, view) = cfg['exercise'] != 'bench_side'
            ? matches(poses, cycle, side, cfg)
            : w > 0 && h > 0
            ? benchMatches(poses, cycle, side, cfg)
            : (false, false);
        if (motion) candidates.add(cfg['exercise']);
        if (motion && view) reps.add(cycle);
      }
    }
    if (reps.isNotEmpty) accepted.add((cfg: cfg, side: side, reps: reps));
  }
  if (candidates.length > 1) return skip('ambiguous');
  if (accepted.isEmpty) {
    return skip(candidates.isEmpty ? 'unknown' : 'unsupported_view');
  }
  final (:cfg, :side, :reps) = accepted.single;
  final rule = cfg['experiment'], signal = cfg['signal'];
  final events = <Json>[], metrics = <Json>[], scores = <double>[];
  final replay = <List>[];
  final bodies = <int, Body>{};
  for (final f in frames) {
    final pts = f['landmarks'] as List?;
    final t = f['t_ms'] as int;
    final body = List<Point<double>?>.generate(
      33,
      (i) => pts == null || pts[i][3] < signal['min_visibility']
          ? null
          : Point<double>(pts[i][0] * w, pts[i][1] * h),
    );
    bodies[t] = body;
    replay.add([
      t,
      if (pts != null)
        [
          for (final p in body.skip(11)) p == null ? null : [p.x / w, p.y / h],
        ]
      else
        null,
    ]);
  }
  for (final (start, turn, end) in reps) {
    final id = events.length + 1;
    events.add({'n': id, 'start_ms': start, 'turn_ms': turn, 'end_ms': end});
    final bench = cfg['exercise'] == 'bench_side';
    final (raw, rom) = bench
        ? benchMeasure(bodies, (start, turn, end), side, cfg)
        : (measure(bodies[start]!, bodies[turn]!, side, cfg), null);
    final value = raw == null ? null : decimal(raw);
    final excess = value == null
        ? 0.0
        : max(0.0, value - (rule['threshold_deg'] as num));
    final score = value == null
        ? null
        : decimal(
            10 -
                min(
                  rule['max_penalty'] as num,
                  excess * (rule['penalty_per_deg'] as num),
                ),
          );
    if (score != null) scores.add(score);
    metrics.add({
      'rep_id': id,
      't_ms': turn,
      'metric': rule['id'],
      'value_deg': value,
      'threshold_deg': rule['threshold_deg'],
      'score': score,
      if (bench) 'elbow_rom_deg': rom == null ? null : decimal(rom),
      'flags': [
        if (excess > 0)
          {
            'error_id': rule['id'],
            'cue': rule['cue'],
            'excess_deg': decimal(excess),
          },
      ],
    });
  }
  return Report.parse({
    'schema': 2,
    'status': 'recognized',
    'exercise': cfg['exercise'],
    'side': ['left', 'right', 'both'][side],
    'reps': events,
    'feedback': {
      'experimental': true,
      'score': scores.isEmpty
          ? null
          : decimal(scores.reduce((a, b) => a + b) / scores.length),
      'reps': metrics,
      'assessed': scores.length,
      'total': metrics.length,
    },
    if (coaching != null)
      'coaching': summarize(bodies, reps, side, cfg, [
        for (final m in metrics) m['value_deg'],
      ], loadYaml(coaching) as Map).toJson(),
    'replay': {
      'width': w,
      'height': h,
      'max_gap_ms': signal['max_gap_ms'],
      'samples': replay,
    },
  });
}
