import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zagreus/catalog.dart';
import 'package:zagreus/history.dart';
import 'package:zagreus/main.dart';
import 'package:zagreus/offline.dart';
import 'package:zagreus/result.dart';
import 'package:zagreus/session.dart';
import 'package:zagreus/style.dart';

import 'bench_ui_test.dart' show screen, tap;
import 'coaching_ui_test.dart' show NoVideo;

Report unscored(String status, [List<String>? candidates]) => Report.parse({
  'schema': 2,
  'exercise': null,
  'status': status,
  'reps': [],
  'candidates': ?candidates,
  'message': 'Sin nota.',
});

/// Choices are answered by the test, in any order.
class Choosing extends OnDevice {
  Choosing(this.found);
  Report found;
  final asked = <String>[];
  final answers = <Completer<Report>>[];
  String? analyzedAs;
  int cancels = 0;

  @override
  Future<Report> analyze(
    String path,
    void Function(String) progress, {
    String? exercise,
  }) async {
    analyzedAs = exercise;
    return found;
  }

  @override
  Future<Report> choose(String exercise) {
    asked.add(exercise);
    answers.add(Completer());
    return answers.last.future;
  }

  @override
  void cancel() => cancels++;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Map<String, Exercise> catalog;
  late Report curl, squat;
  late History history;
  setUpAll(() async {
    catalog = await loadCatalog();
    curl = await example('coach_curl_side');
    squat = await example('coach_squat_side');
  });
  setUp(() {
    rootBundle.clear();
    history = History();
  });

  Future<void> home(
    WidgetTester t,
    Choosing analyzer, {
    Size size = const Size(390, 880),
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
        home: Capture(
          recorder: NoVideo(),
          analyzer: analyzer,
          history: history,
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> record(WidgetTester t) async {
    await tap(t, 'Grabar serie');
    await tap(t, 'Empezar a grabar');
    await tap(t, 'Terminar serie');
  }

  Future<void> nothingYet() async => expect(await history.all(), isEmpty);

  testWidgets('one candidate still asks, then scores and saves', (t) async {
    final analyzer = Choosing(curl);
    await home(t, analyzer);
    await record(t);
    expect(analyzer.analyzedAs, isNull);
    expect(find.text('¿Qué ejercicio fue?'), findsOneWidget);
    expect(find.text('Curl de bíceps'), findsOneWidget);
    expect(find.text('Otro ejercicio'), findsOneWidget);
    expect(find.byType(Result), findsNothing);
    expect(find.textContaining('NOTA'), findsNothing);
    await nothingYet();
    await tap(t, 'Curl de bíceps');
    analyzer.answers.single.complete(curl);
    await t.pumpAndSettle();
    expect(find.byType(Result), findsOneWidget);
    expect((await history.all()).single.exercise, 'curl_side');
  });

  testWidgets('several candidates keep their order', (t) async {
    final analyzer = Choosing(
      unscored('ambiguous', ['squat_side', 'curl_side']),
    );
    await home(t, analyzer);
    await record(t);
    expect(
      t.getTopLeft(find.text('Sentadilla')).dy,
      lessThan(t.getTopLeft(find.text('Curl de bíceps')).dy),
    );
    await tap(t, 'Sentadilla');
    analyzer.answers.single.complete(squat);
    await t.pumpAndSettle();
    expect((await history.all()).single.exercise, 'squat_side');
  });

  testWidgets('another exercise that does not fit keeps asking', (t) async {
    final analyzer = Choosing(curl);
    await home(t, analyzer);
    await record(t);
    await tap(t, 'Otro ejercicio');
    await tap(t, 'Brazos');
    expect(find.byKey(const Key('coach_curl_side')), findsNothing);
    await tap(t, 'Espalda');
    await tap(t, 'Remo con barra');
    expect(analyzer.asked, ['row']);
    analyzer.answers.single.complete(unscored('unknown'));
    await t.pumpAndSettle();
    expect(
      find.text('No pudimos medir la serie como Remo con barra.'),
      findsOneWidget,
    );
    await tap(t, 'Curl de bíceps');
    analyzer.answers.last.completeError(const Failure('x'));
    await t.pumpAndSettle();
    expect(
      find.text('No pudimos medir la serie como Curl de bíceps.'),
      findsOneWidget,
    );
    expect(find.byType(Result), findsNothing);
    await nothingYet();
  });

  testWidgets('leaving drops the points and a late answer', (t) async {
    final analyzer = Choosing(curl);
    await home(t, analyzer);
    await record(t);
    await tap(t, 'Curl de bíceps');
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(analyzer.cancels, 1);
    analyzer.answers.single.complete(curl);
    await t.pumpAndSettle();
    expect(find.text('Grabá tu serie'), findsOneWidget);
    await nothingYet();
  });

  testWidgets('a second choice wins over a late first answer', (t) async {
    final analyzer = Choosing(
      unscored('ambiguous', ['squat_side', 'curl_side']),
    );
    await home(t, analyzer);
    await record(t);
    await tap(t, 'Sentadilla');
    await tap(t, 'Curl de bíceps');
    analyzer.answers.first.complete(squat);
    await t.pumpAndSettle();
    expect(find.byType(Result), findsNothing);
    await nothingYet();
    analyzer.answers.last.complete(curl);
    await t.pumpAndSettle();
    expect((await history.all()).single.exercise, 'curl_side');
  });

  testWidgets('a chosen exercise that does not match shows its guide', (
    t,
  ) async {
    final analyzer = Choosing(unscored('unsupported_view'));
    await home(t, analyzer);
    await tap(t, 'Ejercicios');
    await tap(t, 'Espalda');
    await tap(t, 'Dominadas');
    await tap(t, 'Grabar este ejercicio');
    await tap(t, 'Empezar a grabar');
    await tap(t, 'Terminar serie');
    final pull = catalog['pull_up']!;
    expect(analyzer.analyzedAs, 'pull_up');
    expect(pull.view, 'De frente o de espalda');
    expect(find.textContaining('${pull.view}. ${pull.guide}'), findsOneWidget);
    expect(find.textContaining('NOTA'), findsNothing);
    await nothingYet();
  });

  testWidgets('the demo list and the question fit a small screen', (t) async {
    final analyzer = Choosing(
      unscored('ambiguous', ['shoulder_press_front', 'lateral_raise']),
    );
    await home(t, analyzer, size: const Size(320, 568), scale: 2);
    await tap(t, 'Probar sin cámara');
    for (final id in catalog.keys) {
      expect(find.byKey(Key('coach_$id')), findsOneWidget);
    }
    await t.ensureVisible(find.text('Sin persona'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await t.scrollUntilVisible(
      find.text('Grabar serie'),
      -150,
      scrollable: find.byType(Scrollable).first,
    );
    await record(t);
    expect(t.takeException(), isNull);
    await tap(t, 'Otro ejercicio');
    await tap(t, 'Core');
    await t.ensureVisible(find.byKey(const Key('coach_leg_raise')));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });
}
