import 'dart:convert';
import 'dart:math';

import 'session.dart';

class Profile {
  final double? heightCm, weightKg;
  final DateTime? weighedAt;
  final int? age;
  final String? sex;
  const Profile({
    this.heightCm,
    this.weightKg,
    this.weighedAt,
    this.age,
    this.sex,
  });

  Json toRow() => {
    'height_cm': heightCm,
    'weight_kg': weightKg,
    'weighed_at': weighedAt?.toUtc().toIso8601String(),
    'age': age,
    'sex': sex,
  };
  factory Profile.parse(Json data) => Profile(
    heightCm: (data['height_cm'] as num?)?.toDouble(),
    weightKg: (data['weight_kg'] as num?)?.toDouble(),
    weighedAt: DateTime.tryParse(data['weighed_at'] ?? ''),
    age: data['age'],
    sex: data['sex'],
  );
}

typedef Load = ({double kg, bool perSide});
typedef Interval = ({int start, int turn, int end});

class Entry {
  final DateTime date;
  final String exercise;
  final int reps;
  final double? score;
  final String id;
  final bool manual;
  final Load? load;
  final List<Interval> times;
  String get summary {
    final count = '$reps ${reps == 1 ? "rep" : "reps"}';
    return manual ? count : '$count  ·  ${score?.toStringAsFixed(1) ?? "—"}';
  }

  String get loadLabel => load == null
      ? 'Agregar carga'
      : '${load!.kg} kg ${load!.perSide ? "por lado" : "en total"} · Editar';
  static final _random = Random.secure();

  Entry(
    this.date,
    this.exercise,
    this.reps,
    this.score, {
    String? id,
    this.manual = false,
    this.load,
    this.times = const [],
  }) : id =
           id ??
           List.generate(
             16,
             (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
           ).join();

  factory Entry.fromReport(Report report) {
    final times = <Interval>[];
    for (final r in report.raw['reps']) {
      final a = r['start_ms'], b = r['turn_ms'], c = r['end_ms'];
      if (a is! int ||
          b is! int ||
          c is! int ||
          a < 0 ||
          a >= b ||
          b >= c ||
          (times.isNotEmpty && a < times.last.end)) {
        times.clear();
        break;
      }
      times.add((start: a, turn: b, end: c));
    }
    return Entry(
      DateTime.now().toUtc(),
      report.exercise!,
      report.reps.length,
      report.score,
      times: times,
    );
  }

  int? get activeMs => times.isEmpty || times.length != reps
      ? null
      : times.fold<int>(0, (total, t) => total + t.end - t.start);

  String? get tempo {
    final ms = activeMs;
    if (ms == null) return null;
    return '${(ms / 1000).toStringAsFixed(1)} s en movimiento · ${(ms / 1000 / reps).toStringAsFixed(1)} s/rep';
  }

  Entry withLoad(Load? value) => Entry(
    date,
    exercise,
    reps,
    score,
    id: id,
    manual: manual,
    times: times,
    load: value,
  );

  Json toJson() => {
    'id': id,
    'date': date.toUtc().toIso8601String(),
    'exercise': exercise,
    'reps': reps,
    'score': score,
    if (manual) 'manual': 1,
    if (load != null) ...{
      'load_kg': load!.kg,
      'per_side': load!.perSide ? 1 : 0,
    },
    if (times.isNotEmpty)
      'times': jsonEncode([
        for (final t in times) [t.start, t.turn, t.end],
      ]),
  };

  factory Entry.parse(Json data) => Entry(
    DateTime.parse(data['date']),
    data['exercise'],
    data['reps'],
    (data['score'] as num?)?.toDouble(),
    id: data['id'],
    manual: data['manual'] == 1,
    load: data['load_kg'] == null
        ? null
        : (
            kg: (data['load_kg'] as num).toDouble(),
            perSide: data['per_side'] == 1,
          ),
    times: [
      if (data['times'] != null)
        for (final t in jsonDecode(data['times']))
          (start: t[0] as int, turn: t[1] as int, end: t[2] as int),
    ],
  );
}

class History {
  final _rows = <Entry>[];
  Profile _profile = const Profile();
  Future<Profile> profile() async => _profile;
  Future<void> setProfile(Profile profile) async => _profile = profile;
  Future<void> save(Entry item) async => _rows.insert(0, item);
  Future<void> setLoad(String id, Load? load) async {
    final i = _rows.indexWhere((e) => e.id == id);
    if (i < 0) throw StateError('Missing set');
    _rows[i] = _rows[i].withLoad(load);
  }

  Future<List<Entry>> all() async => List.unmodifiable(_rows);
  Future<Entry?> find(String id) async =>
      _rows.where((e) => e.id == id).firstOrNull;
  Future<void> clear() async => _rows.clear();
}
