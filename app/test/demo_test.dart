import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zagreus/main.dart';
import 'package:zagreus/history.dart';
import 'package:zagreus/style.dart';
import 'package:zagreus/storage.dart';
import 'package:zagreus/welcome.dart';

import 'capture_test.dart' show FakeCamera, FakeAnalysis;

class Device extends LocalHistory {
  bool saved = false;
  @override
  Future<bool> accepted() async => saved;
  @override
  Future<void> accept() async {
    saved = true;
  }
}

void main() {
  testWidgets(
    'accept once, run an example without capture and leave history empty',
    (tester) async {
      final history = History(), device = Device();
      tester.view.physicalSize = const Size(390, 930);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: night,
          home: Welcome(
            device,
            Capture(
              recorder: FakeCamera(),
              analyzer: FakeAnalysis(),
              history: history,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(String label) async {
        final target = find.text(label);
        await tester.ensureVisible(target);
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tap('Entiendo y acepto');
      expect(device.saved, isTrue);
      await tap('Probar sin cámara');
      await tap('Curl');
      expect(find.text('SIMULACIÓN   /   SIN GUARDAR'), findsOneWidget);
      expect(find.textContaining('2 repeticiones'), findsOneWidget);
      await tester.tap(find.text('Rep 02'));
      await tester.pump();
      expect(find.text('00:03'), findsWidgets);
      await tester.tap(find.text('Reproducir'));
      await tester.pump();
      expect(find.text('Pausar'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('Reproducir'), findsOneWidget);
      expect(await history.all(), isEmpty);
    },
  );
}
