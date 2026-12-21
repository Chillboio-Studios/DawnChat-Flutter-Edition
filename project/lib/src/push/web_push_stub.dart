Future<bool> requestPermission() async => false;

String registrationScope(String hostKey, String userId) => '';

Future<Map<String, String>?> subscribe(
  String vapidKey,
  String hostKey,
  String userId,
) async =>
    null;

Future<void> unsubscribe(String hostKey, String userId) async {}

Future<void> unsubscribeLegacyRootWorker() async {}

Future<void> pruneRegistrations(Set<String> validScopes) async {}

void showLocal(String title, String body) {}
