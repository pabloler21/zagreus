import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zagreus/history.dart';
import 'package:zagreus/main.dart';
import 'package:zagreus/pose_track.dart';
import 'package:zagreus/replay.dart';
import 'package:zagreus/result.dart';
import 'package:zagreus/session.dart';
import 'package:zagreus/style.dart';

import 'capture_test.dart' show FakeCamera, sample;
import 'demo_test.dart' show loaded;

/// Two reps at 0-2000 and 2000-4000 ms. Each entry of [drift] is the return
/// drift in degrees, null when an endpoint was not observed.
Json bench({List<double?> drift = const [15, 4], String side = 'left'}) {
  final assessed = drift.whereType<double>().length;
  double? score(double? v) => v == null ? null : (v > 10 ? 9.0 : 10.0);
  List<List<double>> body(int t) => List.generate(
    22,
    // Left and right wrists sit on different columns and move with time.
    (i) => [i == 5 ? .8 : .2 + (i == 4 ? 0 : .01), .2 + t / 10000],
  );
  return {
    'schema': 2,
    'exercise': 'bench_side',
    'status': 'recognized',
    'side': side,
    // The wording of rules/bench_side.yaml, as a recognised report carries it.
    'card': {
      'noun': 'el cambio de la muñeca al volver arriba',
      'flag': 'above',
      'phases': {'lifting': 'Subida', 'lowering': 'Bajada'},
      'joint': 'elbow',
      'family': 'lying_press',
      'faults': [
        for (final (id, title) in [
          ('bench_return_drift', 'La muñeca volvió corrida'),
          ('short_range', 'La bajada quedó corta'),
          ('incomplete_extension', 'El brazo no terminó de extenderse'),
        ])
          {
            'id': id,
            'title': title,
            'trend': title,
            'phrase': 'la medición fue de',
            'cue': 'Compará el inicio y el final.',
            'unit': 'deg',
          },
      ],
    },
    'reps': [
      for (var i = 0; i < drift.length; i++)
        {
          'n': i + 1,
          'start_ms': i * 2000,
          'turn_ms': i * 2000 + 800,
          'end_ms': i * 2000 + 2000,
        },
    ],
    'feedback': {
      'experimental': true,
      'score': assessed == 0 ? null : 9.5,
      'assessed': assessed,
      'total': drift.length,
      'reps': [
        for (var i = 0; i < drift.length; i++)
          {
            'rep_id': i + 1,
            't_ms': i * 2000 + 800,
            'metric': 'bench_return_drift',
            'value_deg': drift[i],
            'threshold_deg': 10,
            'elbow_rom_deg': 80,
            'score': score(drift[i]),
            'flags': [
              if ((drift[i] ?? 0) > 10)
                {
                  'error_id': 'bench_return_drift',
                  'cue': 'Compará el inicio y el final.',
                  'excess_deg': drift[i]! - 10,
                },
            ],
          },
      ],
    },
    'replay': {
      'width': 1000,
      'height': 1000,
      'max_gap_ms': 300,
      'samples': [
        for (var t = 0; t <= drift.length * 2000; t += 200) [t, body(t)],
      ],
    },
  };
}

class BenchAnalysis implements Analyzer {
  @override
  Future<Report> choose(String exercise) async =>
      Report.parse(bench()..remove('replay'));
  bool fail = false;
  @override
  Future<Report> analyze(
    String path,
    void Function(String) progress, {
    String? exercise,
  }) async {
    if (fail) throw const Failure('Fallo simulado');
    return Report.parse(bench()..remove('replay'));
  }
}

/// Assets over 50 kB are decoded on another isolate, which fake time never runs.
Future<void> until(WidgetTester t, Finder finder) async {
  for (var i = 0; i < 100 && finder.evaluate().isEmpty; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await t.pump();
  }
}

Future<void> tap(WidgetTester t, String text) async {
  final target = find.text(text);
  if (target.evaluate().isEmpty) {
    await t.scrollUntilVisible(
      target,
      200,
      scrollable: find.byType(Scrollable).first,
    );
  }
  await t.ensureVisible(target);
  await t.pumpAndSettle();
  await t.tap(target);
  await t.pumpAndSettle();
}

void screen(WidgetTester t, Size size) {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
}

/// Reduced motion: the moving figure of a card would never let a test settle.
void still(WidgetTester t) {
  t.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
}

/// From home to the camera, without saying which exercise it is.
Future<void> unsure(WidgetTester t) async {
  await tap(t, 'Grabar serie');
  await tap(t, 'No sé cuál es');
}

/// From home to the card of one exercise.
Future<void> openCard(WidgetTester t, String group, String name) async {
  still(t);
  await tap(t, 'Grabar serie');
  await tap(t, group);
  await tap(t, name);
}

