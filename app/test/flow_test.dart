import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zagreus/history.dart';
import 'package:zagreus/main.dart';
import 'package:zagreus/session.dart';
import 'package:zagreus/style.dart';

import 'bench_ui_test.dart' show openCard, screen, tap, unsure;
import 'capture_test.dart' show FakeAnalysis, FakeCamera;

/// No file to delete: real file work never finishes in fake time. The report
/// then reads as one without video, whose "Volver" records another set.
class NoFile extends FakeCamera {
  @override
  Future<String> stop() async {
    stops++;
    return '';
  }
}

class Asked extends FakeAnalysis {
  final exercises = <String?>[];
  @override
  Future<Report> analyze(
    String path,
    void Function(String) progress, {
    String? exercise,
  }) {
    exercises.add(exercise);
    return super.analyze(path, progress, exercise: exercise);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late History history;
  late FakeCamera camera;
  late Asked analysis;
  setUp(() {
    rootBundle.clear();
    history = History();
    camera = NoFile();
    analysis = Asked();
  });

  Future<void> home(
    WidgetTester t, {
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
        home: Capture(recorder: camera, analyzer: analysis, history: history),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> record(WidgetTester t) async {
    await tap(t, 'Empezar a grabar');
    await tap(t, 'Terminar serie');
  }

  Future<void> back(WidgetTester t) async {
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
  }

  final atHome = find.text('Grabá tu serie');
  final atList = find.text('¿Qué vas a hacer?');
  final atCard = find.text('QUÉ VAMOS A MIRAR');

  testWidgets('home has one way in, and backing out changes nothing', (
    t,
  ) async {
    await home(t);
    for (final gone in [
      'Ejercicios',
      'Probar sin cámara',
      'Cómo ubicar la cámara',
    ]) {
      expect(find.text(gone), findsNothing);
    }
    expect(find.byTooltip('Historial'), findsNothing);
    expect(find.text('Historial'), findsOneWidget);
    expect(find.byTooltip('Ajustes'), findsOneWidget);
    await tap(t, 'Grabar serie');
    expect(atList, findsOneWidget);
    await back(t);
    expect(atHome, findsOneWidget);
    expect(camera.closes, 0);
  });

  testWidgets('back from the preview goes to the card, one step at a time', (
    t,
  ) async {
    await home(t);
    await openCard(t, 'Brazos', 'Curl de bíceps');
    await tap(t, 'Abrir cámara');
    expect(find.text('Vista previa'), findsOneWidget);
    expect(find.text('Curl de bíceps · De costado'), findsOneWidget);
    await t.tap(find.byTooltip('Volver'));
    // Home never shows on the way.
    for (var i = 0; i < 30; i++) {
      await t.pump(const Duration(milliseconds: 16));
      expect(atHome, findsNothing);
    }
    await t.pumpAndSettle();
    expect(camera.closes, 1);
    expect(atCard, findsOneWidget);
    await back(t);
    expect(atList, findsOneWidget);
    await back(t);
    expect(atHome, findsOneWidget);
  });

  testWidgets('the longest guide leaves room for the preview', (t) async {
    await home(t, size: const Size(320, 568), scale: 2);
    await openCard(t, 'Pecho', 'Press de banca');
    await tap(t, 'Abrir cámara');
    expect(t.takeException(), isNull);
    final space = find.ancestor(
      of: find.byType(ClipRRect),
      matching: find.byType(Center),
    );
    expect(t.getSize(space.first).height, greaterThan(120));
    expect(find.text('Empezar a grabar').hitTestable(), findsOneWidget);
    await tap(t, 'Empezar a grabar');
    expect(t.takeException(), isNull);
    await tap(t, 'Terminar serie');
  });

  testWidgets('an example that loads late stays off the camera', (t) async {
    await home(t);
    await openCard(t, 'Brazos', 'Curl de bíceps');
    await t.ensureVisible(find.text('Ver informe de ejemplo'));
    await t.pumpAndSettle();
    rootBundle.clear();
    await t.tap(find.text('Ver informe de ejemplo'));
    await t.tap(find.text('Abrir cámara'));
    await t.pump();
    // Real time for the asset, while the card is still leaving the screen.
    await t.runAsync(() => Future.delayed(const Duration(milliseconds: 500)));
    await t.pumpAndSettle();
    expect(find.text('Simulación'), findsNothing);
    expect(find.text('Empezar a grabar').hitTestable(), findsOneWidget);
  });

  testWidgets('back from the preview without an exercise goes to the list', (
    t,
  ) async {
    await home(t);
    await unsure(t);
    await back(t);
    expect(atList, findsOneWidget);
    expect(camera.closes, 1);
    await back(t);
    expect(atHome, findsOneWidget);
  });

  testWidgets('a set written down on the restored card reaches the recents', (
    t,
  ) async {
    await home(t);
    await openCard(t, 'Brazos', 'Curl de bíceps');
    await tap(t, 'Abrir cámara');
    await back(t);
    await tap(t, 'Registrar serie a mano');
    await t.enterText(find.byType(TextField).first, '8');
    await tap(t, 'Guardar serie');
    await back(t);
    expect(find.text('RECIENTES'), findsOneWidget);
  });

  testWidgets('the chosen exercise is analysed and repeated', (t) async {
    await home(t);
    await openCard(t, 'Brazos', 'Curl de bíceps');
    await tap(t, 'Abrir cámara');
    await record(t);
    expect(find.text('Informe'), findsOneWidget);
    await tap(t, 'Volver');
    await record(t);
    expect(analysis.exercises, ['curl_side', 'curl_side']);
  });

  testWidgets('an exercise confirmed at the end is repeated without asking', (
    t,
  ) async {
    await home(t);
    await unsure(t);
    await record(t);
    await tap(t, 'Curl de bíceps');
    await tap(t, 'Volver');
    expect(find.text('Curl de bíceps · De costado'), findsOneWidget);
    await record(t);
    expect(analysis.exercises, [null, 'curl_side']);
    expect(await history.all(), hasLength(2));
  });

  testWidgets('the report changes exercise, or stays as it was', (t) async {
    await home(t);
    await openCard(t, 'Brazos', 'Curl de bíceps');
    await tap(t, 'Abrir cámara');
    await record(t);
    await tap(t, 'Cambiar ejercicio');
    expect(atList, findsOneWidget);
    await back(t);
    expect(find.text('Informe'), findsOneWidget);
    await tap(t, 'Cambiar ejercicio');
    await tap(t, 'Espalda');
    await tap(t, 'Remo con barra');
    await tap(t, 'Abrir cámara');
    expect(find.text('Remo con barra · De costado'), findsOneWidget);
  });

  testWidgets('an unscored report offers to change exercise', (t) async {
    analysis.unknown = true;
    await home(t);
    await unsure(t);
    await record(t);
    expect(find.text('Serie sin identificar'), findsOneWidget);
    expect(find.text('Elegir ejercicio del catálogo'), findsNothing);
    await tap(t, 'Cambiar ejercicio');
    expect(atList, findsOneWidget);
  });
}
