import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zagreus/provider.dart';

void main() {
  testWidgets('empty coach key is rejected locally', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: CoachSettings()));
    await tester.tap(find.text('Guardar clave'));
    await tester.pump();
    expect(find.text('Ingresá una clave antes de guardarla.'), findsOneWidget);
  });

  testWidgets('canceling key deletion does not access secure storage', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: CoachSettings()));
    await tester.tap(find.text('Borrar clave'));
    await tester.pumpAndSettle();
    expect(find.text('¿Borrar la clave guardada?'), findsOneWidget);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(find.text('Clave borrada.'), findsNothing);
  });
}
