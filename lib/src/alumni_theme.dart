import 'package:material_ui/material_ui.dart';

const navy = Color(0xff171f39);
const mint = Color(0xffcbf0dd);
const slate = Color(0xff505a72);

final alumniLightTheme = _theme(
  ColorScheme.fromSeed(seedColor: navy).copyWith(
    primary: navy,
    surface: Colors.white,
    onSurface: navy,
    onSurfaceVariant: slate,
  ),
  const Color(0xfff1f3f9),
);

final alumniDarkTheme = _theme(
  ColorScheme.fromSeed(seedColor: mint, brightness: Brightness.dark).copyWith(
    primary: mint,
    onPrimary: navy,
    surface: const Color(0xff1b2438),
    surfaceContainerHigh: const Color(0xff242e43),
    onSurface: const Color(0xffeff2fa),
    onSurfaceVariant: const Color(0xffbac4d9),
  ),
  const Color(0xff101625),
);

ThemeData _theme(ColorScheme colors, Color background) => ThemeData(
  colorScheme: colors,
  scaffoldBackgroundColor: background,
  inputDecorationTheme: const InputDecorationTheme(
    border: OutlineInputBorder(),
  ),
  filledButtonTheme: FilledButtonThemeData(
    style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
  ),
);
