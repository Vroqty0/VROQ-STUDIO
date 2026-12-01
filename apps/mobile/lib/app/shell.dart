import 'package:flutter/material.dart';

import '../features/editor/editor_screen.dart';
import '../features/home/home_screen.dart';
import '../features/more/more_screen.dart';
import '../features/projects/projects_screen.dart';
import '../features/tools/media_tools_screen.dart';
import '../l10n/strings.dart';

/// Mobile navigation: five bottom destinations (thumb reach). AI
/// Integrations, Social Publisher and Settings live under "More", so all seven
/// main modules from the spec are reachable in at most two taps.
class AppShell extends StatefulWidget {
  const AppShell({super.key});

  /// Lets any screen switch tabs (e.g. "open in editor").
  static void goTo(BuildContext context, AppTab tab) =>
      context.findAncestorStateOfType<_AppShellState>()?._select(tab.index);

  @override
  State<AppShell> createState() => _AppShellState();
}

enum AppTab { home, projects, editor, tools, more }

class _AppShellState extends State<AppShell> {
  int _index = 0;

  void _select(int i) {
    if (i != _index) setState(() => _index = i);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Scaffold(
      body: IndexedStack(
        index: _index,
        children: const [
          HomeScreen(),
          ProjectsScreen(),
          EditorScreen(),
          MediaToolsScreen(),
          MoreScreen(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: _select,
        destinations: [
          NavigationDestination(
            icon: const Icon(Icons.home_outlined),
            selectedIcon: const Icon(Icons.home),
            label: s.t('nav.home'),
          ),
          NavigationDestination(
            icon: const Icon(Icons.folder_outlined),
            selectedIcon: const Icon(Icons.folder),
            label: s.t('nav.projects'),
          ),
          NavigationDestination(
            icon: const Icon(Icons.movie_creation_outlined),
            label: s.t('nav.editor'),
          ),
          NavigationDestination(
            icon: const Icon(Icons.build_outlined),
            selectedIcon: const Icon(Icons.build),
            label: s.t('nav.tools'),
          ),
          NavigationDestination(
            icon: const Icon(Icons.menu),
            label: s.t('nav.more'),
          ),
        ],
      ),
    );
  }
}
