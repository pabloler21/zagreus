import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zagreus/provider.dart';
import 'package:zagreus/workout.dart';

class _Broken extends History {
  @override
  Future<void> setGoal(Goal? goal) async => throw StateError('disk');
}

void main() {
  Future<History> open(WidgetTester tester, [History? history]) async {
    tester.view.physicalSize = const Size(390, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final used = history ?? History();
    await tester.pumpWidget(MaterialApp(home: CoachSettings(used)));
    await tester.pumpAndSettle();
    return used;
  }

  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  testWidgets('empty coach key is rejected locally', (tester) async {
    await open(tester);
    await tester.tap(find.text('Guardar clave'));
    await tester.pump();
    expect(find.text('Ingresá una clave antes de guardarla.'), findsOneWidget);
  });

  testWidgets('canceling key deletion does not access secure storage', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({'openrouter_key': 'fake'});
    await open(tester);
    await tester.tap(find.text('Borrar clave'));
    await tester.pumpAndSettle();
    expect(find.text('¿Borrar la clave guardada?'), findsOneWidget);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(find.text('Clave borrada.'), findsNothing);
    expect(
      await const FlutterSecureStorage().read(key: 'openrouter_key'),
      'fake',
    );
  });

  testWidgets('model, goal and permission are stored; the key is never shown', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({
      'openrouter_key': 'fake-secret',
      'openrouter_model': 'a/stored',
    });
    final history = await open(tester);
    expect(find.text('a/stored'), findsOneWidget);
    expect(find.textContaining('fake-secret'), findsNothing);
    expect(await history.shareHistory(), isFalse);
    await tester.enterText(find.byType(TextField).last, '  a/other ');
    await tester.tap(find.text('Guardar modelo'));
    await tester.pumpAndSettle();
    expect(
      await const FlutterSecureStorage().read(key: 'openrouter_model'),
      'a/other',
    );
    await tester.tap(find.text('Músculo'));
    await tester.pumpAndSettle();
    expect(await history.goal(), Goal.muscle);
    await tester.tap(find.text('Sin definir'));
    await tester.pumpAndSettle();
    expect(await history.goal(), isNull);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(await history.shareHistory(), isTrue);
  });

  testWidgets('a failed save is reported', (tester) async {
    await open(tester, _Broken());
    await tester.tap(find.text('Fuerza'));
    await tester.pumpAndSettle();
    expect(find.text('No se pudo guardar. Probá de nuevo.'), findsOneWidget);
  });

  test('a missing key or model fails before any request', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    Future<void> fails(String text) => expectLater(
      requestCoach({}),
      throwsA(
        isA<Object>().having((e) => (e as dynamic).message, 'message', text),
      ),
    );
    await fails(
      'Guardá tu clave en Ajustes del coach. El informe local sigue acá.',
    );
    FlutterSecureStorage.setMockInitialValues({
      'openrouter_key': 'fake',
      'openrouter_model': '  ',
    });
    await fails(
      'Elegí un modelo en Ajustes del coach. El informe local sigue acá.',
    );
  });
}
