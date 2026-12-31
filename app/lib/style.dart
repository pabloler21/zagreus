import 'package:material_ui/material_ui.dart';

const ground = Color(0xff0d0d0d),
    ink = Color(0xffededea),
    muted = Color(0xffa3a39e),
    surface = Color(0xff161616),
    line = Color(0xff2a2a28);
const heading = TextStyle(
  fontFamily: 'Coelacanth',
  fontSize: 48,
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

ThemeData get night => ThemeData(
  brightness: Brightness.dark,
  fontFamily: 'Instrument',
  scaffoldBackgroundColor: ground,
  colorScheme: const ColorScheme.dark(
    primary: ink,
    onPrimary: ground,
    surface: surface,
    onSurface: ink,
  ),
  dividerColor: line,
  dividerTheme: const DividerThemeData(color: line, thickness: 1),
  appBarTheme: const AppBarThemeData(
    backgroundColor: ground,
    surfaceTintColor: ground,
    scrolledUnderElevation: 0,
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
String exerciseTitle(String? name) => switch (name) {
  'curl_side' => 'Curl de bíceps',
  'squat_side' => 'Sentadilla',
  'shoulder_press_front' => 'Press de hombros',
  'bench_side' => 'Press de banca',
  _ => 'Serie sin identificar',
};
