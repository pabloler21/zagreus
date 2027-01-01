import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zagreus/fold.dart';
import 'package:zagreus/main.dart';
import 'package:zagreus/offline.dart';
import 'package:zagreus/recorder.dart';
import 'package:zagreus/session.dart';
import 'package:zagreus/style.dart';

import 'bench_ui_test.dart' show unsure;

class FakeCamera implements Recorder {
  bool denied = false;
  int starts = 0, closes = 0;
  Completer<void>? opening;
  int stops = 0;
  @override
  Future<void> open() async {
    if (denied) throw StateError('no camera');
    await opening?.future;
  }

  @override
  Widget preview() => const Text('Live');
  @override
  Future<void> start() async {
    starts++;
  }

  @override
  Future<String> stop() async {
    stops++;
    return 'missing-test-directory/fake.mp4';
  }

  @override
  Future<void> close() async {
    closes++;
  }
}

Json sample() => {
  'schema': 2,
  'exercise': 'curl_side',
  'status': 'recognized',
  'reps': [
    {'n': 1, 'turn_ms': 700},
  ],
  'feedback': {
    'experimental': true,
    'score': 9.0,
    'reps': [
      {
        'rep_id': 1,
        't_ms': 700,
        'score': 9.0,
        'metric': 'upper_arm_drift',
        'flags': [
          {
            'error_id': 'upper_arm_drift',
            'cue': 'Mantené el brazo estable.',
            'excess_deg': 10,
          },
        ],
      },
    ],
  },
};

class PendingAnalysis extends OnDevice {
  final pending = Completer<Report>();
  @override
  Future<Report> analyze(
    String path,
    void Function(String) progress, {
    String? exercise,
  }) {
    progress('Analizando en el celular · 25%');
    return pending.future;
  }

  @override
  void cancel() => pending.completeError(const Failure('Análisis cancelado.'));
}

class FakeAnalysis implements Analyzer {
  @override
  Future<Report> choose(String exercise) async => Report.parse(sample());
  bool fail = false;
  bool unknown = false;
  @override
  Future<Report> analyze(
    String path,
    void Function(String) progress, {
    String? exercise,
  }) async {
    progress('En espera');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    if (fail) throw const Failure('Fallo simulado');
    if (unknown) {
      return Report.parse({
        'schema': 2,
        'exercise': null,
        'status': 'no_pose',
        'reps': [],
        'message': 'Revisá el encuadre.',
      });
    }
    return Report.parse(sample());
  }
}

