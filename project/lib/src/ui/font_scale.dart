import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../state/settings_store.dart';

/// Applies DawnChat's in-app font scaling on top of the platform text scaler.
///
/// Integration point: ideally this wraps `child` in `MaterialApp.router`'s
/// `builder` in `app.dart`, next to the existing `Directionality` wrapper:
///
/// ```dart
/// FontScale(child: child ?? const SizedBox.shrink())
/// ```
///
/// `app.dart` is owned separately in the parallel porting work, so owned
/// surfaces use this wrapper directly until that one-line root integration is
/// applied by the owner.
class FontScale extends StatelessWidget {
  const FontScale({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    // Tolerate a missing SettingsStore: FontScale wraps surfaces (settings
    // panes, channel settings) that tests and embedded usages may mount
    // without the full provider tree, and scaling is a no-op there rather
    // than a ProviderNotFoundException.
    double scale = 1.0;
    try {
      scale = context.watch<SettingsStore>().fontScale;
    } on ProviderNotFoundException {
      scale = 1.0;
    }
    if (scale == 1.0 ||
        context.dependOnInheritedWidgetOfExactType<_FontScaleScope>() != null) {
      return child;
    }
    final media = MediaQuery.of(context);
    return _FontScaleScope(
      child: MediaQuery(
        data: media.copyWith(
          textScaler: _MultipliedTextScaler(media.textScaler, scale),
        ),
        child: child,
      ),
    );
  }
}

/// Marks a subtree which already has the in-app scale applied. This keeps the
/// transitional per-surface wrappers idempotent when the root `MaterialApp`
/// integration lands; nested wrappers become no-ops instead of double-scaling.
class _FontScaleScope extends InheritedWidget {
  const _FontScaleScope({required super.child});

  @override
  bool updateShouldNotify(_FontScaleScope oldWidget) => false;
}

/// Text scaler composition which preserves platform/non-linear scaling and
/// multiplies the result by DawnChat's accessibility preference.
class _MultipliedTextScaler extends TextScaler {
  const _MultipliedTextScaler(this.inner, this.factor);

  final TextScaler inner;
  final double factor;

  @override
  double scale(double fontSize) {
    assert(fontSize >= 0);
    assert(fontSize.isFinite);
    return inner.scale(fontSize) * factor;
  }

  @override
  double get textScaleFactor => inner.scale(1.0) * factor;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _MultipliedTextScaler &&
          other.inner == inner &&
          other.factor == factor;

  @override
  int get hashCode => Object.hash(inner, factor);

  @override
  String toString() => '$inner × $factor';
}
