import 'dart:math';

import 'cycles.dart';
import 'rules.dart';
import 'session.dart';

// Mirrors analysis/coaching.py. It describes a set and never scores it.

typedef Pattern = ({
  String id,
  List<int> reps,
  String? side,
  double? from,
  double? to,
  String unit,
});

/// Unit of every pattern a set can carry. The previous_* ones are never stored.
const _units = {
  'side_shorter': 'deg',
  'deviation_grows': 'deg',
  'range_shorter': 'deg',
  'torso_moves': 'deg',
  'lowering_brief': 'ms',
  'lifting_brief': 'ms',
  'lowering_faster': 'ms',
  'lowering_slower': 'ms',
  'lifting_faster': 'ms',
  'lifting_slower': 'ms',
  'steady': '',
};

/// Patterns that compare two parts of a set, so they have a `from`.
const _trends = {
  'deviation_grows',
  'range_shorter',
  'lowering_faster',
  'lowering_slower',
  'lifting_faster',
  'lifting_slower',
};

class RepEvidence {
  final int repId;
  final int? loweringMs, liftingMs, holdMs;
  final double? rangeDeg, deviationDeg, leftDeg, rightDeg, sideGapDeg, torsoDeg;
  final String? shortSide;
  const RepEvidence({
    required this.repId,
    this.loweringMs,
    this.liftingMs,
    this.holdMs,
    this.rangeDeg,
    this.deviationDeg,
    this.leftDeg,
    this.rightDeg,
    this.sideGapDeg,
    this.shortSide,
    this.torsoDeg,
  });

  Json toJson() => {
    'rep_id': repId,
    'lowering_ms': loweringMs,
    'lifting_ms': liftingMs,
    'hold_ms': holdMs,
    'range_deg': rangeDeg,
    'deviation_deg': deviationDeg,
    'left_deg': leftDeg,
    'right_deg': rightDeg,
    'side_gap_deg': sideGapDeg,
    'short_side': shortSide,
    'torso_deg': torsoDeg,
  };
}

class Coaching {
  final int version;
  final List<RepEvidence> reps;
  final List<Pattern> patterns;
  const Coaching._(this.version, this.reps, this.patterns);

  Json toJson() => {
    'version': version,
    'reps': [for (final r in reps) r.toJson()],
    'patterns': [
      for (final p in patterns)
        {
          'id': p.id,
          'reps': p.reps,
          'side': p.side,
          'from': p.from,
          'to': p.to,
          'unit': p.unit,
        },
    ],
  };

  factory Coaching.parse(Json data) {
    const invalid = FormatException('Invalid coaching data');
    Map object(dynamic v, List<String> keys) {
      if (v is! Map || v.length != keys.length || !keys.every(v.containsKey)) {
        throw invalid;
      }
      return v;
    }

    List list(dynamic v) => v is List ? v : throw invalid;
    int? ms(dynamic v) =>
        v == null || v is int && v >= 0 ? v as int? : throw invalid;
    double? number(dynamic v) {
      if (v == null) return null;
      if (v is! num || !v.isFinite || v < 0) throw invalid;
      return v.toDouble();
    }

    String? side(dynamic v) =>
        v == null || v == 'left' || v == 'right' ? v as String? : throw invalid;

    object(data, ['version', 'reps', 'patterns']);
    final version = data['version'];
    if (version is! int || version < 1) throw invalid;
    final reps = <RepEvidence>[];
    for (final item in list(data['reps'])) {
      final r = object(
        item,
        const RepEvidence(repId: 0).toJson().keys.toList(),
      );
      if (r['rep_id'] != reps.length + 1) throw invalid;
      reps.add(
        RepEvidence(
          repId: reps.length + 1,
          loweringMs: ms(r['lowering_ms']),
          liftingMs: ms(r['lifting_ms']),
          holdMs: ms(r['hold_ms']),
          rangeDeg: number(r['range_deg']),
          deviationDeg: number(r['deviation_deg']),
          leftDeg: number(r['left_deg']),
          rightDeg: number(r['right_deg']),
          sideGapDeg: number(r['side_gap_deg']),
          shortSide: side(r['short_side']),
          torsoDeg: number(r['torso_deg']),
        ),
      );
    }
    final patterns = <Pattern>[];
    for (final item in list(data['patterns'])) {
      final p = object(item, ['id', 'reps', 'side', 'from', 'to', 'unit']);
      final id = p['id'];
      final ids = list(p['reps']);
      final from = number(p['from']), to = number(p['to']);
      if (!_units.containsKey(id) ||
          patterns.any((other) => other.id == id) ||
          p['unit'] != _units[id] ||
          ids.isEmpty ||
          ids.toSet().length != ids.length ||
          ids.any((n) => n is! int || n < 1 || n > reps.length) ||
          (side(p['side']) != null) != (id == 'side_shorter') ||
          (from != null) != _trends.contains(id) ||
          (to != null) != (id != 'steady')) {
        throw invalid;
      }
      patterns.add((
        id: id,
        reps: ids.cast<int>().toList(),
        side: p['side'],
        from: from,
        to: to,
        unit: p['unit'],
      ));
    }
    return Coaching._(version, reps, patterns);
  }
}

