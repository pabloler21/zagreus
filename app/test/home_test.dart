import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zagreus/coaching.dart';
import 'package:zagreus/history.dart';
import 'package:zagreus/main.dart';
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
