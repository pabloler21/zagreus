import 'package:flutter_test/flutter_test.dart';
import 'package:zagreus/coaching.dart';
import 'package:zagreus/standings.dart';
import 'package:zagreus/workout.dart';

const profile = Profile(weightKg: 80, age: 30, sex: 'male');

/// Five reps, the first [short] of them not complete.
Coaching measured({int short = 0}) => Coaching.parse({
  'version': 2,
  'reps': [
    for (var i = 1; i <= 5; i++)
      RepEvidence(
        repId: i,
        faults: const {'short_squat': 1.0, 'short_range': 1.0},
        flags: i <= short ? const ['short_squat', 'short_range'] : const [],
      ).toJson(),
  ],
  'patterns': [],
});

Entry set_(
  String id, {
  String exercise = 'squat_side',
  Load? load = (kg: 100, perSide: false),
  bool manual = false,
  int short = 0,
  bool unmeasured = false,
}) => Entry(
  DateTime.utc(2026),
  exercise,
  5,
  null,
  id: id,
  manual: manual,
  load: load,
  coaching: unmeasured ? null : measured(short: short),
);

Future<History> historyOf(List<Entry> entries, [Profile p = profile]) async {
  final history = History();
  await history.setProfile(p);
  for (final e in entries) {
    await history.save(e);
  }
  return history;
}

