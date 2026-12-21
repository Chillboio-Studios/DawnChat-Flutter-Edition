import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'links.dart';

/// Desktop self-updater. Checks GitHub releases for a newer build, downloads
/// the platform asset in the background, and applies it via a small detached
/// helper script that waits for this process to exit before swapping files
/// and relaunching.
///
/// Channels: edge builds (`APP_VERSION_LABEL` = `BE-<sha>`) track the bleeding
/// edge prereleases; release builds (empty label) track stable releases.
/// Mobile and web are out of scope — stores and the docker image handle those.
const updaterRepoOwner = 'Chillboio-Studios';
const updaterRepoName = 'DawnChat-Flutter-Edition';

bool get updaterSupported {
  // HARD DISABLED: the shell-script swapper destroyed user files (install dir
  // and parent directory contents). No checks, no downloads, no applies until
  // the updater is rewritten as a validated standalone binary.
  return false;
}

bool get isEdgeBuild => appVersionLabel.startsWith('BE-');

/// The commit sha embedded in edge build labels, or null for stable builds.
String? get edgeBuildSha {
  if (!isEdgeBuild) return null;
  final sha = appVersionLabel.substring(3).trim();
  return sha.isEmpty ? null : sha;
}

class UpdateInfo {
  final String tag;
  final String versionLabel;
  final String downloadUrl;
  final int sizeBytes;
  final String notes;
  final String targetCommit;

  const UpdateInfo({
    required this.tag,
    required this.versionLabel,
    required this.downloadUrl,
    required this.sizeBytes,
    required this.notes,
    required this.targetCommit,
  });
}

enum UpdateStatus {
  idle,
  checking,
  upToDate,
  available,
  downloading,
  readyToApply,
  applying,
  error,
}

/// Compares two semver-ish version triples. Returns negative when a < b.
/// Non-numeric segments compare as zero; missing segments are zero.
int compareVersions(String a, String b) {
  List<int> parts(String v) {
    final clean = v.startsWith('v') ? v.substring(1) : v;
    final core = clean.split('+').first.split('-').first;
    final segs = core.split('.');
    final out = <int>[];
    for (final s in segs) {
      out.add(int.tryParse(s) ?? 0);
    }
    while (out.length < 3) {
      out.add(0);
    }
    return out;
  }

  final pa = parts(a);
  final pb = parts(b);
  for (var i = 0; i < 3; i++) {
    if (pa[i] != pb[i]) return pa[i] - pb[i];
  }
  return 0;
}

/// The asset name the CI release jobs publish for the current platform.
String? platformAssetName({String? overridePlatform}) {
  var os = overridePlatform ??
      (Platform.isWindows
          ? 'windows'
          : Platform.isMacOS
              ? 'macos'
              : 'linux');
  // 'linux-appimage' is a test/override convenience: linux + forced AppImage.
  var forceAppImage = false;
  if (os == 'linux-appimage') {
    os = 'linux';
    forceAppImage = true;
  }
  switch (os) {
    case 'windows':
      return 'dawnchat-windows.zip';
    case 'macos':
      return 'dawnchat-macos.zip';
    case 'linux':
      // AppImage instances update the image file itself, not an extracted tree.
      if (forceAppImage ||
          (Platform.environment['APPIMAGE'] ?? '').isNotEmpty) {
        return 'DawnChat-x86_64.AppImage';
      }
      return 'dawnchat-linux.tar.gz';
  }
  return null;
}

/// Picks the update asset out of a decoded GitHub release JSON object.
/// Returns null when the release carries no asset for this platform.
UpdateInfo? parseReleaseForPlatform(
  Map<String, dynamic> release, {
  String? overridePlatform,
}) {
  final want = platformAssetName(overridePlatform: overridePlatform);
  if (want == null) return null;
  final assets = release['assets'];
  if (assets is! List) return null;
  for (final a in assets) {
    if (a is Map && a['name'] == want) {
      final url = a['browser_download_url'];
      if (url is! String || url.isEmpty) return null;
      return UpdateInfo(
        tag: (release['tag_name'] ?? '').toString(),
        versionLabel: (release['tag_name'] ?? '').toString(),
        downloadUrl: url,
        sizeBytes: (a['size'] is int) ? a['size'] as int : 0,
        notes: (release['body'] ?? '').toString(),
        targetCommit: (release['target_commitish'] ?? '').toString(),
      );
    }
  }
  return null;
}