void main() {
  late History history;
  late BenchAnalysis analysis;
  setUp(() {
    // A load left pending by fake time would stay cached for the next test.
    rootBundle.clear();
    history = History();
    analysis = BenchAnalysis();
  });

  Future<void> home(WidgetTester t) async {
    screen(t, const Size(390, 880));
    await t.pumpWidget(
      MaterialApp(
        theme: night,
        home: Capture(
          recorder: FakeCamera(),
          analyzer: analysis,
          history: history,
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> record(WidgetTester t) async {
    await tap(t, 'Empezar a grabar');
    await tap(t, 'Terminar serie');
  }

  Future<void> free(WidgetTester t) async {
    await home(t);
    await unsure(t);
    await record(t);
  }

  testWidgets('free capture asks before showing or saving anything', (t) async {
    await free(t);
    expect(find.text('¿Qué ejercicio fue?'), findsOneWidget);
    expect(find.text('Press de banca'), findsOneWidget);
    expect(find.textContaining('RETORNO'), findsNothing);
    expect(find.textContaining('repeticiones'), findsNothing);
    expect(find.byType(Result), findsNothing);
    expect(await history.all(), isEmpty);
  });

  testWidgets('confirming twice saves one entry and shows the report', (
    t,
  ) async {
    await free(t);
    await t.tap(find.text('Press de banca'));
    await t.tap(find.text('Press de banca'));
    await t.pumpAndSettle();
    expect((await history.all()).single.exercise, 'bench_side');
    expect(find.text('RETORNO / 10'), findsOneWidget);
    expect(find.text('2 de 2 repeticiones evaluadas'), findsOneWidget);
  });

  for (final exit in ['back', 'arrow']) {
    testWidgets('leaving the question with $exit saves nothing', (t) async {
      await free(t);
      if (exit == 'back') {
        await t.binding.handlePopRoute();
      } else {
        await t.tap(find.byTooltip('Volver al inicio'));
      }
      await t.pumpAndSettle();
      expect(find.text('Grabá tu serie'), findsOneWidget);
      expect(await history.all(), isEmpty);
    });
  }

  testWidgets('retry after a failure saves a single entry', (t) async {
    analysis.fail = true;
    await free(t);
    analysis.fail = false;
    await tap(t, 'Reintentar análisis');
    await tap(t, 'Press de banca');
    expect(await history.all(), hasLength(1));
  });

  Future<void> fromCatalog(WidgetTester t, String group, String name) async {
    await home(t);
    await openCard(t, group, name);
    await tap(t, 'Abrir cámara');
  }

  testWidgets('bench chosen in the catalog is saved without a question', (
    t,
  ) async {
    await fromCatalog(t, 'Pecho', 'Press de banca');
    expect(find.textContaining('a la altura del banco'), findsOneWidget);
    await record(t);
    expect(find.text('¿Qué ejercicio fue?'), findsNothing);
    expect((await history.all()).single.exercise, 'bench_side');
  });

  testWidgets('bench detected for another selection is a conflict', (t) async {
    await fromCatalog(t, 'Brazos', 'Curl de bíceps');
    await record(t);
    expect(find.textContaining('no coincide'), findsOneWidget);
    expect(await history.all(), isEmpty);
  });

  testWidgets('the bench example shows six reps and saves nothing', (t) async {
    await home(t);
    await openCard(t, 'Pecho', 'Press de banca');
    await tap(t, 'Ver informe de ejemplo');
    await loaded(t);
    expect(find.text('SIMULACIÓN   /   SIN GUARDAR'), findsOneWidget);
    expect(find.text('6 repeticiones'), findsOneWidget);
    expect(find.text('Retorno de la muñeca'), findsOneWidget);
    expect(await history.all(), isEmpty);
  });

  Future<void> report(WidgetTester t, Json data, {double scale = 1}) async {
    await t.pumpWidget(
      MaterialApp(
        theme: night,
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: Scaffold(body: Result(Report.parse(data), '', () {}, null)),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  testWidgets('the flag shows the whole interval and the scope', (t) async {
    screen(t, const Size(390, 3000));
    await report(t, bench()..remove('replay'));
    // The flag card, and the line under the marked rep.
    expect(find.text('La muñeca volvió corrida'), findsNWidgets(2));
    expect(find.textContaining('00:00–00:02  ·  Δ 5.0°'), findsOneWidget);
    expect(find.text('El brazo no terminó de extenderse'), findsNothing);
    expect(find.textContaining('Retorno 15.0°'), findsOneWidget);
    expect(find.textContaining('Arco visible del codo 80.0°'), findsWidgets);
    expect(find.textContaining('Bajada 0.8 s · Subida 1.2 s'), findsWidgets);
    expect(find.textContaining('no la barra'), findsNothing);
    await tap(t, 'Qué mide esta nota');
    expect(find.textContaining('no la barra'), findsOneWidget);
    expect(find.textContaining('No evalúa toda la técnica'), findsOneWidget);
  });

  testWidgets('partial coverage says how many reps have no score', (t) async {
    screen(t, const Size(390, 3000));
    await report(t, bench(drift: [4, null])..remove('replay'));
    expect(find.text('1 de 2 repeticiones evaluadas'), findsOneWidget);
    expect(find.textContaining('1 repetición quedó sin nota'), findsOneWidget);
    expect(
      find.text('No se ve el inicio o el final. Sin nota.'),
      findsOneWidget,
    );
    expect(find.textContaining('No detectamos desvíos'), findsOneWidget);
  });

  testWidgets('zero coverage never reads as a correct set', (t) async {
    screen(t, const Size(390, 3000));
    await report(t, bench(drift: [null, null])..remove('replay'));
    expect(find.text('0 de 2 repeticiones evaluadas'), findsOneWidget);
    expect(find.textContaining('2 repeticiones quedaron'), findsOneWidget);
    expect(find.textContaining('No detectamos'), findsNothing);
    expect(find.text('—'), findsNWidgets(3));
  });

  testWidgets('compact screen with large text does not overflow', (t) async {
    screen(t, const Size(320, 568));
    await report(t, bench(drift: [15, null]), scale: 1.5);
    for (final text in [
      'Qué mide esta nota',
      'Ver Rep 01 desde el inicio',
      'DETALLE POR REPETICIÓN',
      'Volver',
    ]) {
      await t.scrollUntilVisible(
        find.text(text),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      expect(t.takeException(), isNull);
    }
  });

  Future<void> replay(WidgetTester t, Json data) async {
    screen(t, const Size(390, 880));
    await t.pumpWidget(
      MaterialApp(
        theme: night,
        home: Scaffold(body: Replay(Report.parse(data), '')),
      ),
    );
    await t.pumpAndSettle();
  }

  final painted = find.byWidgetPredicate(
    (w) => w is CustomPaint && w.painter is Trail,
  );
  List<(bool, List<Offset>)> runs(WidgetTester t) =>
      (t.widget<CustomPaint>(painted).painter as Trail).runs;
  List<(bool, int)> shape(WidgetTester t) => [
    for (final (up, points) in runs(t)) (up, points.length),
  ];
  Future<void> seek(WidgetTester t, int ms) async {
    t.widget<Slider>(find.byType(Slider)).onChanged!(ms.toDouble());
    await t.pump();
  }

  testWidgets('the wrist path follows seeks, rewinds and rep changes', (
    t,
  ) async {
    await replay(t, bench());
    expect(find.text('Recorrido de la muñeca · Vista lateral'), findsOneWidget);
    expect(runs(t), isEmpty);
    await seek(t, 600);
    expect(shape(t), [(false, 4)]);
    await seek(t, 1400);
    expect(shape(t), [(false, 5), (true, 4)]);
    // Descent and ascent share the turn sample.
    expect(runs(t).first.$2.last, runs(t).last.$2.first);
    await seek(t, 200);
    expect(shape(t), [(false, 2)]);
    await seek(t, 2400);
    expect(shape(t), [(false, 3)]);
    await tap(t, 'Rep 01');
    expect(shape(t), [(false, 5)]);
  });

  testWidgets('review plays the rep from its start', (t) async {
    await replay(t, bench());
    await tap(t, 'Rep 02');
    await t.tap(find.text('Ver Rep 02 desde el inicio'));
    await t.pump();
    expect(find.text('Pausar'), findsOneWidget);
    expect(t.widget<Slider>(find.byType(Slider)).value, 2000);
    await t.pump(const Duration(milliseconds: 400));
    expect(shape(t), [(false, 3)]);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('the path can be hidden and shown again', (t) async {
    await replay(t, bench());
    await seek(t, 600);
    await tap(t, 'Ocultar recorrido');
    expect(painted, findsNothing);
    await tap(t, 'Mostrar recorrido');
    expect(shape(t), [(false, 4)]);
  });

  testWidgets('the path uses the wrist of the analyzed side', (t) async {
    await replay(t, bench());
    await seek(t, 600);
    final left = runs(t).single.$2.first.dx;
    await t.pumpWidget(const SizedBox());
    await replay(t, bench(side: 'right'));
    await seek(t, 600);
    expect(runs(t).single.$2.first.dx, greaterThan(left));
  });

  testWidgets('other exercises draw no wrist path', (t) async {
    await replay(t, {...sample(), 'side': 'left', 'replay': bench()['replay']});
    await seek(t, 700);
    expect(painted, findsNothing);
    expect(find.textContaining('Recorrido'), findsNothing);
    expect(find.textContaining('desde el inicio'), findsNothing);
  });
}
