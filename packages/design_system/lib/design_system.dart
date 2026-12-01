/// VROQ STUDIO design system: black/charcoal surfaces, aggressive red accent,
/// neutral greys, white / light-grey text. Minimal, no decorative animation.
library;

import 'package:flutter/material.dart';

abstract final class VroqColors {
  static const Color black = Color(0xFF0A0A0B);
  static const Color charcoal = Color(0xFF141416);
  static const Color surface = Color(0xFF1C1C1F);
  static const Color surfaceHigh = Color(0xFF26262A);
  static const Color outline = Color(0xFF34343A);
  static const Color grey = Color(0xFF8A8A92);
  static const Color textPrimary = Color(0xFFF5F5F7);
  static const Color textSecondary = Color(0xFFB8B8C0);
  static const Color red = Color(0xFFE5102A);
  static const Color redDim = Color(0xFF5A0A14);
  static const Color success = Color(0xFF2FBF71);
  static const Color warning = Color(0xFFF2A93B);
}

abstract final class VroqSpacing {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double radius = 10;
}

abstract final class VroqTheme {
  static ThemeData dark() {
    const scheme = ColorScheme(
      brightness: Brightness.dark,
      primary: VroqColors.red,
      onPrimary: Colors.white,
      secondary: VroqColors.grey,
      onSecondary: VroqColors.black,
      error: Color(0xFFFF5A6A),
      onError: VroqColors.black,
      surface: VroqColors.charcoal,
      onSurface: VroqColors.textPrimary,
      surfaceContainerHighest: VroqColors.surfaceHigh,
      onSurfaceVariant: VroqColors.textSecondary,
      outline: VroqColors.outline,
      primaryContainer: VroqColors.redDim,
      onPrimaryContainer: Colors.white,
    );

    final base = ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: VroqColors.black,
      splashFactory: NoSplash.splashFactory,
    );

    return base.copyWith(
      appBarTheme: const AppBarTheme(
        backgroundColor: VroqColors.black,
        foregroundColor: VroqColors.textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          color: VroqColors.textPrimary,
          fontSize: 20,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.2,
        ),
      ),
      navigationBarTheme: const NavigationBarThemeData(
        backgroundColor: VroqColors.charcoal,
        indicatorColor: VroqColors.redDim,
        height: 64,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: VroqColors.red,
          foregroundColor: Colors.white,
          minimumSize: const Size(48, 48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(VroqSpacing.radius),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: VroqColors.textPrimary,
          side: const BorderSide(color: VroqColors.outline),
          minimumSize: const Size(48, 48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(VroqSpacing.radius),
          ),
        ),
      ),
      dividerColor: VroqColors.outline,
      snackBarTheme: const SnackBarThemeData(
        backgroundColor: VroqColors.surfaceHigh,
        contentTextStyle: TextStyle(color: VroqColors.textPrimary),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }
}

/// Rounded surface panel used for cards and sections.
class VroqPanel extends StatelessWidget {
  const VroqPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(VroqSpacing.lg),
    this.onTap,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(VroqSpacing.radius);
    return Material(
      color: VroqColors.surface,
      borderRadius: radius,
      child: InkWell(
        borderRadius: radius,
        onTap: onTap,
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

class VroqSectionHeader extends StatelessWidget {
  const VroqSectionHeader(this.title, {super.key, this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          VroqSpacing.xs, VroqSpacing.xl, VroqSpacing.xs, VroqSpacing.sm),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title.toUpperCase(),
              style: const TextStyle(
                color: VroqColors.grey,
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.2,
              ),
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

/// Honest empty state: icon, title, explanation, optional action.
class VroqEmptyState extends StatelessWidget {
  const VroqEmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.action,
  });

  final IconData icon;
  final String title;
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(VroqSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: VroqColors.grey),
            const SizedBox(height: VroqSpacing.lg),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: VroqColors.textPrimary,
                fontSize: 18,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: VroqSpacing.sm),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(color: VroqColors.textSecondary),
            ),
            if (action != null) ...[
              const SizedBox(height: VroqSpacing.xl),
              action!,
            ],
          ],
        ),
      ),
    );
  }
}

/// Small status pill (OK / warning / off).
class VroqStatusDot extends StatelessWidget {
  const VroqStatusDot({super.key, required this.ok, this.size = 10});

  final bool ok;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: ok ? VroqColors.success : VroqColors.red,
          shape: BoxShape.circle,
        ),
      );
}
