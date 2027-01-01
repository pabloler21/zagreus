import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zagreus/coaching.dart';
import 'package:zagreus/history.dart';
import 'package:zagreus/main.dart';
import 'package:zagreus/rank.dart';
import 'package:zagreus/style.dart';

import 'bench_ui_test.dart' show screen, still, tap, unsure, until;
import 'capture_test.dart' show FakeAnalysis, FakeCamera;

Coaching coaching(Map<String, double> faults, List<String> flags) =>
    Coaching.parse({
      'version': 2,
      'reps': [RepEvidence(repId: 1, faults: faults, flags: flags).toJson()],
      'patterns': [],
    });

Entry squat({List<String> flags = const ['short_squat'], int day = 2}) => Entry(
  DateTime.utc(2026, 1, day),
  'squat_side',
  8,
  7,
  coaching: coaching({
    'short_squat': 130,
    'torso_lean': 20,
    'incomplete_rise': 170,
  }, flags),
);

class Broken extends History {
  @override
  Future<List<Entry>> all() async => throw StateError('unreadable');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late History history;
  // The default test font is far wider than these: fits would mean nothing.
  setUpAll(() async {
    for (final (family, files) in const [
      ('Coelacanth', ['CoelacanthDisplay-Semibold.otf']),
      (
        'Instrument',
        ['InstrumentSans-Regular.ttf', 'InstrumentSans-Medium.ttf'],
      ),
      ('DMMono', ['DMMono-Regular.ttf']),
    ]) {
      final loader = FontLoader(family);
      for (final file in files) {
        loader.addFont(rootBundle.load('assets/fonts/$file'));
      }
      await loader.load();
    }
  });
  setUp(() {
    rootBundle.clear();
    history = History();
  });

