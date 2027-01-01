import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zagreus/coach.dart';
import 'package:zagreus/coaching.dart';
import 'package:zagreus/history.dart';
import 'package:zagreus/main.dart';
import 'package:zagreus/offline.dart';
import 'package:zagreus/result.dart';
import 'package:zagreus/session.dart';
import 'package:zagreus/style.dart';

import 'bench_ui_test.dart' show bench, screen, tap, unsure;
import 'capture_test.dart' show FakeCamera;

/// The fake coach: records requests and answers when told to.
class Fake {
  final requests = <Json>[];
  Completer<List<CoachPoint>> pending = Completer();
  Future<List<CoachPoint>> call(Json request) {
    requests.add(request);
    return (pending = Completer()).future;
  }

  void answer({
    String suggestion = 'Probá ir más lento.',
    String why = 'Por el apuro.',
  }) => pending.complete([
    CoachPoint(
      (
        id: 'steady',
        reps: const [],
        side: null,
        from: null,
        to: null,
        unit: '',
      ),
      'Observado.',
      why,
      suggestion,
    ),
  ]);
}

/// No file: deleting one would never finish inside the test's fake clock.
class NoVideo extends FakeCamera {
  @override
  Future<String> stop() async => '';
}

class Recorded implements Analyzer {
  @override
  Future<Report> choose(String exercise) async => report;
  Recorded(this.report);
  Report report;
  @override
  Future<Report> analyze(
    String path,
    void Function(String) progress, {
    String? exercise,
  }) async => report;
}

/// A bench report without replay, carrying the given measurements.
Json described({
  List<double?> drift = const [15, 4],
  List<Map<String, Object?>> patterns = const [],
  int? lowering = 800,
}) => bench(drift: drift)
  ..remove('replay')
  ..['coaching'] = {
    'version': 1,
    'reps': [
      for (var i = 0; i < drift.length; i++)
        RepEvidence(repId: i + 1, loweringMs: lowering).toJson(),
    ],
    'patterns': patterns,
  };

Map<String, Object?> found(
  String id, {
  List<int> reps = const [1],
  num? from,
  num? to,
  String unit = 'deg',
}) => {
  'id': id,
  'reps': reps,
  'side': null,
  'from': from,
  'to': to,
  'unit': unit,
};

