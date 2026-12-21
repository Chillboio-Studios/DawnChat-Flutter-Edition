import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';

/// Whether the app is running on a Meta Quest headset (Horizon OS).
///
/// Meta's store policy forbids soliciting donations via off-platform
/// payment processors, so anything donation-shaped must be hidden when this
/// is true. Quest devices report manufacturer/brand "Oculus" or "Meta" with
/// model names in the Quest family across all hardware generations.
bool isMetaQuest = false;

/// Resolves platform facts that are only available asynchronously. Called
/// once at startup before runApp; everything downstream reads the plain
/// synchronous values.
Future<void> detectDevice() async {
  if (kIsWeb || !Platform.isAndroid) return;
  try {
    final info = await DeviceInfoPlugin().androidInfo;
    final haystack = '${info.manufacturer} ${info.brand} ${info.model}'
        .toLowerCase();
    isMetaQuest =
        haystack.contains('oculus') ||
        haystack.contains('quest') ||
        haystack.contains('meta');
  } catch (_) {
    // Detection is best-effort: a failed query shows the donations UI,
    // which is the correct default everywhere except Quest review.
  }
}