  Future<void> home(
    WidgetTester t, {
    Size size = const Size(390, 844),
    double scale = 1,
  }) async {
    screen(t, size);
    still(t);
    await t.pumpWidget(
      MaterialApp(
        theme: night,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Capture(
          recorder: FakeCamera(),
          analyzer: FakeAnalysis(),
          history: history,
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> back(WidgetTester t) async {
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
  }

  final empty = find.text('Grabá tu serie');
  final bar = find.byType(NavigationBar);
  const label = 'Para la próxima serie de sentadilla';

  testWidgets('without sets home only invites to record', (t) async {
    await home(t);
    expect(empty, findsOneWidget);
    expect(bar, findsOneWidget);
    expect(find.byTooltip('Ajustes'), findsNothing);
    expect(find.text('Historial'), findsOneWidget); // the bar's
  });

  testWidgets('home opens with what to correct in the newest set', (t) async {
    await history.save(squat());
    await history.save(squat(day: 1, flags: []));
    await home(t);
    expect(find.text(label), findsOneWidget);
    expect(find.text('Probá bajar más en cada rep.'), findsOneWidget);
    expect(empty, findsNothing);
    expect(find.text('Grabar serie'), findsOneWidget);
  });

  testWidgets('without a fault or a measurement home names the set', (t) async {
    for (final (entry, text) in [
      (squat(flags: []), 'Sentadilla, 8 reps'),
      (
        Entry(DateTime.utc(2026, 2), 'curl_side', 1, null, manual: true),
        'Curl de bíceps, 1 rep',
      ),
      (Entry(DateTime.utc(2026, 3), 'row', 6, 9), 'Remo con barra, 6 reps'),
    ]) {
      await history.save(entry);
      await home(t);
      expect(find.text('Última serie'), findsOneWidget);
      expect(find.text(text), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a removed exercise or a broken history leaves the empty home', (
    t,
  ) async {
    await history.save(Entry(DateTime.utc(2026), 'gone', 5, 8));
    await home(t);
    expect(empty, findsOneWidget);
    await t.pumpWidget(const SizedBox());
    history = Broken();
    await home(t);
    expect(empty, findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('a set written down on a card shows on the way back', (t) async {
    await home(t);
    await tap(t, 'Grabar serie');
    await tap(t, 'Brazos');
    await tap(t, 'Curl de bíceps');
    await tap(t, 'Registrar serie a mano');
    await t.enterText(find.byType(TextField).first, '8');
    await tap(t, 'Guardar serie');
    await back(t);
    await back(t);
    expect(find.text('Curl de bíceps, 8 reps'), findsOneWidget);
  });

  testWidgets('back goes to Inicio from a tab and leaves the app from it', (
    t,
  ) async {
    var exits = 0;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'SystemNavigator.pop') exits++;
        return null;
      },
    );
    addTearDown(
      () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await home(t);
    for (final tab in ['Historial', 'Perfil']) {
      await tap(t, tab);
      expect(empty, findsNothing);
      expect(find.byTooltip('Volver'), findsNothing);
      await back(t);
      expect(empty, findsOneWidget);
      expect(exits, 0);
    }
    await back(t);
    expect(exits, 1);
  });

  testWidgets('the profile tab opens the data and the coach settings', (
    t,
  ) async {
    await home(t);
    await tap(t, 'Perfil');
    expect(find.textContaining('no consejo médico'), findsOneWidget);
    await tap(t, 'Tus datos');
    expect(find.text('Guardar perfil'), findsOneWidget);
    expect(bar, findsNothing);
    await back(t);
    await tap(t, 'Ajustes del coach');
    expect(find.text('Guardar clave'), findsOneWidget);
    await back(t);
    expect(bar, findsOneWidget);
  });

  testWidgets('the bar hides from the list to the report', (t) async {
    await home(t);
    await unsure(t);
    expect(bar, findsNothing);
    await tap(t, 'Empezar a grabar');
    expect(bar, findsNothing);
    await tap(t, 'Terminar serie');
    expect(bar, findsNothing);
    await tap(t, 'Curl de bíceps');
    expect(find.text('Informe'), findsOneWidget);
    expect(bar, findsNothing);
    await back(t);
    expect(bar, findsOneWidget);
    expect(find.text('Grabar serie'), findsOneWidget);
  });

  // The longest cue of the rules, under the longest wording of the label.
  Entry longest() => Entry(
    DateTime.utc(2026),
    'incline_press',
    8,
    7,
    coaching: coaching({'wrist_return_drift': 30}, ['wrist_return_drift']),
  );

  const full = Profile(weightKg: 80, age: 30, sex: 'male');

  /// A set that counts for the rank, with [fault] flagged as the main one.
  Entry ranked({String exercise = 'squat_side', String? fault}) => Entry(
    DateTime.utc(2026),
    exercise,
    8,
    7,
    load: (kg: 75, perSide: false),
    coaching: Coaching.parse({
      'version': 2,
      'reps': [
        for (var i = 1; i <= 3; i++)
          RepEvidence(
            repId: i,
            faults: {'other': 1.0, ?fault: 30.0},
            flags: [if (fault != null && i == 1) fault],
          ).toJson(),
      ],
      'patterns': [],
    }),
  );

  testWidgets('home shows the rank of the exercise of the last set', (t) async {
    await history.setProfile(full);
    await history.save(ranked());
    await home(t);
    expect(find.byType(RankView), findsNothing);
    // It leads to the ranks, and back returns to home.
    await tap(t, 'Tu rango en sentadilla');
    expect(find.text('Sin rango general'), findsOneWidget);
    expect(find.byType(RankView), findsOneWidget);
    await back(t);
    expect(find.text('Tu rango en sentadilla'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    // Newer, without a rank.
    await history.save(Entry(DateTime.utc(2026, 5), 'curl_side', 5, 8));
    await home(t);
    expect(find.textContaining('Tu rango en'), findsNothing);
  });

  // The longest squat cue, and the longest of any exercise with a rank.
  for (final (exercise, fault) in [
    ('squat_side', 'torso_lean'),
    ('bench_side', 'bench_return_drift'),
  ]) {
    testWidgets('record stays on screen under the rank of $exercise', (
      t,
    ) async {
      await history.setProfile(full);
      await history.save(ranked(exercise: exercise, fault: fault));
      await home(t, size: const Size(360, 640));
      await until(t, find.text('Ejemplo del movimiento'));
      await t.pumpAndSettle();
      expect(find.textContaining('Tu rango en'), findsOneWidget);
      expect(t.takeException(), isNull);
      expect(find.text('Grabar serie').hitTestable(), findsOneWidget);
      expect(
        t.getBottomLeft(find.byType(FilledButton)).dy,
        lessThanOrEqualTo(t.getTopLeft(bar).dy),
      );
    });
  }

  testWidgets('home with a rank at 320 px and text at 200 %', (t) async {
    await history.setProfile(full);
    await history.save(ranked(exercise: 'bench_side'));
    await home(t, size: const Size(320, 640), scale: 2);
    await until(t, find.text('Ejemplo del movimiento'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    await t.scrollUntilVisible(
      find.text('Grabar serie'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
  });

  Future<void> profileTab(
    WidgetTester t, {
    Size size = const Size(390, 1600),
    double scale = 1,
  }) async {
    await home(t, size: size, scale: scale);
    await tap(t, 'Perfil');
  }

  const none = 'Sin rango general';

  testWidgets('an empty profile says what the rank needs', (t) async {
    await profileTab(t);
    expect(find.text(none), findsOneWidget);
    expect(
      find.textContaining('El general es el promedio de los tres.'),
      findsOneWidget,
    );
    expect(find.text('Sin rango'), findsNWidgets(3));
    for (final name in ['Sentadilla', 'Press de banca', 'Peso muerto']) {
      expect(find.text(name), findsOneWidget);
    }
    expect(
      find.text('El rango necesita tu peso, tu edad y tu sexo.'),
      findsOneWidget,
    );
    await tap(t, 'Qué es este rango');
    expect(find.textContaining('openpowerlifting.org'), findsOneWidget);
    expect(find.textContaining('De menor a mayor: '), findsOneWidget);
    expect(find.text('Tus datos'), findsOneWidget);
    expect(find.text('Ajustes del coach'), findsOneWidget);
  });

  testWidgets('one rank shows, and only the missing data is named', (t) async {
    await history.setProfile(full);
    await history.save(ranked());
    await profileTab(t);
    expect(find.byType(RankView), findsOneWidget);
    expect(find.text('Sin rango'), findsNWidgets(2));
    expect(find.text(none), findsOneWidget);
    expect(find.textContaining('El rango necesita'), findsNothing);
    await t.pumpWidget(const SizedBox());
    history = History();
    await history.setProfile(const Profile(weightKg: 80));
    await profileTab(t);
    expect(find.text('El rango necesita tu edad y tu sexo.'), findsOneWidget);
  });

  testWidgets('the three ranks make the overall one', (t) async {
    await history.setProfile(full);
    for (final id in ['squat_side', 'bench_side', 'deadlift']) {
      await history.save(ranked(exercise: id));
    }
    await profileTab(t);
    expect(find.text('Rango general'), findsOneWidget);
    expect(find.byType(RankView), findsNWidgets(3));
    expect(find.byType(RankBar), findsNWidgets(4));
    expect(t.widget<Emblem>(find.byType(Emblem).first).size, 84);
    expect(find.text(none), findsNothing);
  });

  testWidgets('under 18 there are no ranks', (t) async {
    await history.setProfile(const Profile(weightKg: 60, age: 17, sex: 'male'));
    await history.save(ranked());
    await profileTab(t);
    expect(
      find.text('Los rangos son para mayores de 18 años.'),
      findsOneWidget,
    );
    expect(find.byType(RankView), findsNothing);
    expect(find.text('Sin rango'), findsNothing);
    expect(find.text('Tus datos'), findsOneWidget);
  });

  testWidgets('the profile tab reads again after the data changes', (t) async {
    await history.save(ranked());
    await profileTab(t);
    await tap(t, 'Tus datos');
    await history.setProfile(full);
    await back(t);
    expect(find.byType(RankView), findsOneWidget);
  });

  testWidgets('a broken history leaves the profile without ranks', (t) async {
    history = Broken();
    await profileTab(t);
    expect(find.text('Tus datos'), findsOneWidget);
    expect(find.text(none), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('the ranked profile fits 320 px with text at 200 %', (t) async {
    await history.setProfile(full);
    for (final id in ['squat_side', 'bench_side', 'deadlift']) {
      await history.save(ranked(exercise: id));
    }
    await profileTab(t, size: const Size(320, 640), scale: 2);
    expect(t.takeException(), isNull);
    await tap(t, 'Qué es este rango');
    await tap(t, 'Ajustes del coach');
    expect(t.takeException(), isNull);
  });

  for (final size in const [Size(360, 640), Size(412, 915)]) {
    testWidgets('record is on screen without scrolling at $size', (t) async {
      for (final entry in [null, squat(), longest()]) {
        history = History();
        if (entry != null) await history.save(entry);
        await home(t, size: size);
        if (entry != null) {
          await until(t, find.text('Ejemplo del movimiento'));
          await t.pumpAndSettle();
          expect(find.text('Ejemplo del movimiento'), findsOneWidget);
        }
        expect(t.takeException(), isNull);
        expect(find.text('Grabar serie').hitTestable(), findsOneWidget);
        expect(
          t.getBottomLeft(find.byType(FilledButton)).dy,
          lessThanOrEqualTo(t.getTopLeft(bar).dy),
        );
        await t.pumpWidget(const SizedBox());
      }
    });
  }

  for (final width in [320.0, 360.0]) {
    testWidgets('nothing overflows at $width with text at 200 %', (t) async {
      for (final entry in [null, longest()]) {
        history = History();
        if (entry != null) await history.save(entry);
        await home(t, size: Size(width, 640), scale: 2);
        if (entry != null) {
          await until(t, find.text('Ejemplo del movimiento'));
          await t.pumpAndSettle();
        }
        expect(t.takeException(), isNull);
        await t.scrollUntilVisible(
          find.text('Grabar serie'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        for (final tab in ['Historial', 'Perfil']) {
          await tap(t, tab);
          expect(t.takeException(), isNull);
        }
        await t.pumpWidget(const SizedBox());
      }
    });
  }
}
