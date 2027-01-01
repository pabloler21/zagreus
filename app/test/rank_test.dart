import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zagreus/rank.dart';
import 'package:zagreus/strength.dart';
import 'package:zagreus/style.dart';

const ids = [
  'iron',
  'bronze',
  'silver',
  'gold',
  'amber',
  'orichalcum',
  'adamant',
  'ceraunia',
  'ichor',
];

Placement placed({
  String id = 'silver',
  String name = 'Plata',
  int position = 3,
  int? division = 2,
  double progress = .6,
  NextStep? next = (name: 'Plata', division: 1, missingKg: 1.5),
  ({String name, double? missingKg})? nextRank = (name: 'Oro', missingKg: 6),
}) => Placement(
  id: id,
  name: name,
  position: position,
  division: division,
  progress: progress,
  next: next,
  nextRank: nextRank,
);

final ichor = placed(
  id: 'ichor',
  name: 'Ícor',
  position: 9,
  division: null,
  progress: 1,
  next: null,
  nextRank: null,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // The default test font is far wider than these: fits would mean nothing.
  setUpAll(() async {
    for (final (family, file) in const [
      ('Coelacanth', 'CoelacanthDisplay-Semibold.otf'),
      ('Instrument', 'InstrumentSans-Regular.ttf'),
    ]) {
      final loader = FontLoader(family)
        ..addFont(rootBundle.load('assets/fonts/$file'));
      await loader.load();
    }
  });
  setUp(rootBundle.clear);

  Future<void> show(WidgetTester t, Widget child, {double scale = 1}) async {
    await t.pumpWidget(
      MaterialApp(
        theme: night,
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: Scaffold(
            body: SingleChildScrollView(padding: page, child: child),
          ),
        ),
      ),
    );
    // The asset is read outside fake time.
    await t.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
    await t.pumpAndSettle();
  }

  Finder painted() => find.descendant(
    of: find.byType(Emblem),
    matching: find.byType(CustomPaint),
  );

  testWidgets('every emblem file parses and draws', (t) async {
    for (final id in ids) {
      await show(t, Emblem(id, key: ValueKey(id)));
      bool drawn(Symbol method, List<dynamic> args) =>
          method == #drawPath &&
          !(args[0] as Path).getBounds().isEmpty &&
          (args[1] as Paint).color.toARGB32() == ink.toARGB32();
      expect(painted(), paints..something(drawn), reason: id);
    }
  });

  testWidgets('a missing emblem leaves its space', (t) async {
    await show(t, const Center(child: Emblem('nope', size: 60)));
    expect(t.takeException(), isNull);
    expect(t.getSize(find.byType(Emblem)), const Size(60, 60));
    expect(painted(), findsNothing);
  });

  test('a command the emblems do not use is an error', () {
    expect(
      emblemPath('M1 2L3 4 5 6h-1.5v.5zZ').getBounds(),
      const Rect.fromLTRB(1, 2, 5, 6.5),
    );
    expect(() => emblemPath('M0 0C1 1 2 2 3 3'), throwsFormatException);
  });

  testWidgets('one bar step per division, filled in order', (t) async {
    await show(t, RankBar(placed(progress: .6)));
    final fills = find.descendant(
      of: find.byType(RankBar),
      matching: find.byType(FractionallySizedBox),
    );
    expect(
      [
        for (final e in t.widgetList<FractionallySizedBox>(fills))
          e.widthFactor,
      ],
      [1, 1, closeTo(.4, 1e-9), 0],
    );
    expect(t.getSize(find.byType(RankBar)).height, 8);
    final full = (t.getSize(find.byType(RankBar)).width - 12) / 4;
    final filled = find.descendant(
      of: fills,
      matching: find.byType(ColoredBox),
    );
    expect(t.getSize(filled.at(0)).width, closeTo(full, .01));
    expect(t.getSize(filled.at(2)).width, closeTo(full * .4, .01));
  });

  testWidgets('the block names the rank and what is left', (t) async {
    final handle = t.ensureSemantics();
    await show(t, RankView(placed()));
    expect(find.text('Plata II'), findsOneWidget);
    expect(find.text('Oro a 6 kg'), findsOneWidget);
    expect(find.text(missingLabel(placed())), findsOneWidget);
    expect(find.bySemanticsLabel('Plata II'), findsOneWidget);
    handle.dispose();
  });

  testWidgets('the top rank is full and without labels', (t) async {
    await show(t, RankView(ichor));
    expect(find.text('Ícor'), findsOneWidget);
    expect(
      find.descendant(of: find.byType(RankView), matching: find.byType(Text)),
      findsOneWidget,
    );
    expect(
      t
          .widget<FractionallySizedBox>(find.byType(FractionallySizedBox))
          .widthFactor,
      1,
    );
  });

  testWidgets('fits 320 px with text at 200 %', (t) async {
    t.view.physicalSize = const Size(320, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await show(
      t,
      RankView(
        placed(
          id: 'orichalcum',
          name: 'Oricalco',
          division: 3,
          next: (name: 'Oricalco', division: 2, missingKg: 12.5),
          nextRank: (name: 'Adamante', missingKg: 106.5),
        ),
      ),
      scale: 2,
    );
    expect(t.takeException(), isNull);
    expect(find.text('Adamante a 106,5 kg'), findsOneWidget);
  });
}
