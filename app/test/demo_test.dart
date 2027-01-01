import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zagreus/catalog.dart';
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

/// The demo sets are big enough to be decoded on another isolate.
Future<void> loaded(WidgetTester tester) async {
  for (var i = 0; i < 100 && find.text('Simulación').evaluate().isEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Map<String, Exercise> catalog;
  setUpAll(() async => catalog = await loadCatalog());

  testWidgets('compact display, large text, reduced motion and guidance', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final camera = FakeCamera();
    await tester.pumpWidget(
      MaterialApp(
        theme: night,
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(320, 568),
            disableAnimations: true,
            textScaler: TextScaler.linear(1.5),
          ),
          child: Capture(recorder: camera, analyzer: FakeAnalysis()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.scrollUntilVisible(find.text('Cómo ubicar la cámara'), 150);
    await tester.tap(find.text('Cómo ubicar la cámara'));
    await tester.pumpAndSettle();
    for (final view in catalog.values.map((e) => e.view).toSet()) {
      expect(
        find.text(view),
        findsNWidgets(catalog.values.where((e) => e.view == view).length),
      );
    }
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byTooltip('Ajustes'), -150);
    await tester.tap(find.byTooltip('Ajustes'));
    await tester.pumpAndSettle();
    expect(find.text('Ajustes del coach'), findsOneWidget);
    expect(find.text('Sincronizar'), findsNothing);
    expect(camera.starts, 0);
  });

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
        await tester.pump();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tap('Entiendo y acepto');
      expect(device.saved, isTrue);
      await tap('Probar sin cámara');
      await tap('Curl de bíceps');
      await loaded(tester);
      expect(find.text('SIMULACIÓN   /   SIN GUARDAR'), findsOneWidget);
      expect(find.textContaining('6 repeticiones'), findsOneWidget);
      // The replay sits below the findings, built only once scrolled to.
      await tester.scrollUntilVisible(
        find.text('Rep 02'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tap('Rep 02');
      expect(find.text('00:04'), findsWidgets);
      await tester.ensureVisible(find.text('Reproducir'));
      await tester.pump();
      await tester.tap(find.text('Reproducir'));
      await tester.pump();
      expect(find.text('Pausar'), findsOneWidget);
      await tester.pump(const Duration(seconds: 20));
      expect(find.text('Reproducir'), findsOneWidget);
      expect(await history.all(), isEmpty);
    },
  );
}
