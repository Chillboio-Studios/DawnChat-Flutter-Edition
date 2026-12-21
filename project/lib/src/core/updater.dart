import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'links.dart';

/// Desktop self-updater. Checks GitHub releases for a newer build, downloads
/// the platform asset in the background, and applies it via the standalone
/// Go updater binary (`dawnchat-updater`) that validates paths, waits for
/// this process to exit, overlay-copies payload files, and relaunches.
///
/// Channels: edge builds (`APP_VERSION_LABEL` = `BE-<sha>`) track the bleeding
/// edge prereleases; release builds (empty label) track stable releases;
/// PR builds (`pr-<id>`) do not self-update.
/// Mobile and web are out of scope — stores and the docker image handle those.
const updaterRepoOwner = 'Chillboio-Studios';
const updaterRepoName = 'DawnChat-Flutter-Edition';

bool get updaterSupported {
  if (kIsWeb) return false;
  if (const bool.fromEnvironment('DAWNCHAT_DISABLE_UPDATER')) return false;
  return Platform.isWindows || Platform.isMacOS || Platform.isLinux;
}

bool get isEdgeBuild => appVersionLabel.startsWith('BE-');
bool get isPrBuild => appVersionLabel.startsWith('pr-');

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
    final clean = v.trim().replaceFirst(RegExp(r'^[vV]'), '');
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
  final target = targetCommit.trim().toLowerCase();
  final local = localSha.trim().toLowerCase();
  if (target.isEmpty || local.isEmpty) return false;
  // A branch name (e.g. "bleeding") in target_commitish is not a commit SHA
  // and would never match localSha, causing an infinite update loop.
  if (!RegExp(r'^[0-9a-f]{7,40}$').hasMatch(target)) return false;
  return !target.startsWith(local) && !local.startsWith(target);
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
  String? _assetPath;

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
    if (isPrBuild) return null;
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15)
      ..userAgent = 'dawnchat-updater';
    try {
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
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15)
      ..userAgent = 'dawnchat-updater';
    try {
      await _cleanupStaging();
      final tmp = await Directory.systemTemp.createTemp('dawnchat-update-');
      _stagingDir = tmp;
      final fileName = Uri.parse(info.downloadUrl).pathSegments.last;
      final assetFile = File('${tmp.path}${Platform.pathSeparator}$fileName');
      final req = await client.getUrl(Uri.parse(info.downloadUrl));
      final resp = await req.close();
      if (resp.statusCode != 200) {
        throw StateError('download failed: HTTP ${resp.statusCode}');
      }
      final sink = assetFile.openWrite();
      try {
        await for (final chunk in resp) {
          sink.add(chunk);
          downloadedBytes += chunk.length;
          if (info.sizeBytes > 0) {
            downloadProgress = (downloadedBytes / info.sizeBytes).clamp(0.0, 1.0);
          }
          _emit();
        }
      } finally {
        await sink.close();
      }
      if (downloadedBytes == 0) {
        throw StateError('download failed: empty response body');
      }
      // No extraction here: the standalone Go helper extracts the archive
      // itself (pure stdlib). Nothing in this process ever spawns tar/unzip
      // or a shell — console-subsystem children of a GUI app flash a console
      // window on Windows, which is exactly what the helper exists to avoid.
      _assetPath = assetFile.path;
      status = UpdateStatus.readyToApply;
    } catch (e) {
      status = UpdateStatus.error;
      errorMessage = e.toString();
      unawaited(_cleanupStaging());
    } finally {
      client.close(force: true);
    }
    _emit();
  }

  /// Launches the standalone updater helper and exits the app. The helper
  /// waits for this process to die, overlay-copies the staged files over the
  /// install location, relaunches, and cleans up.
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

  bool get _isAppImage =>
      Platform.isLinux && (Platform.environment['APPIMAGE'] ?? '').isNotEmpty;

  /// Launches the standalone updater helper detached and exits the app. The
  /// helper is a small Go binary shipped next to the application executable;
  /// it validates every path, waits for this process to exit, overlay-copies
  /// the payload, relaunches, and cleans staging — with no shell anywhere in
  /// the chain. Copy-only semantics mean user data cannot be destroyed even
  /// in the presence of bugs.
  Future<void> _launchSwapper() async {
    final staging = _stagingDir!;
    final assetPath = _assetPath;
    if (assetPath == null) {
      throw StateError('no downloaded asset in staging — cannot apply');
    }

    // The helper ships adjacent to the executable in every desktop package.
    final helperName = Platform.isWindows ? 'dawnchat-updater.exe' : 'dawnchat-updater';
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final bundled = File('$exeDir${Platform.pathSeparator}$helperName');
    if (!await bundled.exists()) {
      throw StateError(
        'the updater helper ($helperName) is missing next to the application — '
        'install the current release manually once and self-updates will work from then on',
      );
    }

    // The helper runs from its own PID-scoped copy outside the staging tree,
    // because on Windows a running executable cannot be deleted (and staging
    // cleanup is one of its jobs), and a fixed filename can collide with a
    // still-exiting or AV-scanned copy from a prior run.
    final runCopyName = Platform.isWindows
        ? 'dawnchat-updater-$pid.exe'
        : 'dawnchat-updater-$pid';
    final runCopy = File('${Directory.systemTemp.path}${Platform.pathSeparator}$runCopyName');
    await bundled.copy(runCopy.path);
    if (!Platform.isWindows) {
      await Process.run('chmod', ['+x', runCopy.path]);
    }

    // Minimal job: the helper derives the install layout itself (exe dir,
    // .app bundle, or AppImage single-file) and extracts the asset in pure
    // Go. Fewer caller-supplied paths means less attack surface.
    final appImagePath = _isAppImage ? Platform.environment['APPIMAGE']! : null;
    final job = jsonEncode(<String, Object?>{
      'pid': pid,
      'exe_path': Platform.resolvedExecutable,
      'asset_path': assetPath,
      'staging_dir': staging.path,
      'appimage_path': ?appImagePath,
    });
    final jobFile = File('${staging.path}${Platform.pathSeparator}job.json');
    await jobFile.writeAsString(job);

    await Process.start(
      runCopy.path,
      ['-job', jobFile.path],
      mode: ProcessStartMode.detached,
    );
  }

  Future<void> _cleanupStaging() async {
    try {
      await _stagingDir?.delete(recursive: true);
    } catch (_) {}
    _stagingDir = null;
    _assetPath = null;
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}

int pidOfSelf() => pid;


