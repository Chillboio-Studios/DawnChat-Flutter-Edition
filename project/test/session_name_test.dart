import 'package:dawnchat/src/core/session_name.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('buildSessionFriendlyName formats web and channel prefixes', () {
    expect(
      buildSessionFriendlyName(isWeb: true, versionLabel: ''),
      'DawnChat Flutter Web',
    );
    expect(
      buildSessionFriendlyName(isWeb: true, versionLabel: 'BE-1234abcd'),
      '(BE) DawnChat Flutter Web',
    );
    expect(
      buildSessionFriendlyName(isWeb: true, versionLabel: 'pr-33'),
      '(PR) DawnChat Flutter Web',
    );
  });

  test('buildSessionFriendlyName formats native platforms with prefixes', () {
    expect(
      buildSessionFriendlyName(
        isWeb: false,
        platform: TargetPlatform.android,
        versionLabel: '',
      ),
      'DawnChat Flutter on Android',
    );
    expect(
      buildSessionFriendlyName(
        isWeb: false,
        platform: TargetPlatform.macOS,
        versionLabel: '',
      ),
      'DawnChat Flutter on macOS',
    );
    expect(
      buildSessionFriendlyName(
        isWeb: false,
        platform: TargetPlatform.windows,
        versionLabel: 'BE-deadbeef',
      ),
      '(BE) DawnChat Flutter on Windows',
    );
    expect(
      buildSessionFriendlyName(
        isWeb: false,
        platform: TargetPlatform.linux,
        versionLabel: 'pr-42',
      ),
      '(PR) DawnChat Flutter on Linux',
    );
    expect(
      buildSessionFriendlyName(
        isWeb: false,
        platform: TargetPlatform.iOS,
        versionLabel: '',
      ),
      'DawnChat Flutter on iOS',
    );
  });

  test('sessionIconForName maps platform and browser names to icons', () {
    expect(sessionIconForName('DawnChat Flutter Web'), Icons.language);
    expect(sessionIconForName('(BE) DawnChat Flutter Web'), Icons.language);
    expect(sessionIconForName('(PR) DawnChat Flutter Web'), Icons.language);
    expect(sessionIconForName('DawnChat Flutter on Android'), Icons.android);
    expect(sessionIconForName('DawnChat Flutter on iOS'), Icons.phone_iphone);
    expect(sessionIconForName('DawnChat Flutter on macOS'), Icons.laptop_mac);
    expect(
      sessionIconForName('DawnChat Flutter on Windows'),
      Icons.desktop_windows,
    );
    expect(sessionIconForName('DawnChat Flutter on Linux'), Icons.computer);
    expect(sessionIconForName('Unknown Session'), Icons.devices_other);
    expect(sessionIconForName(null), Icons.devices_other);
  });
}
