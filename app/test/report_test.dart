import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zagreus/coaching.dart';
import 'package:zagreus/history.dart';
import 'package:zagreus/main_fault.dart';
import 'package:zagreus/rep_strip.dart';
import 'package:zagreus/replay.dart';
import 'package:zagreus/result.dart';
import 'package:zagreus/session.dart';
import 'package:zagreus/style.dart';

import 'bench_ui_test.dart' show bench, screen, tap, until;

const advice = 'Compará el inicio y el final.';

MainFault fault({List<int> reps = const [1], String cue = advice}) => MainFault(
  title: 'La muñeca volvió corrida',
  where: 'en la rep 01',
  detail: 'En la rep 01, la muñeca volvió corrida 15°. El límite es 10°.',
  cue: cue,
  reps: reps,
  worst: reps.first,
  pauseAtTurn: true,
);

Report parsed({
  List<double?> drift = const [15, 4],
  MainFault? main,
  bool replay = true,
}) {
  final data = bench(drift: drift);
  if (!replay) data.remove('replay');
  return Report.parse(data, main: main);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(rootBundle.clear);

  Future<void> show(
    WidgetTester t,
    Report report, {
    String path = '',
    Size size = const Size(390, 3000),
    double scale = 1,
    History? store,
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
          appBar: AppBar(title: const Text('Informe')),
          body: Result(report, path, () {}, store: store),
        ),
      ),
    );
    await t.pumpAndSettle();
    if (report.exercise != null) {
      await until(t, find.textContaining('Press de banca, '));
    }
  }

  Finder rep(int n) =>
      find.bySemanticsLabel(RegExp('^Repetición $n, '), skipOffstage: false);
  Finder shown(String text) => find.text(text, skipOffstage: false);
  double position(WidgetTester t) =>
      t.widget<Slider>(find.byType(Slider)).value;

  testWidgets('opens with the main fault as a header, on its worst rep', (
    t,
  ) async {
    final handle = t.ensureSemantics();
    await show(t, parsed(main: fault()));
    final phrase = find.text('La muñeca volvió corrida en la rep 01');
    expect(t.getSemantics(phrase), isSemantics(isHeader: true));
    expect(find.textContaining('El límite es 10°.'), findsOneWidget);
    expect(find.text('Press de banca, 2 reps'), findsOneWidget);
    expect(find.text('Nota experimental'), findsOneWidget);
    expect(find.text('9.5'), findsOneWidget);
    expect(find.textContaining('con nota'), findsNothing);
    expect(position(t), 800);
    expect(
      t.getSemantics(rep(1)),
      isSemantics(
        label: 'Repetición 1, nota 9.0, con una marca',
        isButton: true,
        isSelected: true,
      ),
    );
    expect(
      t.getSemantics(rep(2)),
      isSemantics(
        label: 'Repetición 2, nota 10.0',
        isButton: true,
        isSelected: false,
      ),
    );
    for (final n in ['01', '02']) {
      expect(find.text(n), findsWidgets);
    }
    handle.dispose();
  });

  testWidgets('the main advice is said once', (t) async {
    // The flag card already gives it.
    await show(t, parsed(main: fault()));
    await tap(t, 'Todas las observaciones');
    expect(find.text(advice), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await show(t, parsed(main: fault(cue: 'Probá otra cosa.')));
    await tap(t, 'Todas las observaciones');
    expect(find.text('Probá otra cosa.'), findsOneWidget);
    expect(
      t.getTopLeft(find.text('Probá otra cosa.')).dy,
      lessThan(t.getTopLeft(find.text(advice)).dy),
    );
  });

  testWidgets('without marks it says so and folds nothing empty', (t) async {
    await show(t, parsed(drift: [4, 4]));
    expect(
      find.text('Ninguna repetición superó el límite de esta nota.'),
      findsOneWidget,
    );
    expect(shown('Todas las observaciones'), findsNothing);
    expect(shown('Coach'), findsNothing);
    expect(shown('Cada repetición'), findsOneWidget);
    await tap(t, 'Qué mide esta nota');
    expect(find.textContaining('no la barra'), findsOneWidget);
  });

  testWidgets('without a score there is no score row', (t) async {
    await show(t, parsed(drift: [null, null]));
    expect(
      find.text('No hubo mediciones suficientes para calcular una nota.'),
      findsOneWidget,
    );
    expect(shown('Nota experimental'), findsNothing);
    await tap(t, 'Cada repetición');
    expect(find.textContaining('2 repeticiones quedaron'), findsOneWidget);
  });

  testWidgets('marks without measurements open with the first title', (
    t,
  ) async {
    await show(t, parsed(drift: [15, null]));
    expect(find.text('La muñeca volvió corrida'), findsOneWidget);
    expect(find.text('1 con nota'), findsOneWidget);
  });

  testWidgets('other exercises say what the score measures', (t) async {
    final data = bench()..remove('replay');
    data['card']['family'] = 'squat';
    data['side'] = 'left';
    screen(t, const Size(390, 3000));
    await t.pumpWidget(
      MaterialApp(home: Scaffold(body: Result(Report.parse(data), '', () {}))),
    );
    await t.pumpAndSettle();
    await tap(t, 'Qué mide esta nota');
    expect(
      find.text(
        'Mide el cambio de la muñeca al volver arriba con una sola cámara. No evalúa toda la técnica.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('a rep in the strip moves the video and brings it back', (
    t,
  ) async {
    await show(t, parsed(main: fault()), size: const Size(390, 600));
    final scroll = t.state<ScrollableState>(find.byType(Scrollable).first);
    scroll.position.jumpTo(300);
    await t.pump();
    // The strip is still on screen; the video is above it.
    await t.tap(rep(2));
    await t.pumpAndSettle();
    expect(position(t), 2000);
    // Below the app bar again.
    expect(t.getTopLeft(find.byType(Replay)).dy, greaterThanOrEqualTo(56));
  });

  testWidgets('without video the strip only informs', (t) async {
    final handle = t.ensureSemantics();
    await show(t, parsed(replay: false, main: fault()));
    expect(find.byType(Replay), findsNothing);
    expect(t.widget<RepStrip>(find.byType(RepStrip)).onRep, isNull);
    expect(
      t.getSemantics(rep(1)),
      isSemantics(
        label: 'Repetición 1, nota 9.0, con una marca',
        isButton: false,
      ),
    );
    handle.dispose();
  });

  testWidgets('a video that cannot be opened leaves the strip informing', (
    t,
  ) async {
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('zagreus/replay'),
      (call) async => throw PlatformException(code: 'gone'),
    );
    await show(t, parsed(main: fault()), path: 'clip.mp4');
    expect(find.textContaining('no está disponible'), findsOneWidget);
    expect(t.widget<RepStrip>(find.byType(RepStrip)).onRep, isNull);
    // Another set starts over.
    await show(t, parsed(main: fault()));
    expect(t.widget<RepStrip>(find.byType(RepStrip)).onRep, isNotNull);
    expect(position(t), 800);
  });

  testWidgets('25 reps with text at 200 % on 320 px', (t) async {
    final drift = [for (var i = 0; i < 25; i++) i.isEven ? 15.0 : null];
    await show(
      t,
      parsed(drift: drift, main: fault()),
      size: const Size(320, 568),
      scale: 2,
    );
    expect(t.takeException(), isNull);
    for (final title in [
      'Todas las observaciones',
      'Cada repetición',
      'Qué mide esta nota',
    ]) {
      await tap(t, title);
      expect(t.takeException(), isNull);
    }
    // 288 px hold five 48 px columns: five rows.
    final tops = {
      for (var n = 1; n <= 25; n++) t.getTopLeft(rep(n)).dy.round(),
    };
    expect(tops, hasLength(5));
    expect(t.getSize(rep(1)).width, greaterThanOrEqualTo(48));
    expect(t.getSize(rep(1)).height, greaterThanOrEqualTo(48));
  });

  testWidgets('an unidentified set has no strip, score or folds', (t) async {
    await show(
      t,
      Report.parse({
        'schema': 2,
        'exercise': null,
        'status': 'unknown',
        'message': 'No reconocimos el movimiento.',
        'reps': [],
      }),
    );
    expect(find.text('No pudimos medir la serie'), findsOneWidget);
    expect(find.text('No reconocimos el movimiento.'), findsOneWidget);
    expect(find.byType(RepStrip), findsNothing);
    expect(shown('Nota experimental'), findsNothing);
    expect(find.byType(ExpansionTile, skipOffstage: false), findsNothing);
    expect(find.text('Volver'), findsOneWidget);
  });

  testWidgets('a correction never sits next to "nothing to point out"', (
    t,
  ) async {
    final data = bench(drift: [4, 4])
      ..['coaching'] = {
        'version': 1,
        'reps': [for (var i = 1; i <= 2; i++) RepEvidence(repId: i).toJson()],
        'patterns': <Object>[],
      };
    await show(t, Report.parse(data, main: fault()));
    await tap(t, 'Todas las observaciones');
    expect(find.text(advice), findsOneWidget);
    expect(find.textContaining('No hubo cambios'), findsNothing);
  });

  testWidgets('the coach sits under its own fold', (t) async {
    final data = bench(drift: [4, 4])
      ..['coaching'] = {
        'version': 1,
        'reps': [for (var i = 1; i <= 2; i++) RepEvidence(repId: i).toJson()],
        'patterns': [
          {
            'id': 'steady',
            'reps': [1, 2],
            'side': null,
            'from': null,
            'to': null,
            'unit': '',
          },
        ],
      };
    await show(t, Report.parse(data), store: History());
    expect(find.text('Consultar al coach'), findsNothing);
    await tap(t, 'Coach');
    expect(find.text('Consultar al coach'), findsOneWidget);
  });

  // Last: the real fonts stay loaded, and the test font is far wider.
  testWidgets('video, phrase, detail and strip fit a 360x740 screen', (
    t,
  ) async {
    for (final (family, file) in [
      ('Coelacanth', 'CoelacanthDisplay-Semibold.otf'),
      ('Instrument', 'InstrumentSans-Regular.ttf'),
      ('DMMono', 'DMMono-Regular.ttf'),
    ]) {
      final loader = FontLoader(family)
        ..addFont(rootBundle.load('assets/fonts/$file'));
      await t.runAsync(loader.load);
    }
    await show(t, parsed(main: fault()), size: const Size(360, 740));
    expect(
      t
          .getBottomLeft(
            find
                .descendant(
                  of: find.byType(RepStrip),
                  matching: find.byType(InkWell),
                )
                .first,
          )
          .dy,
      lessThan(740),
    );
    expect(t.takeException(), isNull);
  });
}