final brief = found('lowering_brief', to: 800, unit: 'ms');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late History history;
  late Fake fake;
  late Map<String, Report> demos;
  setUpAll(() async {
    demos = {
      for (final name in [
        'curl_side',
        'shoulder_press_front',
        'squat_side',
        'bench_side',
      ])
        name: await example('coach_$name'),
    };
  });
  setUp(() {
    // Futures cached outside a test's fake clock never complete inside it.
    rootBundle.clear();
    history = History();
    fake = Fake();
  });

  Future<void> show(
    WidgetTester t,
    Report report, {
    String? entryId,
    double scale = 1,
    Size size = const Size(390, 4000),
    String path = '',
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
        home: Scaffold(
          body: Result(
            report,
            path,
            () {},
            store: history,
            entryId: entryId,
            coach: fake.call,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  final consult = find.text('Consultar al coach');

  Future<void> accept(WidgetTester t) async {
    await t.tap(consult);
    await t.pumpAndSettle();
    await t.tap(find.text('Aceptar y enviar'));
    await t.pump();
    await t.pump();
  }

  testWidgets('a report without coaching renders as before', (t) async {
    await show(t, Report.parse(bench()..remove('replay')));
    expect(find.text('Coach', skipOffstage: false), findsNothing);
    expect(find.text('Consultar al coach', skipOffstage: false), findsNothing);
    expect(find.textContaining('Recorrido', skipOffstage: false), findsNothing);
    await tap(t, 'Cada repetición');
    expect(find.textContaining('Bajada 0,8 s'), findsWidgets);
    expect(find.textContaining('Retorno 15,0°'), findsOneWidget);
  });

  testWidgets('each demo says what happened and covers repeated cards', (
    t,
  ) async {
    for (final (name, title, cards) in [
      ('curl_side', 'El brazo se movió más hacia el final', 0),
      ('shoulder_press_front', 'El brazo izquierdo quedó más corto', 0),
      ('squat_side', 'El recorrido se acortó', 0),
      ('bench_side', 'La muñeca terminó más corrida hacia el final', 0),
    ]) {
      final report = demos[name]!;
      await t.pumpWidget(const SizedBox());
      await show(t, report);
      expect(t.takeException(), isNull);
      await tap(t, 'Todas las observaciones');
      expect(find.text(title), findsOneWidget, reason: name);
      expect(find.textContaining('  ·  Δ '), findsNWidgets(cards));
      expect(find.text('Nota experimental'), findsOneWidget);
      await tap(t, 'Cada repetición');
      expect(find.textContaining('· Recorrido '), findsNWidgets(6));
      expect(find.textContaining('Bajada 0.'), findsNothing);
      await tap(t, 'Coach');
      expect(consult, findsOneWidget);
    }
  });

  testWidgets('a flagged rep that no pattern covers keeps its card', (t) async {
    await show(t, Report.parse(described(drift: [15, 14], patterns: [brief])));
    await tap(t, 'Todas las observaciones');
    expect(find.textContaining('  ·  Δ '), findsNWidgets(2));
    await t.pumpWidget(const SizedBox());
    await show(
      t,
      Report.parse(
        described(
          drift: [15, 14],
          patterns: [
            found('deviation_grows', reps: [2], from: 2, to: 14),
          ],
        ),
      ),
    );
    await tap(t, 'Todas las observaciones');
    expect(find.textContaining('REP 01  ·'), findsOneWidget);
    expect(find.textContaining('REP 02  ·'), findsNothing);
    expect(find.textContaining('Ninguna repetición'), findsNothing);
  });

  testWidgets('steady is hidden next to flags and unknowns are dashes', (
    t,
  ) async {
    final steady = found('steady', reps: [1, 2], unit: '');
    await show(t, Report.parse(described(patterns: [steady])));
    expect(find.text('Serie pareja', skipOffstage: false), findsNothing);
    // Its only evidence would contradict the card.
    expect(find.text('Coach', skipOffstage: false), findsNothing);
    await t.pumpWidget(const SizedBox());
    await show(
      t,
      Report.parse(
        described(drift: [4, 4], patterns: [steady], lowering: null),
      ),
    );
    await tap(t, 'Todas las observaciones');
    await tap(t, 'Cada repetición');
    await tap(t, 'Coach');
    expect(find.text('Serie pareja'), findsOneWidget);
    expect(consult, findsOneWidget);
    expect(
      find.text('Ninguna repetición superó el límite de esta nota.'),
      findsOneWidget,
    );
    expect(find.textContaining('Retorno 4°\n'), findsNWidgets(2));
    expect(
      find.textContaining('Bajada — · Subida — · Recorrido —'),
      findsNWidgets(2),
    );
    expect(find.textContaining('0,0'), findsNothing);
  });

  testWidgets('one rep without patterns says so and offers no coach', (
    t,
  ) async {
    await show(t, Report.parse(described(drift: [4])));
    await tap(t, 'Todas las observaciones');
    expect(
      find.text('No hubo cambios para destacar con lo que se pudo medir.'),
      findsOneWidget,
    );
    expect(find.text('Coach', skipOffstage: false), findsNothing);
  });

  testWidgets('the fold holds every finding', (t) async {
    await show(
      t,
      Report.parse(
        described(
          patterns: [
            brief,
            found('lifting_brief', to: 400, unit: 'ms'),
            found('range_shorter', from: 90, to: 70),
            found('torso_moves', to: 20),
          ],
        ),
      ),
    );
    expect(find.text('El torso se balanceó'), findsNothing);
    await tap(t, 'Todas las observaciones');
    expect(find.text('Ver más'), findsNothing);
    expect(find.text('El torso se balanceó'), findsOneWidget);
  });

  testWidgets('the first send explains itself and cancel sends nothing', (
    t,
  ) async {
    await history.setShareHistory(true);
    await show(t, demos['curl_side']!, entryId: null);
    await tap(t, 'Coach');
    await t.tap(consult);
    await t.pumpAndSettle();
    expect(find.textContaining('Nunca el video'), findsOneWidget);
    // A demo is never saved, so the permission does not apply to it.
    expect(find.textContaining('También la carga'), findsNothing);
    await t.tap(find.text('Cancelar'));
    await t.pumpAndSettle();
    expect(fake.requests, isEmpty);
    expect(await history.coachAccepted(), isFalse);
    await accept(t);
    expect(await history.coachAccepted(), isTrue);
    fake.answer();
    await t.pumpAndSettle();
    expect(find.text('COACH   /   SIMULACIÓN'), findsOneWidget);
    expect(find.text('Observado.'), findsOneWidget);
    expect(find.text('Puede ser: Por el apuro.'), findsOneWidget);
    expect(find.text('Probá: Ir más lento.'), findsOneWidget);
    expect(fake.requests.single.keys, isNot(contains('load')));
    expect(await history.all(), isEmpty);
  });

  testWidgets('a double tap sends once and an error can be retried', (t) async {
    await history.acceptCoach();
    await show(t, demos['bench_side']!);
    await tap(t, 'Coach');
    await t.tap(consult);
    await t.tap(consult);
    await t.pump();
    await t.pump();
    expect(fake.requests, hasLength(1));
    fake.pending.completeError(const Failure('Sin red.'));
    await t.pumpAndSettle();
    expect(find.text('Sin red.'), findsOneWidget);
    expect(find.text('Todas las observaciones'), findsOneWidget);
    await t.tap(consult);
    await t.pump();
    await t.pump();
    fake.pending.completeError(StateError('boom'));
    await t.pumpAndSettle();
    expect(find.textContaining('No pudimos consultar'), findsOneWidget);
    await t.tap(consult);
    await t.pump();
    await t.pump();
    // The model's own labels are dropped.
    fake.answer(
      suggestion: 'PROBÁ: contar en voz baja.',
      why: 'Puede ser que sea el apuro.',
    );
    await t.pumpAndSettle();
    expect(find.text('Probá: Contar en voz baja.'), findsOneWidget);
    expect(find.text('Puede ser: Sea el apuro.'), findsOneWidget);
    expect(find.textContaining('No pudimos'), findsNothing);
  });

  testWidgets('load and history follow the permission at the time of asking', (
    t,
  ) async {
    final report = demos['curl_side']!;
    final current = Entry.fromReport(report);
    final older = Entry(
      current.date.subtract(const Duration(days: 1)),
      'curl_side',
      6,
      9,
      load: (kg: 10, perSide: true),
      coaching: report.coaching,
    );
    await history.save(older);
    await history.save(current);
    await history.acceptCoach();
    for (final share in [false, true]) {
      await history.setShareHistory(share);
      await t.pumpWidget(const SizedBox());
      await show(t, report, entryId: current.id, path: 'video.mp4');
      // Edited after the report was shown.
      await history.setLoad(current.id, (kg: 12.5, perSide: false));
      await tap(t, 'Coach');
      await t.tap(consult);
      await t.pumpAndSettle(const Duration(milliseconds: 20));
    }
    expect(fake.requests.first.keys, isNot(contains('load')));
    expect(fake.requests.first.keys, isNot(contains('previous_load')));
    expect(fake.requests.last['load'], {'kg': 12.5, 'per_side': false});
    expect(fake.requests.last['previous_load'], {'kg': 10.0, 'per_side': true});
  });

  testWidgets('scrolling away or closing keeps the pending answer', (t) async {
    await history.acceptCoach();
    await show(t, demos['squat_side']!, size: const Size(390, 600));
    await tap(t, 'Coach');
    await t.ensureVisible(consult);
    await t.pumpAndSettle();
    await t.tap(consult);
    await t.pump();
    await t.drag(find.byType(Scrollable).first, const Offset(0, 3000));
    await t.pump();
    await tap(t, 'Coach');
    fake.answer();
    await t.pumpAndSettle();
    await tap(t, 'Coach');
    expect(find.text('Observado.'), findsOneWidget);
    expect(fake.requests, hasLength(1));
  });

  Future<void> capture(WidgetTester t, Recorded analysis) async {
    screen(t, const Size(390, 4000));
    await t.pumpWidget(
      MaterialApp(
        theme: night,
        home: Capture(
          recorder: NoVideo(),
          analyzer: analysis,
          history: history,
          coach: fake.call,
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> record(WidgetTester t, [String name = 'Curl de bíceps']) async {
    await tap(t, 'Empezar a grabar');
    await tap(t, 'Terminar serie');
    // A set recorded again from its report keeps the exercise already chosen.
    if (find.text('¿Qué ejercicio fue?').evaluate().isNotEmpty) {
      await tap(t, name);
    }
  }

  testWidgets('a late answer never reaches another set', (t) async {
    await history.acceptCoach();
    await capture(t, Recorded(demos['curl_side']!));
    await unsure(t);
    await record(t);
    // Without a file the report offers "Volver", which records another set.
    for (final home in [false, true]) {
      await tap(t, 'Coach');
      await t.tap(consult);
      await t.pump();
      await t.pump();
      final late = fake.pending;
      if (home) {
        await t.tap(find.byTooltip('Volver al inicio'));
        await t.pumpAndSettle();
        await unsure(t);
      } else {
        await tap(t, 'Volver');
      }
      await record(t);
      late.complete(const []);
      await t.pumpAndSettle();
      await tap(t, 'Coach');
      expect(find.textContaining('COACH   '), findsNothing);
      expect(consult, findsOneWidget);
      await tap(t, 'Coach');
    }
  });

  testWidgets('the previous set is compared on the phone without permission', (
    t,
  ) async {
    final report = demos['curl_side']!;
    final data = report.coaching!.toJson();
    for (final rep in data['reps'] as List) {
      rep['range_deg'] = 170.0;
    }
    await history.save(
      Entry(
        DateTime.utc(2026),
        'curl_side',
        6,
        9,
        coaching: Coaching.parse({...data, 'patterns': []}),
      ),
    );
    await history.acceptCoach();
    await capture(t, Recorded(report));
    await unsure(t);
    await record(t);
    await tap(t, 'Todas las observaciones');
    expect(find.text('Frente a la serie anterior'), findsOneWidget);
    await tap(t, 'Coach');
    await t.tap(consult);
    await t.pump();
    await t.pump();
    expect(
      (fake.requests.single['patterns'] as List).map((p) => p['id']),
      everyElement(isNot(startsWith('previous_'))),
    );
  });

  testWidgets('the question hides the coach until confirmed', (t) async {
    await capture(t, Recorded(demos['bench_side']!));
    await unsure(t);
    await tap(t, 'Empezar a grabar');
    await tap(t, 'Terminar serie');
    expect(find.text('Coach', skipOffstage: false), findsNothing);
    expect(
      find.text('Todas las observaciones', skipOffstage: false),
      findsNothing,
    );
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(consult, findsNothing);
    expect(fake.requests, isEmpty);
    expect(await history.all(), isEmpty);
  });

  testWidgets('compact screen with large text does not overflow', (t) async {
    await show(
      t,
      demos['shoulder_press_front']!,
      size: const Size(320, 568),
      scale: 1.5,
    );
    final list = find.byType(Scrollable).first;
    await tap(t, 'Coach');
    await t.ensureVisible(consult);
    await t.pumpAndSettle();
    await accept(t);
    expect(t.takeException(), isNull);
    fake.answer();
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.text('Volver'), 150, scrollable: list);
    expect(t.takeException(), isNull);
  });
}
