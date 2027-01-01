import 'dart:math';

import 'cycles.dart';
import 'measures.dart';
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

/// A version 2 pattern about one fault of the card: `fault_grows.<fault id>`.
final _compound = RegExp(r'^fault_(always|some|grows)\.(.+)$');

class RepEvidence {
  final int repId;
  final int? loweringMs, liftingMs, holdMs;
  final double? rangeDeg, deviationDeg, leftDeg, rightDeg, sideGapDeg, torsoDeg;
  final String? shortSide;

  /// The card's three measured faults and those past their limit. Empty in the
  /// sets stored as version 1.
  final Map<String, double?> faults;
  final List<String> flags;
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
    this.faults = const {},
    this.flags = const [],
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
    if (faults.isNotEmpty) ...{'faults': faults, 'flags': flags},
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
    if (version != 1 && version != 2) throw invalid;
    final keys = [
      ...const RepEvidence(repId: 0).toJson().keys,
      if (version == 2) ...['faults', 'flags'],
    ];
    List<String>? ids; // the card's faults, the same in every rep
    final reps = <RepEvidence>[];
    for (final item in list(data['reps'])) {
      final r = object(item, keys);
      if (r['rep_id'] != reps.length + 1) throw invalid;
      final faults = <String, double?>{};
      var flags = const <String>[];
      if (version == 2) {
        final values = r['faults'];
        if (values is! Map || values.isEmpty) throw invalid;
        for (final MapEntry(:key, :value) in values.entries) {
          if (key is! String) throw invalid;
          faults[key] = number(value);
        }
        ids ??= faults.keys.toList();
        final found = list(r['flags']);
        // Known, measured, not repeated and in card order.
        final expected = [
          for (final id in ids)
            if (found.contains(id) && faults[id] != null) id,
        ];
        if (faults.length != ids.length ||
            !ids.every(faults.containsKey) ||
            found.length != expected.length ||
            Iterable.generate(found.length)
                .any((i) => found[i] != expected[i])) {
          throw invalid;
        }
        flags = expected;
      }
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
          faults: faults,
          flags: flags,
        ),
      );
    }
    final patterns = <Pattern>[];
    for (final item in list(data['patterns'])) {
      final p = object(item, ['id', 'reps', 'side', 'from', 'to', 'unit']);
      final id = p['id'];
      final found = list(p['reps']);
      final compound = id is String ? _compound.firstMatch(id) : null;
      final from = number(p['from']), to = number(p['to']);
      if ((compound == null
              ? !_units.containsKey(id) || p['unit'] != _units[id]
              : !(ids?.contains(compound[2]) ?? false) ||
                    !const {'deg', 'ms', 'ratio'}.contains(p['unit'])) ||
          patterns.any((other) => other.id == id) ||
          found.isEmpty ||
          found.toSet().length != found.length ||
          found.any((n) => n is! int || n < 1 || n > reps.length) ||
          (side(p['side']) != null) != (id == 'side_shorter') ||
          (from != null) != (_trends.contains(id) || compound?[1] == 'grows') ||
          (to != null) != (id != 'steady')) {
        throw invalid;
      }
      patterns.add((
        id: id,
        reps: found.cast<int>().toList(),
        side: p['side'],
        from: from,
        to: to,
        unit: p['unit'],
      ));
    }
    return Coaching._(version, reps, patterns);
  }
}

List<Map> _measured(List<Map> reps, String key) => [
  for (final r in reps)
    if (r[key] != null) r,
];

