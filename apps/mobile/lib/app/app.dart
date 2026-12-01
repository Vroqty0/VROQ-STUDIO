import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';

import '../l10n/strings.dart';
import 'services.dart';
import 'shell.dart';

class VroqApp extends StatelessWidget {
  const VroqApp({super.key, required this.services});

  final AppServices services;

  @override
  Widget build(BuildContext context) {
    return ServicesScope(
      services: services,
      child: ListenableBuilder(
        listenable: services.language,
        builder: (context, _) {
          final strings = S(services.language.language);
          return StringsScope(
            strings: strings,
            child: MaterialApp(
              title: 'VROQ STUDIO',
              debugShowCheckedModeBanner: false,
              theme: VroqTheme.dark(),
              darkTheme: VroqTheme.dark(),
              themeMode: ThemeMode.dark,
              locale: Locale(services.language.language.code),
              home: const AppShell(),
            ),
          );
        },
      ),
    );
  }
}

/// Shown when initialization fails (e.g. storage unavailable). Gives the real
/// error instead of a blank screen.
class StartupErrorApp extends StatelessWidget {
  const StartupErrorApp({super.key, required this.error});

  final Object error;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: VroqTheme.dark(),
      home: Scaffold(
        body: SafeArea(
          child: VroqEmptyState(
            icon: Icons.error_outline,
            title: 'VROQ STUDIO could not start',
            message: '$error',
          ),
        ),
      ),
    );
  }
}
