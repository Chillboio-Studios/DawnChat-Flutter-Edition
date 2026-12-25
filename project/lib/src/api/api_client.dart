import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'transport.dart';
import 'utf8_fast_io.dart' if (dart.library.js_interop) 'utf8_fast_web.dart';

/// Bodies above this size are decoded on a worker isolate so large
/// responses (Ready payloads, history, search) don't freeze the UI.
const _decodeThreshold = 48 * 1024;

dynamic _decodeBody(Uint8List body) {
  final text = decodeUtf8Fast(body);
  try {
    return jsonDecode(text);
  } catch (_) {
    return text;
  }
}

class ApiException implements Exception {
  ApiException(this.status, this.type, [this.body]);
  final int status;
  final String type;
  final dynamic body;
  @override
  String toString() => type.isEmpty ? 'HTTP $status' : type;
}

class InstanceConfig {
  InstanceConfig(this.raw);
  final Map<String, dynamic> raw;

  Map<String, dynamic> get features =>
      (raw['features'] as Map?)?.cast<String, dynamic>() ?? {};
  Map<String, dynamic> get instance =>
      (raw['instance'] as Map?)?.cast<String, dynamic>() ?? {};
  Map<String, dynamic> get services =>
      (raw['services'] as Map?)?.cast<String, dynamic>() ?? {};
  // Missing/legacy server configs crashed the connect path with a cast
  // error (GlitchTip #I); an empty URL fails through the normal connection
  // error path instead, which the UI already surfaces.
  String get ws => (instance['ws'] as String?) ?? '';
  String get app => (instance['app'] as String?) ?? '';
  String get vapid =>
      ((raw['push'] as Map?)?['vapid_public_key'] as String?) ?? '';
  String get filesUrl => ((services['files'] as Map?)?['url'] as String?) ?? '';
  String get proxyUrl => ((services['proxy'] as Map?)?['url'] as String?) ?? '';
  bool get captchaEnabled =>
      ((features['captcha'] as Map?)?['enabled'] as bool?) ?? false;
  String get captchaKey =>
      ((features['captcha'] as Map?)?['site_key'] as String?) ?? '';
  bool get emailVerification =>
      (features['email_verification'] as bool?) ?? false;
  bool get inviteOnly => (features['invite_only'] as bool?) ?? false;
  Map<String, dynamic> get legalLinks =>
      (features['legal_links'] as Map?)?.cast<String, dynamic>() ?? {};
  Map<String, dynamic> get limits =>
      (features['limits'] as Map?)?.cast<String, dynamic>() ?? {};
  bool get video => videoAllowed;

  /// Whether the logged-in account is still within the `new_user` limit tier.
  /// Set by ClientStore after login based on account age vs `new_user_hours`.
  bool newUserAccount = false;

  Map<String, dynamic> get _userLimits {
    final l = limits;
    final global = (l['global'] as Map?)?.cast<String, dynamic>() ?? {};
    final tier = newUserAccount
        ? (l['new_user'] ?? l['default'])
        : (l['default'] ?? l['new_user']);
    return (tier as Map?)?.cast<String, dynamic>() ??
        global.cast<String, dynamic>();
  }

  /// Max camera/screenshare resolution [width, height] in pixels for this user.
  /// A 0 component means unlimited.
  List<int> get videoResolution {
    final r = (_userLimits['video_resolution'] as List?) ?? const [0, 0];
    return [(r.isNotEmpty ? r[0] : 0) as int, (r.length > 1 ? r[1] : 0) as int];
  }

  /// Max voice bitrate for this user.
  int get voiceQuality =>
      (_userLimits['voice_quality'] as num?)?.toInt() ?? 64000;

  /// Whether the user may use camera/video at all.
  bool get videoAllowed => (_userLimits['video'] as bool?) ?? true;
  int get messageLength =>
      (_userLimits['message_length'] as num?)?.toInt() ?? 2000;
  int get messageAttachments =>
      (_userLimits['message_attachments'] as num?)?.toInt() ?? 5;

  /// Upload size limit in bytes for a given file tag (attachments, avatars, icons, banners, backgrounds, emojis).
  int fileLimit(String tag) =>
      (((_userLimits['file_upload_size_limits'] as Map?)?[tag]) as num?)
          ?.toInt() ??
      20000000;
}

class ApiClient {
  ApiClient(this.baseUrl);

  String baseUrl;
  String? token;
  InstanceConfig? config;

  /// Called with the token snapshot and path when the server rejects that
  /// token as `InvalidSession`. ClientStore installs this hook on its owning
  /// client only; temporary/inactive-account clients deliberately leave it
  /// null so a stale revocation probe cannot sign out the active account.
  void Function(String? token, String path)? onInvalidSession;

