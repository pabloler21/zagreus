import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yaml/yaml.dart';
import 'package:zagreus/coaching.dart';
import 'package:zagreus/fold.dart';
import 'package:zagreus/history.dart';
import 'package:zagreus/main_fault.dart';
import 'package:zagreus/style.dart';

import 'bench_ui_test.dart' show screen, tap;

final thisYear = DateTime.now().year;

/// Two reps of a curl, the second past the limit of the card's first fault.
(Coaching, String) faulty() {
  final card =
      loadYaml(File('../rules/curl_side.yaml').readAsStringSync()) as Map;
  final ids = [for (final f in card['faults'] as List) f['id'] as String];
  Map<String, dynamic> rep(int n) => {
    ...const RepEvidence(repId: 0).toJson(),
    'rep_id': n,
    'faults': {for (final id in ids) id: 50},
    'flags': [if (n == 2) ids.first],
  };
  final coaching = Coaching.parse({
    'version': 2,
    'reps': [rep(1), rep(2)],
    'patterns': [],
  });
  return (coaching, mainFault(card, coaching.reps)!.phrase);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(rootBundle.clear);

  Future<History> saved(List<Entry> entries) async {
    final history = History();
    // The newest is saved last and listed first.
    for (final e in entries.reversed) {
      await history.save(e);
    }
    return history;
  }

  Future<void> open(
    WidgetTester t,
    List<Entry> entries, {
    History? history,
    Size size = const Size(390, 880),
    double scale = 1,
  }) async {
    screen(t, size);
    final store = history ?? await saved(entries);
    await t.pumpWidget(
      MaterialApp(
        theme: night,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: ProgressPage(store),
      ),
    );
    await t.pumpAndSettle();
  }

  Entry curl({int reps = 8, Load? load, Coaching? coaching, double? score}) =>
      Entry(
        DateTime(thisYear, 1, 1, 14, 5),
        'curl_side',
        reps,
        score,
        load: load,
        coaching: coaching,
      );

  testWidgets('a row tells exercise, local time, reps, kilos and score', (
    t,
  ) async {
    final semantics = t.ensureSemantics();
    await open(t, [
      curl(score: 9.5, load: (kg: 75, perSide: false)),
      Entry(
        DateTime(thisYear - 1, 6, 3, 9, 7),
        'curl_side',
        1,
        null,
        load: (kg: 12.5, perSide: true),
      ),
    ]);
    expect(
      find.text('1 de enero a las 14:05 · 8 reps · 75 kg'),
      findsOneWidget,
    );
    expect(
      find.text(
        '3 de junio de ${thisYear - 1} a las 09:07 · 1 rep · '
        '12,5 kg por lado',
      ),
      findsOneWidget,
    );
    expect(find.text('9.5'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('nota 9.5')), findsOneWidget);
    expect(find.byType(Fold), findsNWidgets(2));
    // One exercise needs no filter.
    expect(find.byType(ChoiceChip), findsNothing);
    semantics.dispose();
  });

  testWidgets('an opened set tells the fault and keeps open after its load', (
    t,
  ) async {
    final (coaching, phrase) = faulty();
    await open(t, [curl(score: 7, coaching: coaching)]);
    expect(find.text('1 de enero a las 14:05 · 8 reps'), findsOneWidget);
    await tap(t, '1 de enero a las 14:05 · 8 reps');
    expect(find.text(phrase), findsOneWidget);
    expect(find.text('Registro manual, sin nota'), findsNothing);
    await tap(t, 'Agregar carga');
    await t.enterText(find.byType(TextField), '75');
    await tap(t, 'Guardar carga');
    expect(
      find.text('1 de enero a las 14:05 · 8 reps · 75 kg'),
      findsOneWidget,
    );
    expect(find.text('Editar carga'), findsOneWidget);
    expect(find.text(phrase), findsOneWidget);
  });

  testWidgets('old, manual and unknown sets open without a fault', (t) async {
    await open(t, [
      Entry(DateTime(thisYear, 3, 2, 8), 'curl_side', 5, 8),
      Entry(DateTime(thisYear, 3, 1, 8), 'gone', 4, null, manual: true),
      Entry(DateTime(thisYear, 2, 1, 8), 'curl_side', 3, null),
    ]);
    expect(find.text('Serie sin identificar'), findsNWidgets(2)); // chip, row
    await tap(t, '2 de marzo a las 08:00 · 5 reps');
    expect(find.text('Agregar carga'), findsOneWidget);
    expect(find.text('Registro manual, sin nota'), findsNothing);
    await tap(t, '1 de marzo a las 08:00 · 4 reps');
    expect(find.text('Registro manual, sin nota'), findsOneWidget);
    await tap(t, '1 de febrero a las 08:00 · 3 reps');
    expect(find.text('Sin nota'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('filters by exercise and clearing goes back to all', (t) async {
    final history = await saved([
      curl(),
      Entry(DateTime(thisYear, 1, 1, 10), 'gone', 3, null),
    ]);
    await open(t, [], history: history);
    ChoiceChip chip(String name) =>
        t.widget(find.widgetWithText(ChoiceChip, name));
    expect(chip('Todas').selected, isTrue);
    expect(
      t.getSize(find.widgetWithText(ChoiceChip, 'Todas')).height,
      greaterThanOrEqualTo(48),
    );
    expect(find.byType(Fold), findsNWidgets(2));
    final unknown = find.widgetWithText(ChoiceChip, 'Serie sin identificar');
    await t.ensureVisible(unknown);
    await t.pumpAndSettle();
    await t.tap(unknown);
    await t.pumpAndSettle();
    expect(find.byType(Fold), findsOneWidget);
    await tap(t, 'Borrar historial');
    await tap(t, 'Borrar');
    expect(find.text('Todavía no hay series.'), findsOneWidget);
  });

  testWidgets('fits a narrow phone with large text', (t) async {
    final (coaching, phrase) = faulty();
    await open(
      t,
      [
        curl(score: 10, coaching: coaching, load: (kg: 12.5, perSide: true)),
        Entry(DateTime(thisYear - 1), 'gone', 3, null, manual: true),
      ],
      size: const Size(320, 700),
      scale: 2,
    );
    final row = find.text('1 de enero a las 14:05 · 8 reps · 12,5 kg por lado');
    await t.ensureVisible(row);
    await t.pumpAndSettle();
    await t.tap(row);
    await t.pumpAndSettle();
    expect(find.text(phrase), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  test('the load label uses a comma and no trailing zero', () {
    expect(curl().loadLabel, 'Agregar carga');
    expect(
      curl(load: (kg: 75, perSide: false)).loadLabel,
      '75 kg en total · Editar',
    );
    expect(
      curl(load: (kg: 11.25, perSide: true)).loadLabel,
      '11,25 kg por lado · Editar',
    );
  });
}
