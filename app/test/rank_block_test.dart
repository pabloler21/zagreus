import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zagreus/coaching.dart';
import 'package:zagreus/history.dart';
import 'package:zagreus/main.dart';
import 'package:zagreus/rank.dart';
import 'package:zagreus/rank_block.dart';
import 'package:zagreus/result.dart';
import 'package:zagreus/session.dart';
import 'package:zagreus/style.dart';

import 'bench_ui_test.dart' show bench, screen, tap, unsure;
import 'capture_test.dart' show FakeCamera;

const full = Profile(weightKg: 80, age: 30, sex: 'male');

/// Two bench reps, complete unless [short].
Coaching measured({bool short = false, int version = 2}) => Coaching.parse({
  'version': version,
  'reps': [
    for (var i = 1; i <= 2; i++)
      RepEvidence(
        repId: i,
        faults: version == 2
            ? const {
                'bench_return_drift': 1.0,
                'short_range': 1.0,
                'incomplete_extension': 1.0,
              }
            : const {},
        flags: short ? const ['short_range'] : const [],
      ).toJson(),
  ],
  'patterns': [],
});

Entry set_({
  Load? load = (kg: 75, perSide: false),
  Coaching? coaching,
  bool unmeasured = false,
}) => Entry(
  DateTime.utc(2026),
  'bench_side',
  2,
  9.5,
  id: 'a',
  load: load,
  coaching: unmeasured ? null : coaching ?? measured(),
);

class Broken extends History {
  @override
  Future<Profile> profile() async => throw StateError('unreadable');
}

class CoachedBench implements Analyzer {
  Report get report => Report.parse(
    bench()
      ..remove('replay')
      ..['coaching'] = {
        'version': 2,
        'reps': [for (final r in measured().reps) r.toJson()],
        'patterns': <Object>[],
      },
  );
  @override
  Future<Report> analyze(
    String path,
    void Function(String) progress, {
    String? exercise,
  }) async => report;
  @override
  Future<Report> choose(String exercise) async => report;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(rootBundle.clear);

  const ask = '¿Cuánto levantaste?';
  const complete = 'Completá tus datos para ver tu rango';
  const noReps =
      'Ninguna repetición completa: esta serie no suma para tu rango.';
  const total = 'El rango necesita los kilos en total, con la barra.';
  const heavy = 'El rango toma hasta 600 kg.';
  const yours = 'Tu rango en press de banca';

  Future<History> stored(
    Entry entry, [
    Profile profile = full,
    History? into,
  ]) async {
    final history = into ?? History();
    if (into is! Broken) await history.setProfile(profile);
    await history.save(entry);
    return history;
  }