void main() {
  late FakeCamera camera;
  late FakeAnalysis analysis;
  setUp(() {
    camera = FakeCamera();
    analysis = FakeAnalysis();
  });
  Future<void> tap(WidgetTester tester, String text) async {
    final button = find.text(text);
    if (button.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        button,
        200,
        scrollable: find.byType(Scrollable).first,
      );
    }
    await tester.ensureVisible(button);
    await tester.pump();
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: night,
        home: Capture(recorder: camera, analyzer: analysis),
      ),
    );
    await unsure(tester);
  }

  testWidgets(
    'preview has an exit before capture and allows a second attempt',
    (tester) async {
      await open(tester);
      expect(camera.starts, 0);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(camera.closes, 1);
      await tap(tester, 'No sé cuál es');
      expect(find.text('Vista previa'), findsOneWidget);
      await tester.tap(find.byTooltip('Volver'));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Grabá tu serie'), findsOneWidget);
      expect(camera.starts, 0);
    },
  );
  testWidgets(
    'back during recording can continue or discard without analysis',
    (tester) async {
      await open(tester);
      await tap(tester, 'Empezar a grabar');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tap(tester, 'Continuar');
      expect(camera.stops, 0);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tap(tester, 'Descartar');
      expect(camera.stops, 1);
      expect(find.text('Grabá tu serie'), findsOneWidget);
      await tester.tap(find.text('Historial'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Todavía no hay'), findsOneWidget);
    },
  );
  for (final action in ['back', 'arrow']) {
    testWidgets('leave a report with $action and keep its summary', (
      tester,
    ) async {
      await open(tester);
      await tap(tester, 'Empezar a grabar');
      await tap(tester, 'Terminar serie');
      await tap(tester, 'Curl de bíceps');
      expect(find.text('Informe'), findsOneWidget);
      if (action == 'back') {
        await tester.binding.handlePopRoute();
      } else {
        await tester.tap(find.byTooltip('Volver al inicio'));
      }
      await tester.pumpAndSettle();
      expect(find.text('Última serie'), findsOneWidget);
      await tester.tap(find.text('Historial'));
      await tester.pumpAndSettle();
      expect(find.byType(Fold), findsOneWidget);
    });
  }
  testWidgets('an interrupted camera opening cannot replace the retry', (
    tester,
  ) async {
    await open(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    camera.opening = Completer<void>();
    await tester.tap(find.text('No sé cuál es'));
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Abrir cámara'));
    await tester.pump();
    camera.opening!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Vista previa'), findsOneWidget);
  });
  testWidgets('canceling analysis returns home without a saved entry', (
    tester,
  ) async {
    final pending = PendingAnalysis();
    await tester.pumpWidget(
      MaterialApp(
        theme: night,
        home: Capture(recorder: camera, analyzer: pending),
      ),
    );
    await unsure(tester);
    await tap(tester, 'Empezar a grabar');
    await tap(tester, 'Terminar serie');
    expect(find.textContaining('25%'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tap(tester, 'Descartar');
    expect(pending.pending.isCompleted, isTrue);
    expect(find.text('Grabá tu serie'), findsOneWidget);
    await tap(tester, 'Historial');
    expect(find.textContaining('Todavía no hay'), findsOneWidget);
  });
  testWidgets('automatic stop and experimental evidence', (tester) async {
    await open(tester);
    await tap(tester, 'Empezar a grabar');
    await tester.pump(const Duration(seconds: 60));
    await tester.pumpAndSettle();
    expect(camera.stops, 1);
    await tap(tester, 'Curl de bíceps');
    expect(find.text('Nota experimental'), findsOneWidget);
    expect(find.textContaining(', 1 rep'), findsOneWidget);
    await tap(tester, 'Todas las observaciones');
    expect(find.text('Mantené el brazo estable.'), findsOneWidget);
    await tap(tester, 'Cada repetición');
    final headingY = tester.getTopLeft(find.text('REP')).dy;
    expect(tester.getTopLeft(find.text('TIEMPO')).dy, headingY);
    expect(tester.getTopLeft(find.text('NOTA')).dy, headingY);
    await tester.tap(find.byTooltip('Volver al inicio'));
    await tester.pumpAndSettle();
    await tap(tester, 'Historial');
    expect(find.byType(Fold), findsOneWidget);
    expect(find.textContaining(' · 1 rep'), findsOneWidget);
    await tap(tester, 'Borrar historial');
    await tap(tester, 'Borrar');
    expect(find.textContaining('Todavía no hay'), findsOneWidget);
  });
  testWidgets('permission denied then restored', (tester) async {
    camera.denied = true;
    await open(tester);
    expect(find.textContaining('permiso'), findsOneWidget);
    camera.denied = false;
    await tap(tester, 'Abrir cámara');
    expect(find.text('Live'), findsOneWidget);
  });
  testWidgets('lifecycle interruption cancels recording', (tester) async {
    await open(tester);
    await tap(tester, 'Empezar a grabar');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.textContaining('interrumpió'), findsOneWidget);
    expect(camera.stops, 0);
  });
  testWidgets('retry the same clip and abstain without a score', (
    tester,
  ) async {
    analysis.fail = true;
    await open(tester);
    await tap(tester, 'Empezar a grabar');
    await tap(tester, 'Terminar serie');
    expect(find.text('Fallo simulado'), findsOneWidget);
    analysis.fail = false;
    analysis.unknown = true;
    await tap(tester, 'Reintentar análisis');
    expect(camera.stops, 1);
    expect(find.text('Revisá el encuadre.'), findsOneWidget);
    expect(find.text('Nota experimental'), findsNothing);
  });
  test('reject inconsistent evidence', () {
    final data = sample();
    data['feedback']['reps'][0]['rep_id'] = 2;
    expect(() => Report.parse(data), throwsFormatException);
    expect(
      () => Report.parse({...sample(), 'exercise': null}),
      throwsFormatException,
    );
  });
}
