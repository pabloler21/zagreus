import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zagreus/main_fault.dart';
import 'package:zagreus/pose_track.dart';
import 'package:zagreus/replay.dart';
import 'package:zagreus/session.dart';
import 'package:zagreus/style.dart';

import 'bench_ui_test.dart' show bench, screen, tap;
import 'capture_test.dart' show sample;

MainFault fault({int worst = 1, bool pauseAtTurn = true, String? joint}) =>
    MainFault(
      title: 'La muñeca volvió corrida',
      where: '',
      detail: '',
      cue: '',
      reps: [worst],
      worst: worst,
      pauseAtTurn: pauseAtTurn,
      joint: joint,
    );

void main() {
  for (final turns in [0, 1, 2, 3]) {
    testWidgets('rotate only the video by $turns quarter turns', (
      tester,
    ) async {
      screen(tester, const Size(800, 1000));
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('zagreus/replay'),
        (call) async => call.method == 'open'
            ? {'id': 3, 'duration': 1800, 'quarterTurns': turns}
            : null,
      );
      final report = Report.parse({
        ...sample(),
        'side': 'left',
        'replay': {
          'width': 720,
          'height': 1280,
          'max_gap_ms': 300,
          'samples': [
            [
              0,
              List.filled(22, [.5, .5]),
            ],
          ],
        },
      });
      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: Replay(report, 'clip.mp4'))),
      );
      await tester.pumpAndSettle();
      final video = find.ancestor(
        of: find.byType(Texture),
        matching: find.byType(RotatedBox),
      );
      expect(tester.widget<RotatedBox>(video).quarterTurns, turns);
      expect(tester.getSize(video), const Size(202.5, 360));
      expect(
        tester.getSize(find.byType(Texture)),
        turns.isOdd ? const Size(360, 202.5) : const Size(202.5, 360),
      );
      expect(
        find.descendant(of: video, matching: find.byType(CustomPaint)),
        findsNothing,
      );
    });
  }

  testWidgets('opens on the worst rep, plays and releases the local player', (
    tester,
  ) async {
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('zagreus/replay'),
      (call) async {
        calls.add(call);
        if (call.method == 'open') return {'id': 3, 'duration': 1800};
        if (call.method == 'position') return [780, true];
        return null;
      },
    );
    final point = List.filled(22, [.5, .5]);
    final report = Report.parse({
      ...sample(),
      'side': 'left',
      'replay': {
        'width': 1280,
        'height': 720,
        'max_gap_ms': 300,
        'samples': [
          [0, point],
          [700, point],
        ],
      },
    }, main: fault());
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: Replay(report, 'clip.mp4'))),
    );
    await tester.pumpAndSettle();
    expect(calls.map((c) => c.method), ['open', 'seek']);
    expect(calls.last.arguments, 700);
    await tester.tap(find.byTooltip('Reproducir'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(calls.last.method, 'position');
    await tester.tap(find.byTooltip('Pausar'));
    await tester.pump();
    expect(calls.last.method, 'pause');
    await tester.pumpWidget(const SizedBox());
    expect(calls.last.method, 'close');
  });

  testWidgets('keeps its place while opening and obeys the last rep asked', (
    tester,
  ) async {
    screen(tester, const Size(390, 900));
    final seeks = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('zagreus/replay'),
      (call) async {
        if (call.method == 'seek') seeks.add(call.arguments);
        if (call.method == 'position') return [100, true];
        if (call.method == 'open' || call.method == 'pause') {
          await Future<void>.delayed(const Duration(milliseconds: 150));
        }
        return call.method == 'open' ? {'id': 3, 'duration': 9000} : null;
      },
    );
    final report = Report.parse(bench(drift: const [4, 4, 4]));
    final replay = GlobalKey<ReplayState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: Column(
              children: [
                Replay(report, 'clip.mp4', key: replay),
                const Text('abajo'),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final before = tester.getTopLeft(find.text('abajo'));
    await replay.currentState!.showRep(2);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('abajo')), before);
    expect(seeks, [report.reps[1].start]);

    await tester.tap(find.byTooltip('Reproducir'));
    await tester.pump();
    final first = replay.currentState!.showRep(2);
    await tester.pump(const Duration(milliseconds: 60));
    await replay.currentState!.showRep(3);
    await tester.pump(const Duration(milliseconds: 200));
    await first;
    expect(seeks.last, report.reps[2].start);
  });

  testWidgets('a video that cannot be shown is reported once', (tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('zagreus/replay'),
      (call) async {
        if (call.method == 'open') return {'id': 3, 'duration': 1800};
        throw PlatformException(code: 'gone');
      },
    );
    var failures = 0;
    final key = GlobalKey<ReplayState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Replay(
            Report.parse(bench()),
            'clip.mp4',
            onFailed: () => failures++,
            key: key,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await key.currentState!.showRep(2);
    await tester.pumpAndSettle();
    expect(failures, 1);
    expect(find.textContaining('no está disponible'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  final painted = find.byWidgetPredicate(
    (w) => w is CustomPaint && w.painter is Trail,
  );
  List<(bool, List<Offset>)> runs(WidgetTester t) =>
      (t.widget<CustomPaint>(painted).painter as Trail).runs;
  List<(bool, int)> shape(WidgetTester t) => [
    for (final (up, points) in runs(t)) (up, points.length),
  ];
  double position(WidgetTester t) =>
      t.widget<Slider>(find.byType(Slider)).value;
  Future<void> seek(WidgetTester t, int ms) async {
    t.widget<Slider>(find.byType(Slider)).onChanged!(ms.toDouble());
    await t.pump();
  }

  /// The simulation: no video behind the points.
  Future<GlobalKey<ReplayState>> simulate(
    WidgetTester t,
    Json data, {
    MainFault? main,
    ValueNotifier<int?>? active,
  }) async {
    final key = GlobalKey<ReplayState>();
    screen(t, const Size(390, 880));
    await t.pumpWidget(
      MaterialApp(
        theme: night,
        home: Scaffold(
          body: Replay(
            Report.parse(data, main: main),
            '',
            active: active,
            key: key,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    return key;
  }

  Finder joint() => find.byWidgetPredicate(
    (w) => w is CustomPaint && w.foregroundPainter is Joint,
  );

  testWidgets('opens on the worst rep at its turn', (t) async {
    final active = ValueNotifier<int?>(null);
    await simulate(t, bench(), main: fault(worst: 2), active: active);
    expect(position(t), 2800);
    expect(active.value, 2);
  });

  testWidgets('a fault that is not read at the turn opens at the start', (
    t,
  ) async {
    await simulate(t, bench(), main: fault(worst: 2, pauseAtTurn: false));
    expect(position(t), 2000);
  });

  testWidgets('showRep stops on marked reps at the turn, others at the start', (
    t,
  ) async {
    final active = ValueNotifier<int?>(null);
    final key = await simulate(
      t,
      bench(drift: [15, 4]),
      main: fault(worst: 1),
      active: active,
    );
    await t.tap(find.byTooltip('Reproducir'));
    await t.pump();
    await key.currentState!.showRep(2);
    await t.pump();
    expect(find.byTooltip('Reproducir'), findsOneWidget);
    expect(position(t), 2000);
    await key.currentState!.showRep(1);
    await t.pump();
    expect(position(t), 800);
    expect(active.value, 1);
    await t.pump(const Duration(seconds: 1));
    expect(position(t), 800);
  });

  testWidgets('the active rep follows playback and clears between reps', (
    t,
  ) async {
    final data = bench();
    // A pause between the two reps.
    data['reps'][0]['end_ms'] = 1600;
    final active = ValueNotifier<int?>(null);
    await simulate(t, data, active: active);
    expect(active.value, 1);
    await seek(t, 1800);
    expect(active.value, isNull);
    await t.tap(find.byTooltip('Reproducir'));
    await t.pump(const Duration(milliseconds: 400));
    expect(active.value, 2);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('highlights the joint of the fault, none when it has none', (
    t,
  ) async {
    await simulate(t, bench(), main: fault(joint: 'knee'));
    expect(
      (t.widget<CustomPaint>(joint()).foregroundPainter as Joint).joint,
      'knee',
    );
    await t.pumpWidget(const SizedBox());
    await simulate(t, bench(), main: fault());
    expect(joint(), findsNothing);
    await t.pumpWidget(const SizedBox());
    await simulate(t, bench());
    expect(
      (t.widget<CustomPaint>(joint()).foregroundPainter as Joint).joint,
      'elbow',
    );
  });

  testWidgets('the wrist path follows seeks, rewinds and rep changes', (
    t,
  ) async {
    final key = await simulate(t, bench());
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
    await key.currentState!.showRep(1);
    await t.pump();
    expect(runs(t), isEmpty);
  });

  testWidgets('the path can be hidden and shown again', (t) async {
    await simulate(t, bench());
    await seek(t, 600);
    await tap(t, 'Ocultar recorrido');
    expect(painted, findsNothing);
    await tap(t, 'Mostrar recorrido');
    expect(shape(t), [(false, 4)]);
  });

  testWidgets('the path uses the wrist of the analyzed side', (t) async {
    await simulate(t, bench());
    await seek(t, 600);
    final left = runs(t).single.$2.first.dx;
    await t.pumpWidget(const SizedBox());
    await simulate(t, bench(side: 'right'));
    await seek(t, 600);
    expect(runs(t).single.$2.first.dx, greaterThan(left));
  });

  testWidgets('other exercises draw no wrist path', (t) async {
    await simulate(t, {
      ...sample(),
      'side': 'left',
      'replay': bench()['replay'],
    });
    await seek(t, 700);
    expect(painted, findsNothing);
    expect(find.textContaining('Recorrido'), findsNothing);
  });

  testWidgets('large text on a narrow phone does not overflow', (t) async {
    screen(t, const Size(320, 568));
    await t.pumpWidget(
      MaterialApp(
        theme: night,
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(320, 568),
            textScaler: TextScaler.linear(2),
          ),
          child: Scaffold(
            body: SingleChildScrollView(
              child: Replay(Report.parse(bench()), ''),
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(t.getSize(find.byType(IconButton)).height, greaterThanOrEqualTo(48));
  });
}