  Map<String, String> get _headers => {
    'Content-Type': 'application/json',
    'x-session-token': ?token,
  };

  Future<InstanceConfig> fetchConfig() async {
    final res = await request('GET', '/');
    config = InstanceConfig((res as Map).cast<String, dynamic>());
    return config!;
  }

  Future<dynamic> request(
    String method,
    String path, {
    Object? body,
    Map<String, dynamic>? query,
    Map<String, String>? headers,
  }) async {
    final requestToken = token;
    var uri = '$baseUrl$path';
    if (query != null && query.isNotEmpty) {
      final qs = query.entries
          .where((e) => e.value != null)
          .map(
            (e) =>
                '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent('${e.value}')}',
          )
          .join('&');
      uri += '?$qs';
    }
    final res = await sendRequest(
      method,
      uri,
      headers: {..._headers, ...?headers},
      body: body == null
          ? null
          : Uint8List.fromList(utf8.encode(jsonEncode(body))),
    );
    dynamic parsed;
    if (res.body.isNotEmpty) {
      if (res.body.length > _decodeThreshold) {
        if (kIsWeb) {
          // Yield a frame before decoding large payloads on the single JS
          // thread, then use native TextDecoder + JSON.parse.
          await Future<void>.delayed(Duration.zero);
          parsed = _decodeBody(res.body);
        } else {
          parsed = await compute(_decodeBody, res.body);
        }
      } else {
        parsed = _decodeBody(res.body);
      }
    }
    if (res.status >= 400) {
      final type = parsed is Map ? (parsed['type'] as String? ?? '') : '';
      if (res.status == 401 &&
          type == 'InvalidSession' &&
          path != '/auth/session/logout') {
        onInvalidSession?.call(requestToken, path);
      }
      throw ApiException(res.status, type, parsed);
    }
    return parsed;
  }

  Future<dynamic> get(String path, {Map<String, dynamic>? query}) =>
      request('GET', path, query: query);
  Future<dynamic> post(String path, [Object? body]) =>
      request('POST', path, body: body);
  Future<dynamic> patch(String path, [Object? body]) =>
      request('PATCH', path, body: body);
  Future<dynamic> put(String path, [Object? body]) =>
      request('PUT', path, body: body);
  Future<dynamic> delete(String path, {Object? body}) =>
      request('DELETE', path, body: body);

  Future<Map<String, dynamic>> fetchChannelNotificationSettings(
    String channelId,
  ) async => ((await get('/channels/$channelId/notifications')) as Map)
      .cast<String, dynamic>();

  Future<Map<String, dynamic>> fetchServerNotificationSettings(
    String serverId,
  ) async => ((await get('/servers/$serverId/notifications')) as Map)
      .cast<String, dynamic>();

  Future<void> setChannelNotificationSettings(
    String channelId, {
    String? preference,
    String? mutedUntil,
  }) async {
    await put('/channels/$channelId/notifications', {
      'preference': ?preference,
      'muted_until': ?mutedUntil,
    });
  }

  Future<void> setServerNotificationSettings(
    String serverId, {
    String? preference,
    String? mutedUntil,
  }) async {
    await put('/servers/$serverId/notifications', {
      'preference': ?preference,
      'muted_until': ?mutedUntil,
    });
  }

  /// Uploads to the files service and returns the file id.
  Future<String> uploadFile(
    String tag,
    String name,
    String mime,
    Uint8List bytes,
  ) async {
    final requestToken = token;
    final url = '${config!.filesUrl}/$tag';
    final res = await sendUpload(
      url,
      headers: {'x-session-token': ?requestToken},
      fileName: name,
      mime: mime,
      bytes: bytes,
    );
    if (res.status >= 400) {
      if (res.status == 401) onInvalidSession?.call(requestToken, '/$tag');
      throw ApiException(res.status, 'UploadFailed');
    }
    return (jsonDecode(res.text) as Map)['id'] as String;
  }

  String? fileUrl(String tag, Map? file, {int? width}) {
    final id = file?['_id'] as String?;
    final base = config?.filesUrl;
    if (id == null || base == null || base.isEmpty) return null;
    final minSide =
        (tag == 'icons' || tag == 'avatars') && width != null && width < 256
        ? 256
        : width;
    final q = minSide != null ? '?max_side=$minSide' : '';
    return '$base/$tag/$id$q';
  }

  String defaultAvatar(String userId) =>
      '$baseUrl/users/$userId/default_avatar';
}
