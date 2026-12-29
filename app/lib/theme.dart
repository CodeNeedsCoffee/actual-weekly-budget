import 'package:flutter/material.dart';

/// Meanings Material has no role for: fine, careful, and over. Each has a panel color and a text color.
class Tones extends ThemeExtension<Tones> {
  const Tones({required this.good, required this.goodPanel, required this.careful, required this.carefulPanel, required this.over, required this.overPanel, required this.track});
  final Color good, goodPanel, careful, carefulPanel, over, overPanel, track;

  static const light = Tones(
    good: Color(0xFF006A60),
    goodPanel: Color(0xFFDDF1EC),
    careful: Color(0xFF7A4F00),
    carefulPanel: Color(0xFFFBEBD0),
    over: Color(0xFFBA1A1A),
    overPanel: Color(0xFFFFE4E0),
    track: Color(0xFFD3DEDA),
  );
  static const dark = Tones(
    good: Color(0xFF82D5C8),
    goodPanel: Color(0xFF23483F),
    careful: Color(0xFFF5BC6F),
    carefulPanel: Color(0xFF553F1A),
    over: Color(0xFFFFB4AB),
    overPanel: Color(0xFF5E2A24),
    track: Color(0xFF414C49),
  );

  @override
  Tones copyWith() => this;
  @override
  Tones lerp(Tones? other, double t) => other == null
      ? this
      : Tones(
          good: Color.lerp(good, other.good, t)!,
          goodPanel: Color.lerp(goodPanel, other.goodPanel, t)!,
          careful: Color.lerp(careful, other.careful, t)!,
          carefulPanel: Color.lerp(carefulPanel, other.carefulPanel, t)!,
          over: Color.lerp(over, other.over, t)!,
          overPanel: Color.lerp(overPanel, other.overPanel, t)!,
          track: Color.lerp(track, other.track, t)!,
        );
}

extension ThemeX on BuildContext {
  ColorScheme get scheme => Theme.of(this).colorScheme;
  TextTheme get text => Theme.of(this).textTheme;
  Tones get tones => Theme.of(this).extension<Tones>()!;
}

ThemeData appTheme(Brightness brightness) {
  var scheme = ColorScheme.fromSeed(seedColor: Colors.teal, brightness: brightness);
  // Material's dark surfaces are close to black. These are the same green-gray, a few steps up, so panels and
  // text sit in a softer room.
  if (brightness == Brightness.dark) {
    scheme = scheme.copyWith(
      surface: const Color(0xFF1C2422),
      surfaceDim: const Color(0xFF1C2422),
      surfaceBright: const Color(0xFF434C49),
      surfaceContainerLowest: const Color(0xFF161D1B),
      surfaceContainerLow: const Color(0xFF232C29),
      surfaceContainer: const Color(0xFF293330),
      surfaceContainerHigh: const Color(0xFF323D39),
      surfaceContainerHighest: const Color(0xFF3C4844),
      secondaryContainer: const Color(0xFF3A5651),
      outlineVariant: const Color(0xFF4A5653),
    );
  }
  final base = ThemeData(colorScheme: scheme, useMaterial3: true);
  // Read at arm's length in a shop, so everything sits a step above Material's sizes.
  final text = base.textTheme.copyWith(
    displayLarge: base.textTheme.displayLarge!.copyWith(fontSize: 60, height: 1.15, fontWeight: FontWeight.w700, letterSpacing: -1),
    displaySmall: base.textTheme.displaySmall!.copyWith(fontSize: 46, height: 1.2, fontWeight: FontWeight.w700, letterSpacing: -.5),
    headlineMedium: base.textTheme.headlineMedium!.copyWith(fontSize: 28, height: 1.22, fontWeight: FontWeight.w700),
    headlineSmall: base.textTheme.headlineSmall!.copyWith(fontSize: 25, height: 1.24, fontWeight: FontWeight.w500),
    titleLarge: base.textTheme.titleLarge!.copyWith(fontSize: 22, fontWeight: FontWeight.w500),
    titleMedium: base.textTheme.titleMedium!.copyWith(fontSize: 18, height: 1.35, fontWeight: FontWeight.w500, letterSpacing: 0),
    bodyLarge: base.textTheme.bodyLarge!.copyWith(fontSize: 17, height: 1.42, letterSpacing: 0),
    bodyMedium: base.textTheme.bodyMedium!.copyWith(fontSize: 16, height: 1.38, letterSpacing: 0),
    labelLarge: base.textTheme.labelLarge!.copyWith(fontSize: 17, fontWeight: FontWeight.w500, letterSpacing: 0),
    labelMedium: base.textTheme.labelMedium!.copyWith(fontSize: 13, letterSpacing: 0),
  );
  const shape = StadiumBorder();
  const pad = EdgeInsets.symmetric(horizontal: 24, vertical: 14);
  return base.copyWith(
    textTheme: text,
    extensions: [brightness == Brightness.light ? Tones.light : Tones.dark],
    appBarTheme: AppBarTheme(centerTitle: false, titleTextStyle: text.titleLarge!.copyWith(color: scheme.onSurface), scrolledUnderElevation: 0),
    filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(minimumSize: const Size(64, 56), padding: pad, shape: shape, textStyle: text.labelLarge)),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(minimumSize: const Size(48, 52), padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12), shape: shape, textStyle: text.labelLarge)),
    snackBarTheme: SnackBarThemeData(behavior: SnackBarBehavior.floating, contentTextStyle: text.bodyMedium!.copyWith(color: scheme.onInverseSurface)),
    navigationBarTheme: NavigationBarThemeData(
      labelTextStyle: WidgetStateProperty.resolveWith((s) => text.labelMedium!.copyWith(
            fontWeight: s.contains(WidgetState.selected) ? FontWeight.w700 : FontWeight.w500,
            color: s.contains(WidgetState.selected) ? scheme.onSurface : scheme.onSurfaceVariant,
          )),
    ),
  );
}
