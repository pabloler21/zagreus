import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zagreus/replay.dart';
import 'package:zagreus/session.dart';

import 'capture_test.dart' show sample;

void main() {
  for (final turns in [0, 1, 2, 3]) {
    testWidgets('rotate only the video by $turns quarter turns', (
      tester,
    ) async {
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
      expect(tester.getSize(video), const Size(180, 320));
      expect(
        tester.getSize(find.byType(Texture)),
        turns.isOdd ? const Size(320, 180) : const Size(180, 320),
      );
      expect(
        find.descendant(of: video, matching: find.byType(CustomPaint)),
        findsNothing,
      );
    });
  }

  testWidgets('replay jumps to the rep, pauses and releases the local player', (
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
    });
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: Replay(report, 'clip.mp4'))),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rep 01'));
    await tester.pump();
    expect(calls.last.arguments, 700);
    await tester.tap(find.text('Reproducir'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(calls.last.method, 'position');
    await tester.tap(find.text('Pausar'));
    await tester.pump();
    expect(calls.last.method, 'pause');
    await tester.pumpWidget(const SizedBox());
    expect(calls.last.method, 'close');
  });
}
