import 'dart:math';

import 'package:yaml/yaml.dart';

import 'bench.dart';
import 'coaching.dart';
import 'cycles.dart';
import 'main_fault.dart';
import 'measures.dart';
import 'session.dart';

export 'measures.dart' show decimal;

const exercises = [
  'curl_side',
  'shoulder_press_front',
  'squat_side',
  'bench_side',
  'incline_press',
  'push_up',
  'pull_up',
  'row',
  'pulldown',
  'deadlift',
  'lunge',
  'hip_thrust',
  'lateral_raise',
  'triceps_pushdown',
  'crunch',
  'leg_raise',
];
typedef Body = List<Point<double>?>;
typedef FrameMap = Map<int, Body>;
typedef Match = ({Map cfg, int side, List<Cycle> reps});

double median(List<double> values) {
  values.sort();
  final i = values.length ~/ 2;
  return (values[i] + values[(values.length - 1) ~/ 2]) / 2;
}

/// (movement of a curl, front press or squat, seen from the view it needs).
(bool, bool) _matches(FrameMap frames, Cycle cycle, int side, Map cfg) {
  final (a, b, c) = cycle;
  final poses = [frames[a]!, frames[b]!, frames[c]!];
  final r = cfg['recognition'] as Map;
  final leg = r['family'] == 'squat';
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
  if (r['family'] == 'curl') {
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

bool _within(double? value, List limits) =>
    value != null && value >= limits[0] && value <= limits[1];

/// Every movement check a posture card declares, on one rep.
bool _posture(FrameMap frames, Cycle cycle, int side, Map r, num maxGap) {
  final (a, b, c) = cycle;
  final sides = side == 2 ? [0, 1] : [side];
  final window = [
    for (final e in frames.entries)
      if (e.key >= a && e.key <= c) e,
  ];

  // For counting only: what [read] gives on the nearest frame that has it.
  T? near<T>(int moment, T? Function(Body) read) {
    final order = [...window]
      ..sort((x, y) {
        final closer = (x.key - moment).abs() - (y.key - moment).abs();
        return closer != 0 ? closer : x.key - y.key;
      });
    for (final e in order) {
      if ((e.key - moment).abs() > maxGap) break;
      if (read(e.value) case final found?) return found;
    }
    return null;
  }

  // Per side, these points. Null if one is hidden.
  List<List<Point<double>>>? onEverySide(Body p, List<int> indices) {
    final found = <List<Point<double>>>[];
    for (final s in sides) {
      final points = [for (final i in indices) ?p[i + s]];
      if (points.length != indices.length) return null;
      found.add(points);
    }
    return found;
  }

  if (r['trunk_deg'] case final List limits) {
    for (final moment in [a, b, c]) {
      if (!_within(near(moment, (p) => torsoLean(p, side))?.abs(), limits)) {
        return false;
      }
    }
  }
  if (r['wrists'] case final String wrists) {
    final sign = wrists == 'above' ? 1 : -1; // image y grows downwards
    for (final moment in [a, c]) {
      final arms = near(moment, (p) => onEverySide(p, const [11, 15]));
      if (arms == null ||
          arms.any((arm) => sign * (arm[0].y - arm[1].y) <= 0)) {
        return false;
      }
    }
  }
  for (final MapEntry(key: joint, value: moments)
      in ((r['joint_deg'] ?? const {}) as Map).entries) {
    for (final entry in (moments as Map).entries) {
      for (final moment in entry.key == 'rest' ? [a, c] : [b]) {
        final angle = near(moment, (p) => jointAngle(p, joint, side));
        if (!_within(angle, entry.value)) return false;
      }
    }
  }
  if (r['max_ankle_travel_ratio'] case final num ratio) {
    // The start position and the torso come from the same frame.
    final first = near(a, (p) => onEverySide(p, const [11, 23, 27]));
    final turn = near(b, (p) => onEverySide(p, const [27]));
    final end = near(c, (p) => onEverySide(p, const [27]));
    if (first == null || turn == null || end == null) return false;
    for (final (i, [shoulder, hip, ankle]) in first.indexed) {
      final limit = ratio * distance(shoulder, hip);
      if (limit == 0 ||
          [turn, end].any((m) => distance(m[i][0], ankle) > limit)) {
        return false;
      }
    }
  }
  return true;
}

/// Shoulder width over the length between the shoulder and hip centres, in the
/// frames where all four points are visible.
Map<int, double> _viewWidths(FrameMap frames) {
  final widths = <int, double>{};
  for (final MapEntry(key: t, value: p) in frames.entries) {
    final left = p[11], right = p[12], hipLeft = p[23], hipRight = p[24];
    if (left == null || right == null || hipLeft == null || hipRight == null) {
      continue;
    }
    final torso = distance(
      Point((left.x + right.x) / 2, (left.y + right.y) / 2),
      Point((hipLeft.x + hipRight.x) / 2, (hipLeft.y + hipRight.y) / 2),
    );
    if (torso != 0) widths[t] = distance(left, right) / torso;
  }
  return widths;
}

/// Everything the UI needs from a card, carried inside the report.
Json _card(Map cfg) {
  final faults = cfg['faults'] as List;
  return {
    'noun': faults.first['noun'],
    'flag': faults.first['flag'],
    'phases': {...cfg['phases'] as Map},
    'joint': cfg['rep_signal']['joint'],
    'family': cfg['recognition']['family'],
    'faults': [
      for (final f in faults)
        {
          for (final key in ['id', 'title', 'trend', 'phrase', 'cue'])
            key: f[key],
          'unit': unitOf(f['measure']),
          'twin': f['twin'],
        },
    ],
  };
}

/// With [exercise] only its card is tried; without it every card is, and more
/// than one compatible card makes the set ambiguous.
Report evaluate(
  Json data,
  List<String> rules, {
  String? coaching,
  String? exercise,
}) {
  final w = (data['width'] as num).toDouble(),
      h = (data['height'] as num).toDouble();
  final frames = data['frames'] as List;
  Report skip(String state, [List<String>? candidates]) => Report.parse({
    'schema': 2,
    'status': state,
    'exercise': null,
    'reps': [],
    'candidates': ?candidates,
    'message': switch (state) {
      'ambiguous' => 'Hay más de un movimiento posible. Elegí el ejercicio o grabá una sola variante.',
      'no_pose' => 'No detectamos una persona en cuadro.',
      'unsupported_view' when exercise != null => 'La cámara no quedó en el ángulo que necesita este ejercicio. Cambiá la posición y volvé a grabar.',
      'unsupported_view' => 'La cámara no quedó en un ángulo que podamos analizar. Elegí el ejercicio, revisá su vista y volvé a grabar.',
      _ when exercise != null => 'No encontramos repeticiones completas de este ejercicio. Mostrá el cuerpo entero durante toda la serie y volvé a grabar.',
      _ => 'No pudimos identificar la serie. Puede faltar una repetición completa o parte del cuerpo. Elegí el ejercicio, revisá su guía y volvé a grabar.',
    },
  });
  if (!frames.any((f) => f['landmarks'] != null)) return skip('no_pose');
  var previous = -1;
  for (final frame in frames) {
    final pts = frame['landmarks'] as List?;
    final t = frame['t_ms'] as int;
    if (t <= previous || pts != null && pts.length != 33) {
      throw const FormatException();
    }
    previous = t;
  }
  // Pixel bodies, built once per visibility limit and shared by the cards.
  final built = <num, FrameMap>{};
  FrameMap bodies(num minimum) => built[minimum] ??= {
    for (final f in frames)
      f['t_ms'] as int: List.generate(33, (i) {
        final pts = f['landmarks'] as List?;
        return pts == null || pts[i][3] < minimum
            ? null
            : Point<double>(pts[i][0] * w, pts[i][1] * h);
      }),
  };

  final accepted = <Match>[];
  var candidate = false;
  for (final source in rules) {
    final cfg = loadYaml(source) as Map;
    if (exercise != null && cfg['exercise'] != exercise) continue;
    final signal = cfg['signal'] as Map;
    final axis = cfg['rep_signal'];
    final joint = axis['joint'] as String;
    final poses = bodies(signal['min_visibility']);
    var side = 2;
    if (axis['side'] != 'both_mean') {
      double visibility(int side) {
        var sum = 0.0;
        for (final f in frames) {
          if (f['landmarks'] case final List pts) {
            for (final i in jointIndices(joint, side)) {
              sum += pts[i][3] as num;
            }
          }
        }
        return sum;
      }

      side = visibility(0) >= visibility(1) ? 0 : 1;
    }
    final samples = [
      for (final e in poses.entries) (e.key, jointAngle(e.value, joint, side)),
    ];
    final r = cfg['recognition'] as Map;
    final found = [
      for (final group in segments(samples, signal))
        ...cycles(
          smooth(group, signal['smooth_window_ms']),
          axis['rep_starts_at'],
          cfg['reps'],
        ),
    ];
    var reps = <Cycle>[];
    if (r['family'] == 'posture') {
      final moving = [
        for (final cycle in found)
          if (_posture(poses, cycle, side, r, signal['max_gap_ms'])) cycle,
      ];
      candidate = candidate || moving.isNotEmpty;
      // The view is a property of the set: one median, all reps or none.
      final seen = [
        for (final e in _viewWidths(poses).entries)
          if (moving.any((m) => e.key >= m.$1 && e.key <= m.$3)) e.value,
      ];
      if (seen.isNotEmpty) {
        final width = median(seen);
        if (width >= (r['min_shoulder_width_ratio'] ?? 0) &&
            width <= (r['max_shoulder_width_ratio'] ?? double.infinity)) {
          reps = moving;
        }
      }
    } else {
      for (final cycle in found) {
        final (motion, view) = r['family'] != 'lying_press'
            ? _matches(poses, cycle, side, cfg)
            : w > 0 && h > 0
            ? benchMatches(poses, cycle, side, cfg)
            : (false, false);
        candidate = candidate || motion;
        if (motion && view) reps.add(cycle);
      }
    }
    if (reps.isNotEmpty) accepted.add((cfg: cfg, side: side, reps: reps));
  }
  if (accepted.isEmpty) {
    return skip(candidate ? 'unsupported_view' : 'unknown');
  }
  if (accepted.length > 1) {
    // Most reps first, card order on ties: Dart's sort is not stable.
    final order = List.generate(accepted.length, (i) => i)
      ..sort((a, b) {
        final more = accepted[b].reps.length - accepted[a].reps.length;
        return more != 0 ? more : a - b;
      });
    return skip('ambiguous', [
      for (final i in order) accepted[i].cfg['exercise'] as String,
    ]);
  }

  final (:cfg, :side, :reps) = accepted.single;
  final fault = (cfg['faults'] as List).first as Map;
  final signal = cfg['signal'] as Map;
  final poses = bodies(signal['min_visibility']);
  final lying = cfg['recognition']['family'] == 'lying_press';
  final events = <Json>[], metrics = <Json>[];
  final scores = <double>[];
  for (final cycle in reps) {
    final (start, turn, end) = cycle;
    final id = events.length + 1;
    events.add({'n': id, 'start_ms': start, 'turn_ms': turn, 'end_ms': end});
    final raw = measureFault(poses, cfg, fault, cycle, side);
    final value = raw == null ? null : decimal(raw);
    final over = value == null ? 0.0 : excess(value, fault);
    final score = value == null
        ? null
        : decimal(
            10 -
                min(
                  fault['score']['max_penalty'] as num,
                  over * (fault['score']['penalty_per_deg'] as num),
                ),
          );
    if (score != null) scores.add(score);
    final rom = lying
        ? measureFault(
            poses,
            cfg,
            const {'measure': 'elbow', 'at': 'range'},
            cycle,
            side,
          )
        : null;
    metrics.add({
      'rep_id': id,
      't_ms': turn,
      'metric': fault['id'],
      'value_deg': value,
      'threshold_deg': fault['limit'],
      'score': score,
      if (lying) 'elbow_rom_deg': rom == null ? null : decimal(rom),
      'flags': [
        if (over > 0)
          {
            'error_id': fault['id'],
            'cue': fault['cue'],
            'excess_deg': decimal(over),
          },
      ],
    });
  }
  final described = coaching == null
      ? null
      : summarize(poses, reps, side, cfg, [
          for (final m in metrics) m['value_deg'],
        ], loadYaml(coaching) as Map);
  final sideName = const ['left', 'right', 'both'][side];
  return Report.parse(
    {
      'schema': 2,
      'status': 'recognized',
      'exercise': cfg['exercise'],
      'side': sideName,
      'card': _card(cfg),
      'reps': events,
      'feedback': {
        'experimental': true,
        'score': scores.isEmpty ? null : decimal(total(scores) / scores.length),
        'reps': metrics,
        'assessed': scores.length,
        'total': metrics.length,
      },
      if (described != null) 'coaching': described.toJson(),
      'replay': {
        'width': w,
        'height': h,
        'max_gap_ms': signal['max_gap_ms'],
        'samples': [
          for (final f in frames)
            [
              f['t_ms'],
              if (f['landmarks'] != null)
                [
                  for (final p in poses[f['t_ms']]!.skip(11))
                    p == null ? null : [p.x / w, p.y / h],
                ]
              else
                null,
            ],
        ],
      },
    },
    main: described == null
        ? null
        : mainFault(cfg, described.reps, side: sideName),
  );
}
