import 'package:material_ui/material_ui.dart';

import 'marks.dart';

const ground = Color(0xff0d0d0d),
    ink = Color(0xffededea),
    muted = Color(0xffa3a39e),
    surface = Color(0xff161616),
    line = Color(0xff2a2a28),
    raised = Color(0xff222221),
    neutral = Color(0xff686864),
    // Drawn over the video.
    bone = Color(
      0xfff4f4f1,
    ),
    scrim = Color(0x9e0d0d0d);
const heading = TextStyle(
  fontFamily: 'Coelacanth',
  fontSize: 48,
  height: 1,
  fontWeight: FontWeight.w300,
  color: ink,
);

/// Names of screens and exercises.
const title = TextStyle(
  fontFamily: 'Coelacanth',
  fontSize: 28,
  height: 1.05,
  fontWeight: FontWeight.w500,
  color: ink,
);

/// The one sentence a screen is about.
const headline = TextStyle(
  fontFamily: 'Coelacanth',
  fontSize: 34,
  height: 1,
  fontWeight: FontWeight.w300,
  color: ink,
);
const mono = TextStyle(
  fontFamily: 'DMMono',
  fontSize: 12,
  color: muted,
  letterSpacing: 1.2,
);
const gap = SizedBox(height: 16);
const page = EdgeInsets.fromLTRB(16, 12, 16, 24);

ThemeData get night => ThemeData(
  brightness: Brightness.dark,
  fontFamily: 'Instrument',
  scaffoldBackgroundColor: ground,
  colorScheme: const ColorScheme.dark(
    primary: ink,
    onPrimary: ground,
    secondaryContainer: ink,
    onSecondaryContainer: ground,
    surface: surface,
    onSurface: ink,
  ),
  dividerColor: line,
  dividerTheme: const DividerThemeData(color: line, thickness: 1),
  appBarTheme: const AppBarThemeData(
    backgroundColor: ground,
    surfaceTintColor: ground,
    scrolledUnderElevation: 0,
    titleTextStyle: title,
  ),
  actionIconTheme: ActionIconThemeData(
    backButtonIconBuilder: (_) => const Glyph(Mark.back),
  ),
  navigationBarTheme: NavigationBarThemeData(
    height: 68,
    backgroundColor: ground,
    surfaceTintColor: ground,
    indicatorColor: raised,
    indicatorShape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(4),
    ),
    iconTheme: WidgetStateProperty.resolveWith(
      (states) => IconThemeData(
        color: states.contains(WidgetState.selected) ? ink : muted,
      ),
    ),
    labelTextStyle: WidgetStateProperty.resolveWith((states) {
      final selected = states.contains(WidgetState.selected);
      return TextStyle(
        fontFamily: 'Instrument',
        fontSize: 12,
        color: selected ? ink : muted,
        fontWeight: selected ? FontWeight.w500 : FontWeight.w400,
      );
    }),
  ),
  outlinedButtonTheme: OutlinedButtonThemeData(
    style: OutlinedButton.styleFrom(
      minimumSize: const Size(64, 48),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
    ),
  ),
  filledButtonTheme: FilledButtonThemeData(
    style: FilledButton.styleFrom(
      minimumSize: const Size(double.infinity, 56),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
      textStyle: const TextStyle(
        fontFamily: 'Instrument',
        fontSize: 17,
        fontWeight: FontWeight.w500,
      ),
    ),
  ),
);
String two(int n) => n.toString().padLeft(2, '0');
String timestamp(int ms) => '${two(ms ~/ 60000)}:${two((ms ~/ 1000) % 60)}';
