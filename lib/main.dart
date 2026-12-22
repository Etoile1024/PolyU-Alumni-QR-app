import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'src/alumni_theme.dart';
import 'src/dashboard.dart';

void main() => runApp(const AlumniApp());

class AlumniApp extends StatelessWidget {
  const AlumniApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Alumni QR',
    debugShowCheckedModeBanner: false,
    theme: alumniLightTheme,
    darkTheme: alumniDarkTheme,
    themeMode: ThemeMode.system,
    home: const Dashboard(),
    builder: (context, child) {
      final overlay = Theme.of(context).brightness == Brightness.dark
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark;
      return AnnotatedRegion<SystemUiOverlayStyle>(
        value: overlay.copyWith(
          statusBarColor: Colors.transparent,
          systemNavigationBarColor: Colors.transparent,
        ),
        child: child!,
      );
    },
  );
}
