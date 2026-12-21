import 'package:material_ui/material_ui.dart';
import 'package:google_fonts/google_fonts.dart';

import '../state/settings_store.dart';

Color parseHex(String hex) {
  var h = hex.replaceAll('#', '');
  if (h.length == 3) h = h.split('').map((c) => '$c$c').join();
  if (h.length == 6) h = 'FF$h';
  return Color(int.parse(h, radix: 16));
}

/// Material color roles exposed to users as scoped custom-theme overrides.
/// Unlike the web client's free-form custom CSS, these keys can only replace
/// explicit semantic colors; layout, typography, and component structure remain
/// controlled by Flutter themes.
const themeColorOverrideRoles = <String, String>{
  'primary': 'Primary',
  'primaryContainer': 'Primary container',
  'surface': 'Surface',
  'surfaceContainerLowest': 'Lowest surface',
  'surfaceContainerLow': 'Low surface',
  'surfaceContainer': 'Surface container',
  'surfaceContainerHigh': 'High surface',
  'surfaceContainerHighest': 'Highest surface',
  'error': 'Error',
};

String themeOverrideKey(String role) => 'theme.override.$role';

Color? themeOverrideColor(SettingsStore s, String role) {
  final raw = s.raw<String>(themeOverrideKey(role));
  if (raw == null || raw.trim().isEmpty) return null;
  try {
    return parseHex(raw.trim());
  } catch (_) {
    return null;
  }
}

Color colorSchemeRole(ColorScheme scheme, String role) => switch (role) {
  'primary' => scheme.primary,
  'primaryContainer' => scheme.primaryContainer,
  'surface' => scheme.surface,
  'surfaceContainerLowest' => scheme.surfaceContainerLowest,
  'surfaceContainerLow' => scheme.surfaceContainerLow,
  'surfaceContainer' => scheme.surfaceContainer,
  'surfaceContainerHigh' => scheme.surfaceContainerHigh,
  'surfaceContainerHighest' => scheme.surfaceContainerHighest,
  'error' => scheme.error,
  _ => scheme.primary,
};

Color contrastingColor(Color color) =>
    color.computeLuminance() > .35 ? Colors.black : Colors.white;

DynamicSchemeVariant _variant(String v) => switch (v) {
  'monochrome' => DynamicSchemeVariant.monochrome,
  'neutral' => DynamicSchemeVariant.neutral,
  'vibrant' => DynamicSchemeVariant.vibrant,
  'expressive' => DynamicSchemeVariant.expressive,
  'fidelity' => DynamicSchemeVariant.fidelity,
  'content' => DynamicSchemeVariant.content,
  'rainbow' => DynamicSchemeVariant.rainbow,
  'fruit_salad' => DynamicSchemeVariant.fruitSalad,
  _ => DynamicSchemeVariant.tonalSpot,
};

TextStyle _fontStyle(String family, [TextStyle? base]) {
  try {
    return GoogleFonts.getFont(family, textStyle: base);
  } catch (_) {
    return GoogleFonts.openSans(textStyle: base);
  }
}

TextStyle monoStyle(SettingsStore s, [TextStyle? base]) =>
    _fontStyle(s.monospaceFont, base);

/// Page transition builder used when reduced motion is requested: routes
/// appear instantly instead of sliding/fading in.
class _NoTransitionsBuilder extends PageTransitionsBuilder {
  const _NoTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => child;
}

const _noTransitions = PageTransitionsTheme(
  builders: {
    TargetPlatform.android: _NoTransitionsBuilder(),
    TargetPlatform.iOS: _NoTransitionsBuilder(),
    TargetPlatform.linux: _NoTransitionsBuilder(),
    TargetPlatform.macOS: _NoTransitionsBuilder(),
    TargetPlatform.windows: _NoTransitionsBuilder(),
    TargetPlatform.fuchsia: _NoTransitionsBuilder(),
  },
);

/// Value-comparable snapshot of every setting that affects [buildTheme].
typedef ThemeSignature = ({
  String mode,
  String accent,
  double contrast,
  String variant,
  String interfaceFont,
  bool reducedMotion,
  String? primary,
  String? primaryContainer,
  String? surface,
  String? surfaceContainerLowest,
  String? surfaceContainerLow,
  String? surfaceContainer,
  String? surfaceContainerHigh,
  String? surfaceContainerHighest,
  String? error,
  Brightness platformBrightness,
});