/// Python's round(): halves go to the even integer.
int _even(double x) {
  final low = x.floor();
  return x - low > 0.5 || x - low == 0.5 && low.isOdd ? low + 1 : low;
}

List<Map> _measured(List<Map> reps, String key) => [
  for (final r in reps)
    if (r[key] != null) r,
];

/// Rounded like its unit.
num _mean(List<Map> reps, String key) {
  var total = 0.0;
  for (final r in reps) {
    total += r[key] as num;
  }
  final mean = total / reps.length;
  return key.endsWith('_ms') ? _even(mean) : decimal(mean);
}

/// Last sample still at the first position, then the first one at the last.
(int, int)? _crossing(List<int> times, Map<int, double> v, num bandRatio) {
  if (times.isEmpty) return null;
  final first = v[times.first]!, last = v[times.last]!;
  final band = bandRatio * (last - first).abs();
  final a = times.lastWhere((t) => (v[t]! - first).abs() <= band);
  final b = times
      .where((t) => t > a && (v[t]! - last).abs() <= band)
      .firstOrNull;
  return b == null ? null : (a, b);
}

/// Signed angle of hip -> shoulder against the upward vertical.
double? _lean(Body body, int side) {
  final hip = body[23 + side], shoulder = body[11 + side];
  if (hip == null || shoulder == null || hip == shoulder) return null;
  return atan2(shoulder.x - hip.x, hip.y - shoulder.y) * 180 / pi;
}

List<Json> _measureReps(
  FrameMap frames,
  List<Cycle> cycles,
  int side,
  Map cfg,
  List<double?> deviations,
  Map rules,
) {
  final signal = cfg['signal'] as Map;
  final exercise = cfg['exercise'] as String;
  final base = cfg['rep_signal']['angle'] == 'knee' ? 23 : 11;
  double? sample(Body p) {
    if (side != 2) return joint(p, base + side);
    final a = joint(p, base), b = joint(p, base + 1);
    return a == null || b == null ? null : (a + b) / 2;
  }

  final raw = {for (final e in frames.entries) e.key: sample(e.value)};
  // The same smoothed signal the reps were counted on.
  final v = {
    for (final group in segments([
      for (final e in raw.entries) (e.key, e.value),
    ], signal))
      for (final (t, value) in smooth(group, signal['smooth_window_ms']))
        t: value,
  };
  final first = rules['first_phase'][exercise] as String;
  final second = first == 'lowering' ? 'lifting' : 'lowering';

  final out = <Json>[];
  for (final (i, (start, turn, end)) in cycles.indexed) {
    final item = RepEvidence(
      repId: i + 1,
      deviationDeg: deviations[i],
    ).toJson();

    final crossings = <(int, int)>[];
    for (final (name, from, to) in [
      (first, start, turn),
      (second, turn, end),
    ]) {
      final times = [
        for (final t in v.keys)
          if (t >= from && t <= to) t,
      ];
      final found = _crossing(times, v, rules['phase_band_ratio']);
      if (found != null && raw[found.$1] != null && raw[found.$2] != null) {
        item['${name}_ms'] = found.$2 - found.$1;
        crossings.add(found);
      }
    }
    if (crossings.length == 2) {
      item['hold_ms'] = crossings[1].$1 - crossings[0].$2;
    }

    final seen = [
      for (final e in raw.entries)
        if (e.key >= start && e.key <= end) ?e.value,
    ];
    if (seen.length >= 2) {
      item['range_deg'] = decimal(seen.reduce(max) - seen.reduce(min));
    }

    if (exercise == 'shoulder_press_front') {
      final left = joint(frames[turn]!, 11), right = joint(frames[turn]!, 12);
      if (left != null) item['left_deg'] = decimal(left);
      if (right != null) item['right_deg'] = decimal(right);
      if (left != null && right != null) {
        final gap = decimal((left - right).abs());
        item['side_gap_deg'] = gap;
        if (gap != 0) item['short_side'] = left < right ? 'left' : 'right';
      }
    }

    if (exercise == 'squat_side') {
      final lean = _lean(frames[turn]!, side);
      if (lean != null) item['torso_deg'] = decimal(lean.abs());
    } else if (exercise == 'curl_side') {
      final a = _lean(frames[start]!, side), b = _lean(frames[turn]!, side);
      if (a != null && b != null) item['torso_deg'] = decimal((b - a).abs());
    }
    out.add(item);
  }
  return out;
}

Json _pattern(String id, List<Map> reps, {String? side, num? from, num? to}) =>
    {
      'id': id,
      'reps': [for (final r in reps) r['rep_id']],
      'side': side,
      'from': from,
      'to': to,
      'unit': _units[id],
    };

/// (last third, mean of the first third, mean of the last), or null if too short.
(List<Map>, num, num)? _trend(List<Map> reps, String key, Map rules) {
  final measured = _measured(reps, key);
  if (measured.length < rules['min_reps_for_trend']) return null;
  final third = measured.length ~/ 3;
  final last = measured.sublist(measured.length - third);
  return (last, _mean(measured.sublist(0, third), key), _mean(last, key));
}