/// Whether [releaseTag] (a stable vX.Y.Z tag) is newer than the locally
/// installed version string.
bool stableUpdateAvailable(String releaseTag, String localVersion) {
  return compareVersions(releaseTag, localVersion) > 0;
}

/// Whether an edge release pointing at [targetCommit] represents a build
/// different from this one. Shas are unordered, so any mismatch is treated
/// as an update — edge users always move with the branch tip.
bool edgeUpdateAvailable(String targetCommit, String localSha) {
  if (targetCommit.isEmpty || localSha.isEmpty) return false;
  return !targetCommit.startsWith(localSha) && !localSha.startsWith(targetCommit);
}

class DesktopUpdater extends ChangeNotifier {
  UpdateStatus status = UpdateStatus.idle;
  UpdateInfo? update;
  String? errorMessage;
  double downloadProgress = 0;
  int downloadedBytes = 0;

  Timer? _timer;
  bool _disposed = false;
  Directory? _stagingDir;

  static const _apiBase = 'https://api.github.com/repos';

  /// Starts a one-shot check now plus a periodic re-check every 6 hours.
  void startBackgroundChecks() {
    if (!updaterSupported) return;
    // Debug builds are dev loops (flutter run) — never auto-check, since the
    // install dir is the build output directory and an apply would clobber it.
    if (kDebugMode) return;
    unawaited(Future.delayed(const Duration(seconds: 20), check));
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(hours: 6), (_) => check());
  }

  void _emit() {
    if (!_disposed) notifyListeners();
  }

  /// Checks GitHub for a newer release in this build's channel.
  Future<void> check() async {
    if (!updaterSupported) return;
    if (status == UpdateStatus.downloading || status == UpdateStatus.applying) {
      return;
    }
    // Remember any completed staging so a re-check doesn't clobber it.
    final stagedTag =
        status == UpdateStatus.readyToApply ? update?.tag : null;
    status = UpdateStatus.checking;
    errorMessage = null;
    _emit();
    try {
      final info = await _fetchUpdate();
      if (info == null) {
        if (stagedTag != null) {
          // The channel no longer shows this update (e.g. release pulled) —
          // keep the staged download; it is still a valid newer build.
          status = UpdateStatus.readyToApply;
        } else {
          status = UpdateStatus.upToDate;
          update = null;
        }
      } else if (stagedTag != null && stagedTag == info.tag) {
        update = info;
        status = UpdateStatus.readyToApply;
      } else {
        update = info;
        status = UpdateStatus.available;
        _emit();
        // Auto-update means no waiting on a click: download in the background
        // and surface the restart action when the payload is staged.
        unawaited(download());
        return;
      }
    } catch (e) {
      status = UpdateStatus.error;
      errorMessage = e.toString();
    }
    _emit();
  }

  Future<UpdateInfo?> _fetchUpdate() async {
    final client = HttpClient();
    try {
      client.userAgent = 'dawnchat-updater';
      if (isEdgeBuild) {
        final sha = edgeBuildSha;
        if (sha == null) return null;
        final req = await client.getUrl(Uri.parse(
            '$_apiBase/$updaterRepoOwner/$updaterRepoName/releases?per_page=15'));
        final resp = await req.close();
        if (resp.statusCode != 200) return null;
        final body = await resp.transform(utf8.decoder).join();
        final list = jsonDecode(body);
        if (list is! List) return null;
        for (final rel in list) {
          if (rel is! Map<String, dynamic>) continue;
          if (rel['prerelease'] != true) continue;
          final tag = (rel['tag_name'] ?? '').toString();
          if (!tag.startsWith('edge-')) continue;
          final parsed = parseReleaseForPlatform(rel);
          if (parsed == null) continue;
          if (edgeUpdateAvailable(parsed.targetCommit, sha)) {
            return parsed;
          }
          return null;
        }
        return null;
      } else {
        final req = await client.getUrl(Uri.parse(
            '$_apiBase/$updaterRepoOwner/$updaterRepoName/releases/latest'));
        final resp = await req.close();
        if (resp.statusCode != 200) return null;
        final body = await resp.transform(utf8.decoder).join();
        final rel = jsonDecode(body);
        if (rel is! Map<String, dynamic>) return null;
        final parsed = parseReleaseForPlatform(rel);
        if (parsed == null) return null;
        final local = await PackageInfo.fromPlatform();
        if (stableUpdateAvailable(parsed.tag, local.version)) {
          return parsed;
        }
        return null;
      }
    } finally {
      client.close();
    }
  }

  /// Downloads the pending update into a staging directory, verifies it, and
  /// transitions to readyToApply. Progress is exposed via downloadProgress.
  Future<void> download() async {
    final info = update;
    if (info == null || status != UpdateStatus.available) return;
    status = UpdateStatus.downloading;
    downloadProgress = 0;
    downloadedBytes = 0;
    errorMessage = null;
    _emit();
    try {
      final tmp = await Directory.systemTemp.createTemp('dawnchat-update-');
      _stagingDir = tmp;
      final assetFile = File('${tmp.path}${Platform.pathSeparator}${info.downloadUrl.split('/').last}');
      final client = HttpClient();
      client.userAgent = 'dawnchat-updater';
      final req = await client.getUrl(Uri.parse(info.downloadUrl));
      final resp = await req.close();
      if (resp.statusCode != 200) {
        throw StateError('download failed: HTTP ${resp.statusCode}');
      }
      final sink = assetFile.openWrite();
      await for (final chunk in resp) {
        sink.add(chunk);
        downloadedBytes += chunk.length;
        if (info.sizeBytes > 0) {
          downloadProgress = downloadedBytes / info.sizeBytes;
        }
        _emit();
      }
      await sink.close();
      client.close();
      await _extract(assetFile, tmp);
      status = UpdateStatus.readyToApply;
    } catch (e) {
      status = UpdateStatus.error;
      errorMessage = e.toString();
      unawaited(_cleanupStaging());
    }
    _emit();
  }

  Future<void> _extract(File asset, Directory staging) async {
    final extractDir = Directory('${staging.path}${Platform.pathSeparator}extracted');
    await extractDir.create();
    final name = asset.path.toLowerCase();
    if (name.endsWith('.appimage')) {
      // No extraction: the file itself is the update payload.
      await asset.rename('${extractDir.path}${Platform.pathSeparator}DawnChat.AppImage');
      return;
    }
    // System tar handles zip and tar.gz on every supported desktop platform
    // (Windows 10+ ships bsdtar as tar.exe).
    final result = await Process.run(
      'tar',
      ['-xf', asset.path, '-C', extractDir.path],
      runInShell: true,
    );
    if (result.exitCode != 0) {
      throw StateError('extraction failed: ${result.stderr}');
    }
  }

  /// Writes the platform swap script, launches it detached, and exits the
  /// app. The script waits for this process to die, copies the staged files
  /// over the install location, relaunches, and cleans up.
  Future<void> applyAndRestart() async {
    if (status != UpdateStatus.readyToApply || _stagingDir == null) return;
    status = UpdateStatus.applying;
    _emit();
    try {
      await _launchSwapper();
      exit(0);
    } catch (e) {
      status = UpdateStatus.error;
      errorMessage = e.toString();
      _emit();
    }
  }

  String get _installDir => File(Platform.resolvedExecutable).parent.path;

  bool get _isAppImage =>
      Platform.isLinux && (Platform.environment['APPIMAGE'] ?? '').isNotEmpty;

  Future<void> _launchSwapper() async {
    final staging = _stagingDir!;
    final extracted = '${staging.path}${Platform.pathSeparator}extracted';
    if (Platform.isWindows) {
      final script = File('${staging.path}${Platform.pathSeparator}apply.ps1');
      final exe = Platform.resolvedExecutable;
      await script.writeAsString('''
\$ErrorActionPreference = 'Stop'
\$src = '${_psEscape(extracted)}'
\$dst = '${_psEscape(_installDir)}'
\$exe = '${_psEscape(exe)}'
while (Get-Process -Id ${pidOfSelf()} -ErrorAction SilentlyContinue) {
  Start-Sleep -Milliseconds 500
}
Copy-Item -Path "\$src\\*" -Destination \$dst -Recurse -Force
Start-Process -FilePath \$exe -WorkingDirectory \$dst
Remove-Item -Recurse -Force '${_psEscape(staging.path)}' -ErrorAction SilentlyContinue
''');
      await Process.start(
        'powershell',
        ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', script.path],
        mode: ProcessStartMode.detached,
      );
      return;
    }

    if (Platform.isMacOS) {
      // The executable lives inside <App>.app/Contents/MacOS; the update
      // payload zip contains the .app bundle at its root.
      final exeFile = File(Platform.resolvedExecutable);
      final appBundle = exeFile.parent.parent.parent.path; // <name>.app
      final parentDir = File(appBundle).parent.path;
      final appName = appBundle.split(Platform.pathSeparator).last;
      final script = File('${staging.path}/apply.sh');
      await script.writeAsString('''
#!/bin/bash
while kill -0 ${pidOfSelf()} 2>/dev/null; do sleep 0.5; done
APP_SRC="\$(find '${_shEscape(extracted)}' -maxdepth 2 -name '*.app' | head -1)"
if [ -z "\$APP_SRC" ]; then exit 1; fi
TARGET='${_shEscape(parentDir)}/$appName'
BACKUP="\$TARGET.update-backup"
rm -rf "\$BACKUP"
mv "\$TARGET" "\$BACKUP" 2>/dev/null
if ditto "\$APP_SRC" "\$TARGET"; then
  rm -rf "\$BACKUP"
else
  rm -rf "\$TARGET"
  mv "\$BACKUP" "\$TARGET" 2>/dev/null
  exit 1
fi
open "\$TARGET"
rm -rf '${_shEscape(staging.path)}'
''');
      await Process.start('chmod', ['+x', script.path]);
      await Process.start('bash', [script.path], mode: ProcessStartMode.detached);
      return;
    }

    // Linux
    final script = File('${staging.path}/apply.sh');
    if (_isAppImage) {
      final imagePath = Platform.environment['APPIMAGE']!;
      await script.writeAsString('''
#!/bin/bash
while kill -0 ${pidOfSelf()} 2>/dev/null; do sleep 0.5; done
cp -f '${_shEscape(extracted)}/DawnChat.AppImage' '${_shEscape(imagePath)}'
chmod +x '${_shEscape(imagePath)}'
'${_shEscape(imagePath)}' &
rm -rf '${_shEscape(staging.path)}'
''');
    } else {
      final exe = Platform.resolvedExecutable;
      await script.writeAsString('''
#!/bin/bash
while kill -0 ${pidOfSelf()} 2>/dev/null; do sleep 0.5; done
cp -rf '${_shEscape(extracted)}'/* '${_shEscape(_installDir)}/'
'${_shEscape(exe)}' &
rm -rf '${_shEscape(staging.path)}'
''');
    }
    await Process.start('chmod', ['+x', script.path]);
    await Process.start('bash', [script.path], mode: ProcessStartMode.detached);
  }

  Future<void> _cleanupStaging() async {
    try {
      await _stagingDir?.delete(recursive: true);
    } catch (_) {}
    _stagingDir = null;
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}

int pidOfSelf() => pid;

String _psEscape(String path) => path.replaceAll("'", "''");

String _shEscape(String path) => path.replaceAll("'", "'\\''");
