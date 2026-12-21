import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'links.dart';

/// Builds the `friendly_name` sent when creating a login session, including
/// build channel prefix (`(BE)` / `(PR)`) and platform:
/// - `DawnChat Flutter Web`, `(BE) DawnChat Flutter Web`, `(PR) DawnChat Flutter Web`
/// - `DawnChat Flutter on Android`, `DawnChat Flutter on macOS`, etc.
String buildSessionFriendlyName({
  bool isWeb = kIsWeb,
  TargetPlatform? platform,
  String versionLabel = appVersionLabel,
}) {
  final label = versionLabel.trim().toLowerCase();
  final prefix = label.startsWith('be-') || label == 'be'
      ? '(BE) '
      : label.startsWith('pr-') || label == 'pr'
      ? '(PR) '
      : '';

  if (isWeb) return '${prefix}DawnChat Flutter Web';

  final target = platform ?? defaultTargetPlatform;
  final osName = switch (target) {
    TargetPlatform.android => 'Android',
    TargetPlatform.iOS => 'iOS',
    TargetPlatform.macOS => 'macOS',
    TargetPlatform.windows => 'Windows',
    TargetPlatform.linux => 'Linux',
    TargetPlatform.fuchsia => 'Fuchsia',
  };
  return '${prefix}DawnChat Flutter on $osName';
}

final _iosPattern = RegExp(r'\b(ios|iphone)\b');
final _macPattern = RegExp(r'\b(macos|mac\s+os|macbook|osx)\b');
final _webPattern = RegExp(r'\b(web|browser|chrome|firefox|safari|edge)\b');

/// Returns an icon matching a session's friendly name (platform or browser).
IconData sessionIconForName(String? name) {
  final n = (name ?? '').toLowerCase();
  if (n.contains('android')) return Icons.android;
  if (n.contains('ipad') || n.contains('tablet')) return Icons.tablet_mac;
  if (_iosPattern.hasMatch(n)) return Icons.phone_iphone;
  if (_macPattern.hasMatch(n)) return Icons.laptop_mac;
  if (n.contains('windows')) return Icons.desktop_windows;
  if (n.contains('linux')) return Icons.computer;
  if (_webPattern.hasMatch(n)) return Icons.language;
  if (n.contains('desktop') || n.contains('electron')) return Icons.desktop_mac;
  if (n.contains('mobile') || n.contains('phone')) return Icons.smartphone;
  return Icons.devices_other;
}