  var edits = 0;
  Future<void> block(
    WidgetTester t,
    History history,
    Entry entry, {
    Size size = const Size(390, 844),
    double scale = 1,
  }) async {
    screen(t, size);
    await t.pumpWidget(
      MaterialApp(
        theme: night,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            padding: page,
            child: RankBlock(history, entry, 'Press de banca', () => edits++),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  testWidgets('a set that counts shows the rank and the load', (t) async {
    final handle = t.ensureSemantics();
    final entry = set_();
    await block(t, await stored(entry), entry);
    expect(find.text(yours), findsOneWidget);
    expect(find.byType(RankView), findsOneWidget);
    expect(t.getSemantics(find.text(yours)), isSemantics(isLiveRegion: true));
    await tap(t, '75 kg en total · Editar');
    expect(edits, 1);
    handle.dispose();
  });

  testWidgets('a set that does not count says why', (t) async {
    final handle = t.ensureSemantics();
    for (final (entry, texts) in [
      (
        set_(coaching: measured(short: true)),
        [noReps, '75 kg en total · Editar'],
      ),
      (set_(load: null), [ask]),
      (set_(load: (kg: 30, perSide: true)), [total, '30 kg por lado · Editar']),
      (
        set_(load: (kg: 601, perSide: false)),
        [heavy, '601 kg en total · Editar'],
      ),
    ]) {
      await block(t, await stored(entry), entry);
      for (final text in texts) {
        expect(find.text(text), findsOneWidget);
      }
      if (texts.length == 2) {
        expect(
          t.getSemantics(find.text(texts.first)),
          isSemantics(isLiveRegion: true),
        );
      }
      expect(find.byType(RankView), findsNothing);
      await t.pumpWidget(const SizedBox());
    }
    handle.dispose();
  });

  testWidgets('other asks which table to compare with', (t) async {
    final history = History()
      ..setProfile(const Profile(weightKg: 80, age: 30, sex: 'other'));
    await history.save(set_());
    await block(t, history, set_());
    await tap(t, 'Completá tus datos para ver tu rango');
    await tap(t, 'Sin indicar');
    await t.tap(find.text('Mujeres').last);
    await t.pumpAndSettle();
    await tap(t, 'Guardar perfil');
    expect((await history.profile()).sex, 'other_female');
    expect(find.byType(RankView), findsOneWidget);
  });

  testWidgets('without measurements, minor or failing it is the load button', (
    t,
  ) async {
    for (final (entry, history) in [
      (set_(unmeasured: true), History()),
      (set_(coaching: measured(version: 1)), History()),
      (set_(), History()..setProfile(const Profile(age: 17))),
      (set_(), Broken()),
    ]) {
      await history.save(entry);
      await block(t, history, entry);
      expect(find.text('75 kg en total · Editar'), findsOneWidget);
      expect(find.byType(Text), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    }
  });

  testWidgets('the rank appears after adding the kilos', (t) async {
    final entry = set_(load: null);
    final history = await stored(entry);
    await block(t, history, entry);
    await history.setLoad('a', (kg: 75, perSide: false));
    await block(t, history, (await history.find('a'))!);
    expect(find.byType(RankView), findsOneWidget);
    expect(find.text(ask), findsNothing);
  });

  testWidgets('the rank appears after completing the profile', (t) async {
    final entry = set_();
    final history = await stored(entry, const Profile(weightKg: 80));
    await block(t, history, entry);
    await tap(t, complete);
    expect(find.text('Tus datos'), findsOneWidget);
    await history.setProfile(full);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.byType(RankView), findsOneWidget);
    expect(find.text(complete), findsNothing);
  });

  testWidgets('every state fits 320 px with text at 200 %', (t) async {
    for (final (entry, profile) in [
      (set_(), full),
      (set_(coaching: measured(short: true)), full),
      (set_(load: null), full),
      (set_(load: (kg: 30, perSide: true)), full),
      (set_(load: (kg: 601, perSide: false)), full),
      (set_(), const Profile()),
    ]) {
      await block(
        t,
        await stored(entry, profile),
        entry,
        size: const Size(320, 568),
        scale: 2,
      );
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a recorded set of a ranked exercise gets the block', (t) async {
    final history = History();
    await history.setProfile(full);
    screen(t, const Size(390, 3000));
    await t.pumpWidget(
      MaterialApp(
        theme: night,
        home: Capture(
          recorder: FakeCamera(),
          analyzer: CoachedBench(),
          history: history,
        ),
      ),
    );
    await t.pumpAndSettle();
    await unsure(t);
    await tap(t, 'Empezar a grabar');
    await tap(t, 'Terminar serie');
    await tap(t, 'Press de banca');
    expect(find.byType(RankBlock), findsOneWidget);
    expect(find.text('Agregar carga'), findsNothing);
    await tap(t, ask);
    await t.enterText(find.byType(TextField), '75');
    await tap(t, 'Guardar carga');
    expect(find.text(yours), findsOneWidget);
    expect(find.text('75 kg en total · Editar'), findsOneWidget);
    // Between the strip and the score.
    expect(
      t.getTopLeft(find.text(yours)).dy,
      lessThan(t.getTopLeft(find.text('Nota experimental')).dy),
    );
    expect(find.byType(Result), findsOneWidget);
  });
}