/// Rounded like its unit. A plain loop, as in Python.
num _mean(List<Map> reps, String key, String unit) {
  var sum = 0.0;
  for (final r in reps) {
    sum += r[key] as num;
  }
  return rounded(sum / reps.length, unit);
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

List<Json> _measureReps(
  FrameMap frames,
  List<Cycle> cycles,
  int side,
  Map cfg,
  List<double?> deviations,
  Map rules,
) {
  final signal = cfg['signal'] as Map;
  final joint = cfg['rep_signal']['joint'] as String;
  final faults = (cfg['faults'] as List).cast<Map>();
  final raw = {
    for (final e in frames.entries) e.key: jointAngle(e.value, joint, side),
  };
  // The same smoothed signal the reps were counted on.
  final v = {
    for (final group in segments([
      for (final e in raw.entries) (e.key, e.value),
    ], signal))
      for (final (t, value) in smooth(group, signal['smooth_window_ms']))
        t: value,
  };
  final first = cfg['first_phase'] as String;
  final second = first == 'lowering' ? 'lifting' : 'lowering';

  final out = <Json>[];
  for (final (i, cycle) in cycles.indexed) {
    final (start, turn, end) = cycle;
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

    if (cfg['rep_signal']['side'] == 'both_mean') {
      final left = jointAngle(frames[turn]!, joint, 0);
      final right = jointAngle(frames[turn]!, joint, 1);
      if (left != null) item['left_deg'] = decimal(left);
      if (right != null) item['right_deg'] = decimal(right);
      if (left != null && right != null) {
        final gap = decimal((left - right).abs());
        item['side_gap_deg'] = gap;
        if (gap != 0) {
          // The side that went less far from where the rep starts.
          final largerLeft = left > right;
          final fromMax = cfg['rep_signal']['rep_starts_at'] == 'max';
          item['short_side'] = largerLeft == fromMax ? 'left' : 'right';
        }
      }
    }

    final values = <String, num?>{faults.first['id']: deviations[i]};
    for (final fault in faults.skip(1)) {
      if (fault['measure'] == 'lifting_ms') {
        values[fault['id']] = item['lifting_ms']; // a phase, measured above
        continue;
      }
      final value = measureFault(frames, cfg, fault, cycle, side);
      values[fault['id']] = value == null
          ? null
          : rounded(value, unitOf(fault['measure']));
    }
    final torso = faults
        .where(
          (f) =>
              f['measure'] == 'trunk' &&
              (f['at'] == 'turn' || f['at'] == 'change'),
        )
        .firstOrNull;
    item['torso_deg'] = torso == null ? null : values[torso['id']];
    item['faults'] = values;
    item['flags'] = [
      for (final f in faults)
        if (values[f['id']] case final value?)
          if (excess(value, f) > 0) f['id'],
    ];
    out.add(item);
  }
  return out;
}

Json _pattern(
  String id,
  List<Map> reps, {
  String? unit,
  String? side,
  num? from,
  num? to,
}) => {
  'id': id,
  'reps': [for (final r in reps) r['rep_id']],
  'side': side,
  'from': from,
  'to': to,
  'unit': unit ?? _units[id],
};

/// (last third, mean of the first third, mean of the last), or null if too short.
(List<Map>, num, num)? _trend(
  List<Map> reps,
  String key,
  String unit,
  Map rules,
) {
  final measured = _measured(reps, key);
  if (measured.length < rules['min_reps_for_trend']) return null;
  final third = measured.length ~/ 3;
  final last = measured.sublist(measured.length - third);
  return (
    last,
    _mean(measured.sublist(0, third), key, unit),
    _mean(last, key, unit),
  );
}

/// Patterns over the rep measurements, in the contract's order.
List<Json> _findPatterns(List<Map> reps, Map cfg, Map rules) {
  final faults = (cfg['faults'] as List).cast<Map>();
  final both = cfg['rep_signal']['side'] == 'both_mean';
  // The reps with a value of each fault, under its id.
  final columns = <String, List<Map>>{
    for (final f in faults)
      f['id']: [
        for (final r in reps)
          if (r['faults'][f['id']] != null)
            {'rep_id': r['rep_id'], 'value': r['faults'][f['id']]},
      ],
  };

  final growth = <String, Json>{};
  final first = faults.first;
  if (_trend(reps, 'deviation_deg', 'deg', rules) case (
    final last,
    final from,
    final to,
  )) {
    final sign = first['flag'] == 'above' ? 1 : -1;
    if (decimal(sign * (to - from)) >= rules['deviation_change_deg']) {
      growth[first['id']] = _pattern(
        'deviation_grows',
        last,
        from: from,
        to: to,
      );
    }
  }
  for (final fault in faults.skip(1)) {
    final String id = fault['id'];
    final unit = unitOf(fault['measure']);
    if (_trend(columns[id]!, 'value', unit, rules) case (
      final last,
      final from,
      final to,
    )) {
      final worse = switch (fault['flag']) {
        'outside' => excess(to, fault) - excess(from, fault),
        'above' => to - from,
        _ => from - to,
      };
      if (rounded(worse, unit) >= fault['grows']) {
        growth[id] = _pattern(
          'fault_grows.$id',
          last,
          unit: unit,
          from: from,
          to: to,
        );
      }
    }
  }

  final shorter = <Json>[];
  final gap = faults.where((f) => f['measure'] == 'side_gap').firstOrNull;
  if (gap != null) {
    final evaluated = _measured(reps, 'side_gap_deg');
    final sides = <(String, List<Map>)>[];
    for (final side in ['left', 'right']) {
      final hits = [
        for (final r in reps)
          if (r['short_side'] == side && r['side_gap_deg'] > gap['limit']) r,
      ];
      if (hits.length >= rules['min_side_reps'] &&
          hits.length / evaluated.length >= rules['min_side_share']) {
        sides.add((side, hits));
      }
    }
    if (sides.length == 1) {
      // Alternating sides are not one short side.
      final (side, hits) = sides.single;
      shorter.add(
        _pattern(
          'side_shorter',
          hits,
          side: side,
          to: _mean(hits, 'side_gap_deg', 'deg'),
        ),
      );
    }
  }

  final ranges = <Json>[];
  if (_trend(reps, 'range_deg', 'deg', rules) case (
    final last,
    final from,
    final to,
  )) {
    if (decimal(from - to) >= rules['range_change_deg']) {
      ranges.add(_pattern('range_shorter', last, from: from, to: to));
    }
  }

  final torso = <Json>[];
  final leaning = _measured(reps, 'torso_deg');
  if (faults.any((f) => f['twin'] == 'torso_moves') && leaning.length >= 2) {
    final mean = _mean(leaning, 'torso_deg', 'deg');
    if (mean >= rules['torso_change_deg']) {
      torso.add(_pattern('torso_moves', leaning, to: mean));
    }
  }

  final tempo = <Json>[];
  for (final phase in ['lowering', 'lifting']) {
    final measured = _measured(reps, '${phase}_ms');
    if (measured.length >= 2) {
      final mean = _mean(measured, '${phase}_ms', 'ms');
      if (mean < rules['brief_${phase}_ms']) {
        tempo.add(_pattern('${phase}_brief', measured, to: mean));
      }
    }
  }
  for (final phase in ['lowering', 'lifting']) {
    if (_trend(reps, '${phase}_ms', 'ms', rules) case (
      final last,
      final from,
      final to,
    )) {
      final change = (to - from).abs();
      if (change >= rules['min_tempo_change_ms'] &&
          change >= rules['tempo_change_ratio'] * from) {
        final id = '${phase}_${to < from ? 'faster' : 'slower'}';
        tempo.add(_pattern(id, last, from: from, to: to));
      }
    }
  }

  // A fault's twin already tells the same story.
  final told = {
    for (final p in [...shorter, ...torso, ...tempo]) p['id'],
  };
  final always = <Json>[], some = <Json>[];
  for (final fault in faults) {
    if (told.contains(fault['twin'])) continue;
    final String id = fault['id'];
    final unit = unitOf(fault['measure']);
    final evaluated = columns[id]!;
    final flagged = [
      for (final r in evaluated)
        if (excess(r['value'], fault) > 0) r,
    ];
    if (evaluated.length >= 2 && flagged.length == evaluated.length) {
      always.add(
        _pattern(
          'fault_always.$id',
          evaluated,
          unit: unit,
          to: _mean(evaluated, 'value', unit),
        ),
      );
    } else if (flagged.length >= rules['min_fault_reps'] &&
        flagged.length < evaluated.length &&
        !growth.containsKey(id)) {
      some.add(
        _pattern(
          'fault_some.$id',
          flagged,
          unit: unit,
          to: _mean(flagged, 'value', unit),
        ),
      );
    }
  }

  final out = <Json>[
    ...shorter,
    ...always,
    ...some,
    // deviation_grows (the first fault), then every fault_grows
    for (final f in faults) ?growth[f['id']],
    ...ranges,
    ...torso,
    ...tempo,
  ];

  // Measurements `steady` needs: short_side is null when there is no gap.
  final needed = [
    'lowering_ms',
    'lifting_ms',
    'hold_ms',
    'range_deg',
    if (both) ...['left_deg', 'right_deg', 'side_gap_deg'],
  ];
  if (out.isEmpty &&
      reps.length >= rules['min_reps_for_trend'] &&
      reps.every(
        (r) =>
            needed.every((k) => r[k] != null) &&
            (r['faults'] as Map).values.every((v) => v != null),
      )) {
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

/// The first change against the previous set that exceeds its limit. Both
/// versions share the compared measurements.
Pattern? comparePrevious(Coaching now, Coaching before, Map rules) {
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
    final ms = key.endsWith('_ms');
    final unit = ms ? 'ms' : 'deg';
    final from = _mean(a, key, unit), to = _mean(b, key, unit);
    final change = ms ? (to - from).abs() : decimal((to - from).abs());
    if (change > rules[limit] &&
        (!ms || change > rules['tempo_change_ratio'] * from)) {
      return (
        id: id,
        reps: const [],
        side: null,
        from: from.toDouble(),
        to: to.toDouble(),
        unit: unit,
      );
    }
  }
  return null;
}