class BrokenMarks extends History {
  @override
  Future<void> setMark(Entry read, RankMark mark) async =>
      throw StateError('disk');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'the best set of each exercise gets a stored mark and a place',
    () async {
      final history = await historyOf([
        set_('best'),
        set_('light', load: (kg: 60, perSide: false)),
      ]);
      final found = await loadStandings(history);
      final scale = found.scale;
      final kg = scale.estimateMax(100, 5);
      final reference = scale.referenceKg('squat_side', 'male', 80, 30);
      expect((await history.find('best'))!.mark, (
        strengthKg: kg,
        referenceKg: reference,
      ));
      expect((await history.find('light'))!.mark, isNotNull);
      final place = scale.place(
        100 * kg / reference,
        strengthKg: kg,
        referenceKg: reference,
      );
      final squat = found.lifts['squat_side']!;
      expect((squat.id, squat.progress), (place.id, place.progress));
      expect(found.lifts.keys, unorderedEquals(scale.exercises));
      expect(found.lifts['deadlift'], isNull);
      expect(found.overall, isNull);
      expect(found.missing, isEmpty);
      expect(found.minor, isFalse);
    },
  );

  test('only complete reps count for the estimate', () async {
    final history = await historyOf([set_('a', short: 2)]);
    final found = await loadStandings(history);
    expect(
      (await history.find('a'))!.mark!.strengthKg,
      found.scale.estimateMax(100, 3),
    );
  });

  test('the overall is the mean of the three, once all are there', () async {
    final history = await historyOf([
      set_('s'),
      set_('b', exercise: 'bench_side'),
      set_('d', exercise: 'deadlift'),
    ]);
    final found = await loadStandings(history);
    var sum = 0.0;
    for (final e in await history.all()) {
      sum += 100 * e.mark!.strengthKg / e.mark!.referenceKg;
    }
    final place = found.scale.place(sum / 3);
    expect(
      (found.overall!.id, found.overall!.progress),
      (place.id, place.progress),
    );
  });

  test('a stored mark outlives the profile, new sets ask for it', () async {
    final history = await historyOf([set_('old')]);
    await loadStandings(history);
    await history.setProfile(const Profile());
    await history.save(set_('new', load: (kg: 200, perSide: false)));
    final found = await loadStandings(history);
    expect(found.missing, ['weight', 'age', 'sex']);
    expect(found.lifts['squat_side'], isNotNull);
    expect(found.gap((await history.find('old'))!), isNull);
    expect(found.gap((await history.find('new'))!), RankGap.profile);
    expect((await history.find('new'))!.mark, isNull);
  });

  test('new kilos drop the mark and the next reading recomputes it', () async {
    final history = await historyOf([set_('a')]);
    await loadStandings(history);
    final first = (await history.find('a'))!.mark!;
    await history.setLoad('a', (kg: 120, perSide: false));
    expect((await history.find('a'))!.mark, isNull);
    await loadStandings(history);
    expect(
      (await history.find('a'))!.mark!.strengthKg,
      greaterThan(first.strengthKg),
    );
    // A reading that began with the old kilos arrives late.
    await history.setLoad('a', (kg: 50, perSide: false));
    await history.setMark(set_('a'), first);
    expect((await history.find('a'))!.mark, isNull);
  });

  test('a mistyped weight marks nothing', () async {
    final history = await historyOf([
      set_('a'),
    ], const Profile(weightKg: 8, age: 30, sex: 'male'));
    expect((await loadStandings(history)).missing, ['weight']);
    expect((await history.find('a'))!.mark, isNull);
  });

  test('other ranks with the table the person chose', () async {
    final history = await historyOf([
      set_('a'),
    ], const Profile(weightKg: 80, age: 30, sex: 'other'));
    final found = await loadStandings(history);
    expect(found.missing, ['table']);
    expect(found.gap(set_('a')), RankGap.profile);
    expect((await history.find('a'))!.mark, isNull);
    await history.setProfile(
      const Profile(weightKg: 80, age: 30, sex: 'other_female'),
    );
    await loadStandings(history);
    final women = await historyOf([
      set_('a'),
    ], const Profile(weightKg: 80, age: 30, sex: 'female'));
    await loadStandings(women);
    expect((await history.find('a'))!.mark, isNotNull);
    expect((await history.find('a'))!.mark, (await women.find('a'))!.mark);
  });

  test('under 18 there are no ranks and nothing is stored', () async {
    final history = await historyOf([set_('old')]);
    await loadStandings(history);
    await history.setProfile(
      const Profile(weightKg: 80, age: 17, sex: 'female'),
    );
    await history.save(set_('new'));
    final found = await loadStandings(history);
    expect(found.minor, isTrue);
    expect(found.lifts.values, everyElement(isNull));
    expect(found.overall, isNull);
    expect((await history.find('new'))!.mark, isNull);
    for (final e in await history.all()) {
      expect(found.gap(e), RankGap.minor);
    }
    // 18 is enough.
    await history.setProfile(const Profile(weightKg: 80, age: 18, sex: 'male'));
    expect((await loadStandings(history)).minor, isFalse);
    expect((await history.find('new'))!.mark, isNotNull);
  });

  test('why a set does not count', () async {
    final cases = {
      set_('manual', manual: true): RankGap.reps,
      set_('unmeasured', unmeasured: true): RankGap.reps,
      set_('short', short: 5): RankGap.reps,
      set_('empty', load: null): RankGap.load,
      set_('zero', load: (kg: 0, perSide: false)): RankGap.load,
      set_('side', load: (kg: 700, perSide: true)): RankGap.perSide,
      set_('heavy', load: (kg: 600.5, perSide: false)): RankGap.tooHeavy,
      set_('limit', load: (kg: 600, perSide: false)): null,
    };
    final history = await historyOf(cases.keys.toList());
    final found = await loadStandings(history);
    for (final MapEntry(key: entry, value: gap) in cases.entries) {
      expect(found.gap(entry), gap, reason: entry.id);
      expect(
        (await history.find(entry.id))!.mark,
        gap == null ? isNotNull : isNull,
        reason: entry.id,
      );
    }
  });

  test('a mark that cannot be stored still counts for this reading', () async {
    final history = BrokenMarks();
    await history.setProfile(profile);
    await history.save(set_('a'));
    final found = await loadStandings(history);
    expect(found.lifts['squat_side'], isNotNull);
  });

  test('a mark is stored whole or not at all', () {
    final row = set_('a').withMark((strengthKg: 1, referenceKg: 2)).toJson();
    expect(Entry.parse(row).mark, (strengthKg: 1.0, referenceKg: 2.0));
    for (final key in ['strength_kg', 'reference_kg']) {
      expect(Entry.parse({...row}..remove(key)).mark, isNull);
    }
  });
}
