import 'dart:convert';
import 'dart:math';

import 'coach.dart';
import 'coaching.dart';
import 'session.dart';

class Profile {
  final double? heightCm, weightKg;
  final DateTime? weighedAt;
  final int? age;

  /// female, male or other. Who answers other may add the table to compare
  /// with: other_female, other_male.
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

  /// The table of the rank, null until one is known.
  String? get table => switch (sex) {
    'female' || 'other_female' => 'female',
    'male' || 'other_male' => 'male',
    _ => null,
  };

  /// What a person can weigh and live: outside it, a typing mistake.
  static const heights = (100, 250), weights = (30, 300), ages = (1, 120);

  factory Profile.parse(Json data) => Profile(
    heightCm: (data['height_cm'] as num?)?.toDouble(),
    weightKg: (data['weight_kg'] as num?)?.toDouble(),
    weighedAt: DateTime.tryParse(data['weighed_at'] ?? ''),
    age: data['age'],
    sex: data['sex'],
  );
}

enum Goal { strength, muscle, technique }

/// 75 or 12,5, never 75.0.
String decimalText(double? value) =>
    value?.toString().replaceFirst(RegExp(r'\.0$'), '').replaceAll('.', ',') ??
    '';

typedef Load = ({double kg, bool perSide});

/// The estimated max of a set and the reference it was compared with.
typedef RankMark = ({double strengthKg, double referenceKg});
typedef Interval = ({int start, int turn, int end});

class Entry {
  final DateTime date;
  final String exercise;
  final int reps;
  final double? score;
  final String id;
  final bool manual;
  final Load? load;

  /// Kept once computed: a later change of profile does not move it.
  final RankMark? mark;
  final List<Interval> times;

  /// Rep measurements and patterns, never body points.
  final Coaching? coaching;

  /// "75 kg" or "12,5 kg por lado".
  String? get loadText {
    if (load == null) return null;
    return '${decimalText(load!.kg)} kg${load!.perSide ? ' por lado' : ''}';
  }

  String get loadLabel => load == null
      ? 'Agregar carga'
      : '$loadText${load!.perSide ? '' : ' en total'} · Editar';
  static final _random = Random.secure();

  Entry(
    this.date,
    this.exercise,
    this.reps,
    this.score, {
    String? id,
    this.manual = false,
    this.load,
    this.mark,
    this.times = const [],
    this.coaching,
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
      coaching: report.coaching,
    );
  }

  int? get activeMs => times.isEmpty || times.length != reps
      ? null
      : times.fold<int>(0, (total, t) => total + t.end - t.start);

  String? get tempo {
    final ms = activeMs;
    if (ms == null) return null;
    return '${formatDecimal(ms / 1000)} s en movimiento · ${formatDecimal(ms / 1000 / reps)} s/rep';
  }

  /// A mark belongs to the kilos it was computed with, so it goes with them.
  Entry withLoad(Load? value) => _with(value, null);

  Entry withMark(RankMark value) => _with(load, value);

  Entry _with(Load? load, RankMark? mark) => Entry(
    date,
    exercise,
    reps,
    score,
    id: id,
    manual: manual,
    times: times,
    load: load,
    mark: mark,
    coaching: coaching,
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
    if (mark != null) ...{
      'strength_kg': mark!.strengthKg,
      'reference_kg': mark!.referenceKg,
    },
    if (times.isNotEmpty)
      'times': jsonEncode([
        for (final t in times) [t.start, t.turn, t.end],
      ]),
    if (coaching != null) 'coaching': jsonEncode(coaching!.toJson()),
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
    mark: data['strength_kg'] == null || data['reference_kg'] == null
        ? null
        : (
            strengthKg: (data['strength_kg'] as num).toDouble(),
            referenceKg: (data['reference_kg'] as num).toDouble(),
          ),
    times: [
      if (data['times'] != null)
        for (final t in jsonDecode(data['times']))
          (start: t[0] as int, turn: t[1] as int, end: t[2] as int),
    ],
    coaching: _coaching(data['coaching']),
  );

  /// An unreadable value only loses the evidence, never the history list.
  static Coaching? _coaching(Object? stored) {
    if (stored == null) return null;
    try {
      return Coaching.parse(jsonDecode(stored as String));
    } catch (_) {
      return null;
    }
  }
}

class History {
  final _rows = <Entry>[];
  Profile _profile = const Profile();
  Future<Profile> profile() async => _profile;
  Future<void> setProfile(Profile profile) async => _profile = profile;

  Goal? _goal;
  bool _shareHistory = false, _coachAccepted = false;
  Future<Goal?> goal() async => _goal;
  Future<void> setGoal(Goal? goal) async => _goal = goal;
  Future<bool> shareHistory() async => _shareHistory;
  Future<void> setShareHistory(bool value) async => _shareHistory = value;
  Future<bool> coachAccepted() async => _coachAccepted;
  Future<void> acceptCoach() async => _coachAccepted = true;

  /// The latest measured set of the same exercise before [current].
  Future<Entry?> previous(Entry current) async {
    Entry? found;
    for (final e in await all()) {
      if (e.id != current.id &&
          !e.manual &&
          e.exercise == current.exercise &&
          e.coaching != null &&
          e.date.isBefore(current.date) &&
          (found == null || e.date.isAfter(found.date))) {
        found = e;
      }
    }
    return found;
  }

  Future<void> save(Entry item) async => _rows.insert(0, item);
  Future<void> setLoad(String id, Load? load) async {
    final i = _rows.indexWhere((e) => e.id == id);
    if (i < 0) throw StateError('Missing set');
    _rows[i] = _rows[i].withLoad(load);
  }

  /// Marks [read] unless its kilos changed, or it got a mark, since then.
  Future<void> setMark(Entry read, RankMark mark) async {
    final i = _rows.indexWhere((e) => e.id == read.id);
    if (i >= 0 && _rows[i].mark == null && _rows[i].load == read.load) {
      _rows[i] = _rows[i].withMark(mark);
    }
  }

  Future<List<Entry>> all() async => List.unmodifiable(_rows);
  Future<Entry?> find(String id) async =>
      _rows.where((e) => e.id == id).firstOrNull;
  Future<void> clear() async => _rows.clear();
}