/// Patterns over the rep measurements, in the contract's order.
List<Json> _findPatterns(List<Map> reps, Map cfg, Map rules) {
  final exercise = cfg['exercise'];
  final out = <Json>[];

  final evaluated = _measured(reps, 'side_gap_deg');
  final sides = <(String, List<Map>)>[];
  for (final side in ['left', 'right']) {
    final hits = [
      for (final r in evaluated)
        if (r['short_side'] == side &&
            r['side_gap_deg'] > cfg['experiment']['threshold_deg'])
          r,
    ];
    if (hits.length >= rules['min_side_reps'] &&
        hits.length / evaluated.length >= rules['min_side_share']) {
      sides.add((side, hits));
    }
  }
  if (sides.length == 1) {
    // Alternating sides are not one short side.
    final (side, hits) = sides.single;
    out.add(
      _pattern(
        'side_shorter',
        hits,
        side: side,
        to: _mean(hits, 'side_gap_deg'),
      ),
    );
  }

  for (final (id, key, sign, limit) in [
    ('deviation_grows', 'deviation_deg', 1, 'deviation_change_deg'),
    ('range_shorter', 'range_deg', -1, 'range_change_deg'),
  ]) {
    if (_trend(reps, key, rules) case (final last, final from, final to)) {
      if (decimal(sign * (to - from)) >= rules[limit]) {
        out.add(_pattern(id, last, from: from, to: to));
      }
    }
  }

  final torso = _measured(reps, 'torso_deg');
  if (exercise == 'curl_side' && torso.length >= 2) {
    final mean = _mean(torso, 'torso_deg');
    if (mean >= rules['torso_change_deg']) {
      out.add(_pattern('torso_moves', torso, to: mean));
    }
  }

  for (final phase in ['lowering', 'lifting']) {
    final measured = _measured(reps, '${phase}_ms');
    if (measured.length >= 2) {
      final mean = _mean(measured, '${phase}_ms');
      if (mean < rules['brief_${phase}_ms']) {
        out.add(_pattern('${phase}_brief', measured, to: mean));
      }
    }
  }

  for (final phase in ['lowering', 'lifting']) {
    if (_trend(reps, '${phase}_ms', rules) case (
      final last,
      final from,
      final to,
    )) {
      final change = (to - from).abs();
      if (change >= rules['min_tempo_change_ms'] &&
          change >= rules['tempo_change_ratio'] * from) {
        final id = '${phase}_${to < from ? 'faster' : 'slower'}';
        out.add(_pattern(id, last, from: from, to: to));
      }
    }
  }

  // Measurements `steady` needs: short_side is null when there is no gap.
  final needed = [
    'lowering_ms',
    'lifting_ms',
    'hold_ms',
    'range_deg',
    'deviation_deg',
    if (exercise == 'curl_side' || exercise == 'squat_side') 'torso_deg',
    if (exercise == 'shoulder_press_front') ...[
      'left_deg',
      'right_deg',
      'side_gap_deg',
    ],
  ];
  if (out.isEmpty &&
      reps.length >= rules['min_reps_for_trend'] &&
      reps.every((r) => needed.every((k) => r[k] != null))) {
    out.add(_pattern('steady', reps));
  }
  return out;
}

/// [frames] are the pixel bodies of the whole video, [side] as in Match and
/// [deviations] the value_deg of each cycle.
Coaching summarize(
  FrameMap frames,
  List<Cycle> cycles,
  int side,
  Map cfg,
  List<double?> deviations,
  Map rules,
) {
  final reps = _measureReps(frames, cycles, side, cfg, deviations, rules);
  return Coaching.parse({
    'version': rules['version'],
    'reps': reps,
    'patterns': _findPatterns(reps, cfg, rules),
  });
}

/// The first change against the previous set that exceeds its limit.
Pattern? comparePrevious(Coaching now, Coaching before, Map rules) {
  if (now.version != before.version) return null;
  List<Map> reps(Coaching c) => [for (final r in c.reps) r.toJson()];
  final current = reps(now), previous = reps(before);
  for (final (id, key, limit) in [
    ('previous_side_gap', 'side_gap_deg', 'deviation_change_deg'),
    ('previous_deviation', 'deviation_deg', 'deviation_change_deg'),
    ('previous_range', 'range_deg', 'range_change_deg'),
    ('previous_lowering', 'lowering_ms', 'min_tempo_change_ms'),
  ]) {
    final a = _measured(previous, key), b = _measured(current, key);
    if (a.isEmpty || b.isEmpty) continue;
    final from = _mean(a, key), to = _mean(b, key);
    final ms = key.endsWith('_ms');
    final change = ms ? (to - from).abs() : decimal((to - from).abs());
    if (change > rules[limit] &&
        (!ms || change > rules['tempo_change_ratio'] * from)) {
      return (
        id: id,
        reps: const [],
        side: null,
        from: from.toDouble(),
        to: to.toDouble(),
        unit: ms ? 'ms' : 'deg',
      );
    }
  }
  return null;
}
