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

import 'bench_ui_test.dart' show openCard, screen, tap, unsure;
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
        builder: (context, child) => scale == 1
            ? child!
            : MediaQuery(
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
    await unsure(t);
    await tap(t, 'Empezar a grabar');
    await tap(t, 'Terminar serie');
  }

  Future<void> nothingYet() async => expect(await history.all(), isEmpty);

  testWidgets('one candidate still asks, then scores and saves', (t) async {
    final analyzer = Choosing(curl);
    await home(t, analyzer);
    await record(t);
    expect(analyzer.analyzedAs, isNull);
    expect(find.text('¿Es este ejercicio?'), findsOneWidget);
    expect(find.textContaining('Elegiste'), findsNothing);
    expect(find.textContaining('No, fue'), findsNothing);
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
    expect(find.text('¿Es uno de estos ejercicios?'), findsOneWidget);
    expect(find.textContaining('Elegiste'), findsNothing);
    expect(find.textContaining('No, fue'), findsNothing);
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
    expect(
      t.getTopLeft(find.textContaining('No pudimos medir')).dy,
      lessThan(t.getTopLeft(find.text('Curl de bíceps')).dy),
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
    await openCard(t, 'Espalda', 'Dominadas');
    await tap(t, 'Abrir cámara');
    await tap(t, 'Empezar a grabar');
    await tap(t, 'Terminar serie');
    final pull = catalog['pull_up']!;
    expect(analyzer.analyzedAs, 'pull_up');
    expect(pull.view, 'De frente o de espalda');
    expect(find.textContaining('${pull.view}. ${pull.guide}'), findsOneWidget);
    expect(find.textContaining('NOTA'), findsNothing);
    await nothingYet();
  });

  testWidgets('the question fits a small screen', (t) async {
    final analyzer = Choosing(
      unscored('ambiguous', ['shoulder_press_front', 'lateral_raise']),
    );
    await home(t, analyzer, size: const Size(320, 568), scale: 2);
    await record(t);
    expect(t.takeException(), isNull);
    await tap(t, 'Otro ejercicio');
    await tap(t, 'Core');
    await t.ensureVisible(find.byKey(const Key('coach_leg_raise')));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });

  test('a set that does not fit is offered as what else it fits', () {
    final failed = unscored('unsupported_view');
    final one = alsoFits(failed, curl, 'squat_side');
    expect(one.exercise, isNull);
    expect(one.message, failed.message);
    expect(one.candidates, ['curl_side']);
    final several = alsoFits(
      failed,
      unscored('ambiguous', ['squat_side', 'curl_side', 'row']),
      'squat_side',
    );
    expect(several.candidates, ['curl_side', 'row']);
    expect(alsoFits(failed, unscored('unknown'), 'squat_side'), same(failed));
    expect(alsoFits(failed, curl, 'curl_side'), same(failed));
  });

  test('points wait only for a set without its exercise', () {
    expect(needsChoice(curl, null), isTrue);
    expect(needsChoice(curl, 'curl_side'), isFalse);
    final ambiguous = unscored('ambiguous', ['row', 'curl_side']);
    expect(needsChoice(ambiguous, null), isTrue);
    expect(needsChoice(ambiguous, 'squat_side'), isTrue);
    expect(needsChoice(unscored('unknown'), null), isFalse);
    expect(needsChoice(unscored('unknown'), 'squat_side'), isFalse);
  });

  Future<void> misfit(WidgetTester t, Choosing analyzer) async {
    await home(t, analyzer);
    await openCard(t, 'Piernas', 'Sentadilla');
    await tap(t, 'Abrir cámara');
    await tap(t, 'Empezar a grabar');
    await tap(t, 'Terminar serie');
  }

  Report fitsOthers() =>
      unscored('unsupported_view').withCandidates(['row', 'curl_side']);

  testWidgets('a chosen exercise that does not match asks which it was', (
    t,
  ) async {
    await history.save(Entry(DateTime.utc(2026), 'curl_side', 6, 9));
    final analyzer = Choosing(fitsOthers());
    await misfit(t, analyzer);
    expect(analyzer.analyzedAs, 'squat_side');
    expect(find.text('¿Es uno de estos ejercicios?'), findsOneWidget);
    expect(
      find.text('Elegiste sentadilla, pero el video parece otro.'),
      findsOneWidget,
    );
    expect(find.text('No, fue sentadilla'), findsOneWidget);
    expect(find.text('Sin nota.'), findsNothing);
    final squats = catalog['squat_side']!;
    expect(find.textContaining(squats.guide), findsNothing);
    expect(find.text('Grabar de nuevo'), findsNothing);
    // Recent ones first.
    expect(
      t.getTopLeft(find.text('Curl de bíceps')).dy,
      lessThan(t.getTopLeft(find.text('Remo con barra')).dy),
    );
    expect(find.byType(Result), findsNothing);
    expect(await history.all(), hasLength(1));
    await tap(t, 'Otro ejercicio');
    await tap(t, 'Piernas');
    expect(find.byKey(const Key('coach_squat_side')), findsNothing);
    expect(find.byKey(const Key('coach_lunge')), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await tap(t, 'Curl de bíceps');
    analyzer.answers.single.complete(curl);
    await t.pumpAndSettle();
    expect(find.byType(Result), findsOneWidget);
    expect(await history.all(), hasLength(2));
    expect((await history.all()).first.exercise, 'curl_side');
    // The confirmed one is what another set repeats.
    await tap(t, 'Volver');
    expect(find.text('Curl de bíceps · De costado'), findsOneWidget);
  });

  testWidgets('a single other candidate asks about this one', (t) async {
    await misfit(
      t,
      Choosing(unscored('unsupported_view').withCandidates(['curl_side'])),
    );
    expect(find.text('¿Es este ejercicio?'), findsOneWidget);
    expect(find.text('No, fue sentadilla'), findsOneWidget);
  });

  testWidgets('keeping the chosen exercise shows its guide, saves nothing', (
    t,
  ) async {
    await history.save(Entry(DateTime.utc(2026), 'curl_side', 6, 9));
    final analyzer = Choosing(fitsOthers());
    await misfit(t, analyzer);
    // Left pending: it answers after the question is gone.
    await tap(t, 'Curl de bíceps');
    await tap(t, 'No, fue sentadilla');
    final squats = catalog['squat_side']!;
    final guide = 'Sin nota.\n\nSentadilla · ${squats.view}. ${squats.guide}';
    expect(find.byType(Result), findsOneWidget);
    expect(find.text(guide), findsOneWidget);
    expect(analyzer.cancels, 1);
    analyzer.answers.single.complete(curl);
    await t.pumpAndSettle();
    expect(find.text(guide), findsOneWidget);
    expect(await history.all(), hasLength(1));
    // Without a video file, "Volver" is the button that records another set.
    await tap(t, 'Volver');
    expect(find.text('Vista previa'), findsOneWidget);
    expect(find.text('Sentadilla · De costado'), findsOneWidget);
  });

  testWidgets('leaving the other-exercise question drops the points', (
    t,
  ) async {
    final analyzer = Choosing(fitsOthers());
    await misfit(t, analyzer);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(analyzer.cancels, 1);
    expect(find.text('Grabá tu serie'), findsOneWidget);
    await nothingYet();
  });

  testWidgets('closing the screen with the question drops the points', (
    t,
  ) async {
    final analyzer = Choosing(fitsOthers());
    await misfit(t, analyzer);
    await t.pumpWidget(const SizedBox());
    expect(analyzer.cancels, 1);
    await nothingYet();
  });

  testWidgets('without another exercise it ends with the guide', (t) async {
    await misfit(t, Choosing(unscored('unknown')));
    expect(find.textContaining('No, fue'), findsNothing);
    expect(find.byType(Result), findsOneWidget);
    final squats = catalog['squat_side']!;
    expect(
      find.textContaining('${squats.view}. ${squats.guide}'),
      findsOneWidget,
    );
    await nothingYet();
  });

  testWidgets('recent candidates go first in the free question too', (t) async {
    await history.save(Entry(DateTime.utc(2026), 'curl_side', 6, 9));
    await home(t, Choosing(unscored('ambiguous', ['squat_side', 'curl_side'])));
    await record(t);
    expect(
      t.getTopLeft(find.text('Curl de bíceps')).dy,
      lessThan(t.getTopLeft(find.text('Sentadilla')).dy),
    );
  });

  testWidgets('the other-exercise question fits a small screen', (t) async {
    await misfit(t, Choosing(fitsOthers()));
    // Shrunk only now: the camera preview is not what is checked here.
    screen(t, const Size(320, 568));
    t.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await t.pumpAndSettle();
    await t.scrollUntilVisible(
      find.text('No, fue sentadilla'),
      150,
      scrollable: find.byType(Scrollable).first,
    );
    expect(t.takeException(), isNull);
  });
}
