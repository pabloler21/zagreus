import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zagreus/main.dart';
import 'package:zagreus/recorder.dart';
import 'package:zagreus/session.dart';
import 'package:zagreus/style.dart';

class FakeCamera implements Recorder {
  bool denied = false;
  int stops = 0;
  @override
  Future<void> open() async {
    if (denied) throw StateError('no camera');
  }

  @override
  Widget preview() => const Text('Live');
  @override
  Future<void> start() async {}
  @override
  Future<String> stop() async {
    stops++;
    return 'missing-test-directory/fake.mp4';
  }

  @override
  Future<void> close() async {}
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

class FakeAnalysis implements Analyzer {
  bool fail = false;
  bool unknown = false;
  @override
  Future<Report> analyze(String path, void Function(String) progress) async {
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
    await tester.ensureVisible(button);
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
    await tap(tester, 'Abrir cámara');
  }

  testWidgets('automatic stop and experimental evidence', (tester) async {
    await open(tester);
    await tap(tester, 'Grabar serie');
    await tester.pump(const Duration(seconds: 60));
    await tester.pumpAndSettle();
    expect(camera.stops, 1);
    expect(find.text('Mantené el brazo estable.'), findsOneWidget);
    expect(find.text('MEDICIÓN EXPERIMENTAL'), findsOneWidget);
    expect(find.textContaining('1 repetición ·'), findsOneWidget);
    final headingY = tester.getTopLeft(find.text('REP')).dy;
    expect(tester.getTopLeft(find.text('GIRO')).dy, headingY);
    expect(tester.getTopLeft(find.text('NOTA')).dy, headingY);
    await tap(tester, 'Historial');
    expect(find.text('1 serie'), findsOneWidget);
    expect(find.textContaining('1 rep  ·'), findsOneWidget);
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
    await tap(tester, 'Grabar serie');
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
    await tap(tester, 'Grabar serie');
    await tap(tester, 'Terminar serie');
    expect(find.text('Fallo simulado'), findsOneWidget);
    analysis.fail = false;
    analysis.unknown = true;
    await tap(tester, 'Reintentar análisis');
    expect(camera.stops, 1);
    expect(find.text('Revisá el encuadre.'), findsOneWidget);
    expect(find.text('MEDICIÓN EXPERIMENTAL'), findsNothing);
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
