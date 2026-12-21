import 'dart:async';

import 'package:flutter/widgets.dart';

import '../api/client_store.dart';
import '../state/settings_store.dart';

bool get isDesktop => false;

class DesktopIntegration {
  /// Never emits off-desktop; mirrors the IO implementation's type.
  static final StreamController<Uri> forwardedLinks =
      StreamController<Uri>.broadcast();

  static Future<void> init(
    SettingsStore settings, {
    required bool launchedAtStartup,
    List<String> arguments = const [],
  }) async {}

  static void initDeferred() {}

  static void bindUnreadBadges(ClientStore store) {}
}

class Titlebar extends StatelessWidget {
  const Titlebar({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}
