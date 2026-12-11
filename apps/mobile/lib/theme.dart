import 'package:flutter/material.dart';

/// The "Matcha Run" brand, from `brand/brand.json`. Change both together.
abstract final class Brand {
  static const white = Color(0xFFFFFFFF);
  static const mist = Color(0xFFF5F5F5);
  static const hairline = Color(0xFFEDEDED);
  static const clapper = Color(0xFF111111);
  static const graphite = Color(0xFF6B6B6B);
  static const silver = Color(0xFFA3A3A3);

  static const panelRadius = 20.0;
  static const rowRadius = 12.0;
  static const margin = 16.0;

  /// Everything is set in Inter (400, 500, 600) except poster titles.
  static const fontFamily = 'Inter';

  /// Poster titles only, never body text.
  static const posterFontFamily = 'Inter Tight';

  /// The poster title: Inter Tight 800 at 34px, tracked in by 0.02em, set
  /// solid. Caps are the caller's job (`toUpperCase`), and so is the colour:
  /// `Brand.posterTitle.copyWith(color: flavour.ink)`.
  static const posterTitle = TextStyle(
    fontFamily: posterFontFamily,
    fontSize: 34,
    height: 1,
    letterSpacing: -0.68,
    fontWeight: FontWeight.w800,
    // Inter Tight ships as one variable file, so name the weight on its
    // axis too.
    fontVariations: [FontVariation('wght', 800)],
  );
}

/// An accent in its three strengths: [pop] for small marks and progress,
/// [tint] for panels, [ink] for text on the tint or on white. A pop is
/// never text.
class Flavour {
  const Flavour({required this.pop, required this.tint, required this.ink});

  final Color pop;
  final Color tint;
  final Color ink;

  static const matcha = Flavour(
    pop: Color(0xFF63B33E),
    tint: Color(0xFFE6F3DA),
    ink: Color(0xFF2E5B1A),
  );
  static const tangerine = Flavour(
    pop: Color(0xFFFF8A2B),
    tint: Color(0xFFFFE6D1),
    ink: Color(0xFFA13F00),
  );
  static const lilac = Flavour(
    pop: Color(0xFFA98BEA),
    tint: Color(0xFFEFE8FD),
    ink: Color(0xFF5E43B0),
  );
  static const lemon = Flavour(
    pop: Color(0xFFFFCF3A),
    tint: Color(0xFFFFF4CF),
    ink: Color(0xFF7A5D00),
  );
  static const strawberry = Flavour(
    pop: Color(0xFFF4675A),
    tint: Color(0xFFFFE2DE),
    ink: Color(0xFFA3342B),
  );

  /// The flavour a format names. An unknown name wears matcha.
  static Flavour named(String name) => switch (name) {
    'tangerine' => tangerine,
    'lilac' => lilac,
    _ => matcha,
  };
}

/// Light only: Shotlist has no dark theme.
ThemeData shotlistTheme() {
  const scheme = ColorScheme.light(
    primary: Brand.clapper,
    onPrimary: Brand.white,
    surface: Brand.white,
    onSurface: Brand.clapper,
    onSurfaceVariant: Brand.graphite,
    outline: Brand.clapper,
    outlineVariant: Brand.hairline,
    tertiaryContainer: Color(0xFFFFF4CF),
    onTertiaryContainer: Color(0xFF7A5D00),
    error: Color(0xFFA3342B),
  );
  const button = TextStyle(
    fontFamily: Brand.fontFamily,
    fontSize: 16,
    fontWeight: FontWeight.w600,
  );
  return ThemeData(
    fontFamily: Brand.fontFamily,
    colorScheme: scheme,
    scaffoldBackgroundColor: Brand.white,
    appBarTheme: const AppBarTheme(
      backgroundColor: Brand.white,
      foregroundColor: Brand.clapper,
      elevation: 0,
      scrolledUnderElevation: 0,
    ),
    textTheme: const TextTheme(
      headlineMedium: TextStyle(
        fontSize: 24,
        height: 1.2,
        fontWeight: FontWeight.w600,
        color: Brand.clapper,
      ),
      titleMedium: TextStyle(
        fontSize: 17,
        height: 1.3,
        fontWeight: FontWeight.w500,
        color: Brand.clapper,
      ),
      bodyMedium: TextStyle(fontSize: 16, height: 1.5, color: Brand.clapper),
      labelMedium: TextStyle(
        fontSize: 13,
        height: 1.3,
        fontWeight: FontWeight.w500,
        fontFeatures: [FontFeature.tabularFigures()],
        color: Brand.graphite,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(48),
        shape: const StadiumBorder(),
        backgroundColor: Brand.clapper,
        foregroundColor: Brand.white,
        disabledBackgroundColor: Brand.mist,
        disabledForegroundColor: Brand.graphite,
        textStyle: button,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 48),
        shape: const StadiumBorder(),
        side: const BorderSide(color: Brand.clapper),
        foregroundColor: Brand.clapper,
        textStyle: button,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 48),
        foregroundColor: Brand.clapper,
        textStyle: button,
      ),
    ),
  );
}