ThemeSignature themeSignatureOf(
  SettingsStore s,
  Brightness platformBrightness,
) => (
  mode: s.mode,
  accent: s.m3Accent,
  contrast: s.m3Contrast,
  variant: s.m3Variant,
  interfaceFont: s.interfaceFont,
  reducedMotion: s.reducedMotion,
  primary: s.raw<String>(themeOverrideKey('primary')),
  primaryContainer: s.raw<String>(themeOverrideKey('primaryContainer')),
  surface: s.raw<String>(themeOverrideKey('surface')),
  surfaceContainerLowest: s.raw<String>(
    themeOverrideKey('surfaceContainerLowest'),
  ),
  surfaceContainerLow: s.raw<String>(themeOverrideKey('surfaceContainerLow')),
  surfaceContainer: s.raw<String>(themeOverrideKey('surfaceContainer')),
  surfaceContainerHigh: s.raw<String>(themeOverrideKey('surfaceContainerHigh')),
  surfaceContainerHighest: s.raw<String>(
    themeOverrideKey('surfaceContainerHighest'),
  ),
  error: s.raw<String>(themeOverrideKey('error')),
  platformBrightness: platformBrightness,
);

ThemeSignature? _cachedThemeSig;
ThemeData? _cachedTheme;

/// Builds the Material You theme equivalent to the web client's generated CSS variables.
ThemeData buildTheme(SettingsStore s, Brightness platformBrightness) {
  final sig = themeSignatureOf(s, platformBrightness);
  if (_cachedThemeSig == sig && _cachedTheme != null) {
    return _cachedTheme!;
  }
  final dark =
      s.mode == 'dark' ||
      (s.mode == 'system' && platformBrightness == Brightness.dark);
  var scheme = ColorScheme.fromSeed(
    seedColor: parseHex(s.m3Accent),
    brightness: dark ? Brightness.dark : Brightness.light,
    contrastLevel: s.m3Contrast,
    dynamicSchemeVariant: _variant(s.m3Variant),
  );

  final primary = themeOverrideColor(s, 'primary');
  final primaryContainer = themeOverrideColor(s, 'primaryContainer');
  final surface = themeOverrideColor(s, 'surface');
  final error = themeOverrideColor(s, 'error');
  final surfaceOverrides = [
    surface,
    themeOverrideColor(s, 'surfaceContainerLowest'),
    themeOverrideColor(s, 'surfaceContainerLow'),
    themeOverrideColor(s, 'surfaceContainer'),
    themeOverrideColor(s, 'surfaceContainerHigh'),
    themeOverrideColor(s, 'surfaceContainerHighest'),
  ];
  final anySurfaceOverride = surfaceOverrides.any((c) => c != null);
  if (surfaceOverrides.any((c) => c != null) ||
      primary != null ||
      primaryContainer != null ||
      error != null) {
    scheme = scheme.copyWith(
      primary: primary,
      onPrimary: primary == null ? null : contrastingColor(primary),
      primaryContainer: primaryContainer,
      onPrimaryContainer: primaryContainer == null
          ? null
          : contrastingColor(primaryContainer),
      surface: surface,
      surfaceContainerLowest: surfaceOverrides[1],
      surfaceContainerLow: surfaceOverrides[2],
      surfaceContainer: surfaceOverrides[3],
      surfaceContainerHigh: surfaceOverrides[4],
      surfaceContainerHighest: surfaceOverrides[5],
      onSurface: anySurfaceOverride
          ? contrastingColor(surface ?? scheme.surface)
          : null,
      error: error,
      onError: error == null ? null : contrastingColor(error),
    );
  }

  final base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    brightness: scheme.brightness,
  );
  final family = _fontStyle(s.interfaceFont).fontFamily;
  final text = base.textTheme.apply(
    fontFamily: family,
    bodyColor: scheme.onSurface,
    displayColor: scheme.onSurface,
  );

  final built = base.copyWith(
    scaffoldBackgroundColor: scheme.surfaceContainer,
    canvasColor: scheme.surfaceContainer,
    textTheme: text,
    primaryTextTheme: text,
    dividerColor: scheme.outlineVariant,
    splashFactory: InkSparkle.splashFactory,
    cardTheme: CardThemeData(
      color: scheme.surfaceContainerHigh,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerHighest,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide.none,
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: scheme.inverseSurface,
      contentTextStyle: TextStyle(color: scheme.onInverseSurface),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surfaceContainerHigh,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
    ),
    pageTransitionsTheme: s.reducedMotion ? _noTransitions : null,
  );
  _cachedThemeSig = sig;
  _cachedTheme = built;
  return built;
}

class StatusColors {
  static const online = Color(0xFF3ABF7E);
  static const idle = Color(0xFFF39F00);
  static const focus = Color(0xFF4799F0);
  static const busy = Color(0xFFF84848);
  static const invisible = Color(0xFFA5A5A5);

  static Color of(String? presence) => switch (presence) {
    'Online' => online,
    'Idle' => idle,
    'Focus' => focus,
    'Busy' => busy,
    _ => invisible,
  };
}

/// Matches the web `Breakpoint` queries (phone / tablet / desktop).
enum ScreenClass { phone, tablet, desktop }

ScreenClass screenClassOf(Size size) => size.width <= 600
    ? ScreenClass.phone
    : (size.width <= 840 || size.height <= 600)
    ? ScreenClass.tablet
    : ScreenClass.desktop;
