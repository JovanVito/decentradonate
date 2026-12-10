import 'brand_motion.dart';
import 'package:flutter/material.dart';

abstract final class ImpactTheme {
  static const emerald = Color(0xff0d5e42);
  static const canvas = Color(0xfff7f8ff);
  static const ink = Color(0xff0b1c30);
  static const mint = Color(0xffd7fae8);
  static const border = Color(0xffe2e8f0);

  static final light = ThemeData(
    useMaterial3: true,
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: FadeUpwardsPageTransitionsBuilder(),
        TargetPlatform.iOS: FadeUpwardsPageTransitionsBuilder(),
        TargetPlatform.windows: FadeUpwardsPageTransitionsBuilder(),
        TargetPlatform.macOS: FadeUpwardsPageTransitionsBuilder(),
        TargetPlatform.linux: FadeUpwardsPageTransitionsBuilder(),
      },
    ),
    colorScheme: ColorScheme.fromSeed(seedColor: emerald).copyWith(
      primary: emerald,
      onPrimary: Colors.white,
      primaryContainer: mint,
      onPrimaryContainer: emerald,
      surface: Colors.white,
      onSurface: ink,
      outlineVariant: border,
    ),
    scaffoldBackgroundColor: canvas,
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.white,
      foregroundColor: ink,
      surfaceTintColor: Colors.transparent,
      centerTitle: false,
    ),
    navigationBarTheme: const NavigationBarThemeData(
      backgroundColor: Colors.white,
      indicatorColor: mint,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: border),
      ),
    ),
    cardTheme: CardThemeData(
      color: Colors.white,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: const BorderSide(color: border),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
  );
}

class ImpactPanel extends StatelessWidget {
  const ImpactPanel({super.key, required this.children, this.color});
  final List<Widget> children;
  final Color? color;

  @override
  Widget build(BuildContext context) => Card(
        color: color,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ),
      );
}

class ImpactProgress extends StatelessWidget {
  const ImpactProgress({
    super.key,
    required this.collected,
    required this.target,
  });
  final num collected;
  final num target;

  @override
  Widget build(BuildContext context) {
    final value =
        target > 0 ? (collected / target).clamp(0.0, 1.0).toDouble() : 0.0;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: value),
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 420),
      curve: Curves.easeOutCubic,
      builder: (context, progress, child) =>
          BrandProgress(value: progress, label: 'Progres dana terkumpul'),
    );
  }
}
