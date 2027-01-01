import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yaml/yaml.dart';
import 'package:zagreus/catalog.dart';
import 'package:zagreus/exercise_page.dart';
import 'package:zagreus/history.dart';
import 'package:zagreus/offline.dart';
import 'package:zagreus/pose_track.dart';
import 'package:zagreus/style.dart';

import 'bench_ui_test.dart' show screen, tap, until;

final figure = find.byWidgetPredicate(
  (w) => w is CustomPaint && w.painter is Skeleton,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Map<String, Exercise> catalog;
  late History history;
  setUpAll(() async => catalog = await loadCatalog());
  setUp(() {
    rootBundle.clear();
    history = History();
  });

  Future<void> card(
    WidgetTester t,
    Exercise exercise, {
    Size size = const Size(390, 880),
    double scale = 1,
    bool still = true,
  }) async {
    screen(t, size);
    await t.pumpWidget(
      MaterialApp(
        key: ValueKey(exercise.id),
        theme: night,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale),
            disableAnimations: still,
          ),
          child: child!,
        ),
        home: ExercisePage(history, exercise),
      ),
    );
    await until(t, figure);
  }

  int shownAt(WidgetTester t) =>
      (t.widget<CustomPaint>(figure).painter as Skeleton).time;

  testWidgets('every card says how to film, what is looked at and what to do', (
    t,
  ) async {
    for (final e in catalog.values) {
      await card(t, e);
      final tips = await loadTips(e.id);
      expect(tips, hasLength(3), reason: e.id);
      for (final text in [
        e.name,
        'Experimental',
        'CÁMARA',
        e.view,
        e.guide,
        'QUÉ VAMOS A MIRAR',
        ...tips,
        'Ejemplo del movimiento',
        'Abrir cámara',
        'Ver informe de ejemplo',
        'Registrar serie a mano',
      ]) {
        expect(
          find.text(text.replaceFirst('Experimental', 'EXPERIMENTAL')),
          findsOneWidget,
          reason: '${e.id}: $text',
        );
      }
      expect(figure, findsOneWidget, reason: e.id);
      expect(find.textContaining('correct'), findsNothing, reason: e.id);
      expect(t.takeException(), isNull, reason: e.id);
    }
  });

  testWidgets('the figure loops one repetition', (t) async {
    await card(t, catalog['squat_side']!, still: false);
    final report = await example('move_squat_side', exercise: 'squat_side');
    final rep = report.reps[report.reps.length ~/ 2];
    final seen = <int>{};
    for (var i = 0; i < 40; i++) {
      await t.pump(const Duration(milliseconds: 250));
      seen.add(shownAt(t));
    }
    expect(seen.length, greaterThan(4));
    expect(seen, everyElement(inInclusiveRange(rep.start!, rep.end!)));
    expect(find.bySemanticsLabel('Ejemplo del movimiento'), findsOneWidget);
    // Leaving stops the loop.
    await t.pumpWidget(const SizedBox());
    expect(t.binding.transientCallbackCount, 0);
  });

  testWidgets('with reduced motion the figure stays at the turn', (t) async {
    await card(t, catalog['squat_side']!);
    final report = await example('move_squat_side', exercise: 'squat_side');
    await t.pump(const Duration(seconds: 3));
    expect(shownAt(t), report.reps[report.reps.length ~/ 2].time);
    expect(t.binding.transientCallbackCount, 0);
  });

  testWidgets('a figure that cannot load never takes the card with it', (
    t,
  ) async {
    final unknown = Exercise(
      'nothing',
      'Core',
      loadYaml('{name: Nada, pattern: p, view: De costado, guide: Guía.}'),
    );
    await card(t, unknown);
    await t.pumpAndSettle();
    expect(figure, findsNothing);
    expect(find.text('Abrir cámara'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('the example report saves nothing', (t) async {
    await card(t, catalog['curl_side']!);
    await tap(t, 'Ver informe de ejemplo');
    await until(t, find.text('Simulación'));
    await t.pumpAndSettle();
    expect(find.text('SIMULACIÓN   /   SIN GUARDAR'), findsOneWidget);
    expect(find.textContaining('6 repeticiones'), findsOneWidget);
    await t.scrollUntilVisible(
      find.text('Volver'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tap(t, 'Volver');
    expect(find.text('Abrir cámara'), findsOneWidget);
    expect(await history.all(), isEmpty);
  });

  testWidgets('a set can be written down by hand from the card', (t) async {
    await card(t, catalog['row']!);
    await tap(t, 'Registrar serie a mano');
    await t.enterText(find.byType(TextField).first, '8');
    await tap(t, 'Guardar serie');
    expect(find.text('Serie guardada en el historial.'), findsOneWidget);
    expect((await history.all()).single.exercise, 'row');
  });

  testWidgets('the card fits a small screen with large text', (t) async {
    await card(
      t,
      catalog['shoulder_press_front']!,
      size: const Size(320, 568),
      scale: 2,
    );
    for (final text in ['QUÉ VAMOS A MIRAR', 'Registrar serie a mano']) {
      await t.ensureVisible(find.text(text));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    }
  });
}
