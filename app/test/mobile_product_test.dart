import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zagreus/catalog.dart';
import 'package:zagreus/fold.dart';
import 'package:zagreus/history.dart';
import 'package:zagreus/main.dart';
import 'package:zagreus/profile.dart';
import 'package:zagreus/rules.dart' show exercises;
import 'package:zagreus/session.dart';
import 'package:zagreus/style.dart';

import 'bench_ui_test.dart' show openCard, unsure;
import 'capture_test.dart' show FakeAnalysis, FakeCamera, sample;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Map<String, Exercise> catalog;
  setUpAll(() async {
    catalog = await loadCatalog();
  });

  test('every catalog exercise offers capture', () {
    expect(catalog.length, inInclusiveRange(15, 20));
    expect(catalog.values.map((e) => e.group).toSet().length, 6);
    expect(catalog.keys, unorderedEquals(exercises));
    expect(catalog.length, 16);
    for (final exercise in catalog.values) {
      expect(exercise.guide, isNotEmpty);
      expect(exercise.pattern, isNotEmpty);
      expect(exercise.view, isNotEmpty);
    }
  });

  test('legacy summaries keep their IDs and have no invented measurements', () {
    final legacy = {
      'id': 'original',
      'date': '2026-12-31T12:10:00.000Z',
      'exercise': 'curl_side',
      'reps': 7,
      'score': 9.0,
    };
    final entry = Entry.parse(legacy);
    expect(entry.toJson(), legacy);
    expect(entry.manual, isFalse);
    expect(entry.tempo, isNull);
    expect(entry.load, isNull);
  });

  test(
    'only complete rep intervals contribute to time and no pose is stored',
    () {
      final data = sample();
      data['reps'] = [
        {'n': 1, 'start_ms': 100, 'turn_ms': 700, 'end_ms': 1500},
        {'n': 2, 'start_ms': 2500, 'turn_ms': 3000, 'end_ms': 4100},
      ];
      final m = data['feedback']['reps'];
      m.add({...m[0] as Map<String, Object>, 'rep_id': 2, 't_ms': 3000});
      data['replay'] = {'private': true};
      final entry = Entry.fromReport(Report.parse(data));
      expect(entry.activeMs, 3000);
      expect(entry.tempo, contains('1,5 s/rep'));
      expect(entry.toJson().containsKey('replay'), isFalse);
      expect(Entry.parse(entry.toJson()).times, entry.times);
      data['reps'][1]['start_ms'] = 1400;
      expect(Entry.fromReport(Report.parse(data)).activeMs, isNull);
    },
  );

  late History history;
  late FakeCamera camera;
  setUp(() {
    history = History();
    camera = FakeCamera();
  });

  Future<void> home(WidgetTester t) async {
    t.view.physicalSize = const Size(390, 880);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(
      MaterialApp(
        theme: night,
        home: Capture(
          recorder: camera,
          analyzer: FakeAnalysis(),
          history: history,
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, String text) async {
    final target = find.text(text);
    await t.ensureVisible(target);
    await t.pumpAndSettle();
    await t.tap(target);
    await t.pumpAndSettle();
  }

  testWidgets(
    'bench guide saves manual reps and load without invoking camera or score',
    (t) async {
      await home(t);
      await openCard(t, 'Pecho', 'Press de banca');
      expect(find.text('Abrir cámara'), findsOneWidget);
      await tap(t, 'Registrar serie a mano');
      await t.enterText(find.byType(TextField).first, '0');
      await tap(t, 'Guardar serie');
      expect(await history.all(), isEmpty);
      await t.enterText(find.byType(TextField).first, '8');
      await t.enterText(find.byType(TextField).last, '12,5');
      await tap(t, 'Por lado');
      await tap(t, 'Guardar serie');
      final entry = (await history.all()).single;
      expect(entry.exercise, 'bench_side');
      expect(entry.score, isNull);
      expect(entry.manual, isTrue);
      expect(Entry.parse(entry.toJson()).load, (kg: 12.5, perSide: true));
      expect(camera.starts, 0);
      // Card, list, home.
      for (var i = 0; i < 2; i++) {
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
      }
      await tap(t, 'Historial');
      await t.tap(find.byType(Fold));
      await t.pumpAndSettle();
      expect(find.text('Registro manual, sin nota'), findsOneWidget);
      await tap(t, 'Editar carga');
      expect(find.text('12,5'), findsOneWidget);
      await t.enterText(find.byType(TextField), '');
      await tap(t, 'Guardar carga');
      expect((await history.find(entry.id))!.load, isNull);
    },
  );

  testWidgets('requested shoulder press cannot save the fake curl analysis', (
    t,
  ) async {
    await home(t);
    await openCard(t, 'Hombros', 'Press de hombros');
    await tap(t, 'Abrir cámara');
    await tap(t, 'Empezar a grabar');
    await tap(t, 'Terminar serie');
    await tap(t, 'No, fue press de hombros');
    expect(find.textContaining('no coincide'), findsOneWidget);
    expect(find.textContaining('De frente. Dejá aire'), findsOneWidget);
    expect(find.text('NOTA / 10'), findsNothing);
    expect(await history.all(), isEmpty);
    await t.tap(find.byTooltip('Volver al inicio'));
    await t.pumpAndSettle();
    await unsure(t);
    await tap(t, 'Empezar a grabar');
    await tap(t, 'Terminar serie');
    expect(await history.all(), isEmpty);
    await tap(t, 'Curl de bíceps');
    expect((await history.all()).single.exercise, 'curl_side');
    await tap(t, 'Agregar carga');
    await t.enterText(find.byType(TextField), '1.5.2');
    await tap(t, 'Guardar carga');
    expect(find.textContaining('tiene que ser un número'), findsOneWidget);
    // Pasted with the symbol of a terminal.
    await t.enterText(find.byType(TextField), '❯ 15');
    expect(find.text('15'), findsOneWidget);
    await tap(t, 'Guardar carga');
    expect((await history.all()).single.load, (kg: 15.0, perSide: false));
  });

  testWidgets(
    'optional profile supports decimal input, editing and confirmed deletion',
    (t) async {
      await home(t);
      await tap(t, 'Perfil');
      await tap(t, 'Tus datos');
      expect(find.textContaining('Sin estimación'), findsOneWidget);
      final fields = find.byType(TextFormField);
      await t.enterText(fields.at(0), '178');
      await t.enterText(fields.at(1), '74,5');
      await t.enterText(fields.at(2), '0');
      await tap(t, 'Guardar perfil');
      expect(find.text('Tiene que ser un número de 1 a 120.'), findsOneWidget);
      await t.enterText(fields.at(2), '28');
      await tap(t, 'Guardar perfil');
      final saved = await history.profile();
      expect(saved.weightKg, 74.5);
      expect(saved.weighedAt, isNotNull);
      expect(saved.heightCm, 178);
      expect(saved.sex, isNull);
      await tap(t, 'Tus datos');
      expect(find.text('74,5'), findsOneWidget);
      expect(find.text('178'), findsOneWidget);
      await t.enterText(fields.at(2), '29');
      await tap(t, 'Guardar perfil');
      expect((await history.profile()).weighedAt, saved.weighedAt);
      await tap(t, 'Tus datos');
      await tap(t, 'Borrar perfil');
      await tap(t, 'Cancelar');
      expect((await history.profile()).age, 29);
      await tap(t, 'Borrar perfil');
      await tap(t, 'Borrar');
      expect((await history.profile()).toRow().values, everyElement(isNull));
    },
  );
  test('malformed weights are rejected', () {
    for (final text in ['-1', 'NaN', 'Infinity', '1,2,3', '5e4']) {
      expect(decimalInput(text), isNull);
    }
  });
}
