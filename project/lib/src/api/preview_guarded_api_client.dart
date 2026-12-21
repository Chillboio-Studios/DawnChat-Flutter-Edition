import 'api_client.dart';

/// ApiClient decorator used while view-as-role is active.
///
/// The guard is deliberately in the API layer rather than scattered through
/// buttons and menu items: even a stale UI affordance cannot accidentally
/// write to the previewed server with the real (often owner/privileged)
/// user's credentials.
class PreviewGuardedApiClient extends ApiClient {
  PreviewGuardedApiClient(super.baseUrl, this._isBlocked);

  final bool Function(String method, String path, Object? body) _isBlocked;

  @override
  Future<dynamic> request(
    String method,
    String path, {
    Object? body,
    Map<String, dynamic>? query,
    Map<String, String>? headers,
  }) {
    if (_isBlocked(method, path, body)) {
      return Future.error(
        ApiException(403, 'ViewingAsRole', const {
          'type': 'ViewingAsRole',
          'message':
              'This server is read-only while you are previewing it as a role.',
        }),
      );
    }
    return super.request(
      method,
      path,
      body: body,
      query: query,
      headers: headers,
    );
  }
}
