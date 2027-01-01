import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zagreus/catalog_page.dart';
import 'package:zagreus/history.dart';
import 'package:zagreus/style.dart';

import 'bench_ui_test.dart' show screen, tap;

class Broken extends History {
  @override
  Future<List<Entry>> all() async => throw StateError('no storage');
}

Entry logged(int day, String exercise, {bool manual = false}) =>
    Entry(DateTime.utc(2026, 1, day), exercise, 5, null, manual: manual);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('recents are three different exercises, newest first', () {
    expect(recentExercises([]), isEmpty);
    expect(
      recentExercises([
        logged(2, 'row'),
        logged(5, 'curl_side'),
        logged(6, 'curl_side'),
        logged(4, 'lunge', manual: true),
        logged(1, 'crunch'),
      ]),
      ['curl_side', 'lunge', 'row'],
    );
  });

  Future<void> list(
    WidgetTester t,
    History history, {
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
        home: CatalogPage(history),
      ),
    );
    await t.pumpAndSettle();
  }

  Finder tiles() => find.byWidgetPredicate(
    (w) =>
        w.key is ValueKey<String> &&
        (w.key! as ValueKey<String>).value.startsWith('coach_'),
  );

  testWidgets('groups open one at a time and say so', (t) async {
    await list(t, History());
    expect(find.text('¿Qué vas a hacer?'), findsOneWidget);
    expect(find.text('RECIENTES'), findsNothing);
    expect(find.text('POR MÚSCULO'), findsOneWidget);
    expect(find.text('No sé cuál es'), findsOneWidget);
    expect(find.text('3 ejercicios'), findsNWidgets(2));
    expect(find.text('4 ejercicios'), findsOneWidget);
    expect(find.text('2 ejercicios'), findsNWidgets(3));
    expect(tiles(), findsNothing);
    Matcher expanded(bool value) =>
        isSemantics(hasExpandedState: true, isExpanded: value);
    expect(t.getSemantics(find.text('Pecho')), expanded(false));
    await tap(t, 'Pecho');
    expect(tiles(), findsNWidgets(3));
    expect(find.text('De costado'), findsNWidgets(3));
    expect(t.getSemantics(find.text('Pecho')), expanded(true));
    await tap(t, 'Hombros');
    expect(tiles(), findsNWidgets(2));
    expect(find.byKey(const Key('coach_bench_side')), findsNothing);
    await tap(t, 'Hombros');
    expect(tiles(), findsNothing);
  });

  testWidgets('recents come from history, manual sets included', (t) async {
    final history = History();
    await history.save(logged(1, 'row'));
    await history.save(logged(3, 'lunge', manual: true));
    await history.save(logged(2, 'gone_exercise'));
    await list(t, history);
    expect(find.text('RECIENTES'), findsOneWidget);
    expect(tiles(), findsNWidgets(2));
    expect(
      t.getTopLeft(find.text('Zancadas')).dy,
      lessThan(t.getTopLeft(find.text('Remo con barra')).dy),
    );
  });

  testWidgets('a history that cannot be read does not block the list', (
    t,
  ) async {
    await list(t, Broken());
    expect(find.text('RECIENTES'), findsNothing);
    await tap(t, 'Pecho');
    expect(tiles(), findsNWidgets(3));
  });

  testWidgets('the list fits a small screen with large text', (t) async {
    final history = History();
    await history.save(logged(1, 'shoulder_press_front'));
    await list(t, history, size: const Size(320, 568), scale: 2);
    await t.scrollUntilVisible(find.text('Core'), 150);
    await tap(t, 'Core');
    await t.scrollUntilVisible(find.text('No sé cuál es'), 150);
    expect(t.takeException(), isNull);
  });
}
