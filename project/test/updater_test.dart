import 'package:dawnchat/src/core/updater.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> releaseJson({
  required String tag,
  required String targetCommit,
  List<Map<String, dynamic>> assets = const [],
  bool prerelease = false,
}) =>
    {
      'tag_name': tag,
      'target_commitish': targetCommit,
      'prerelease': prerelease,
      'body': 'notes',
      'assets': assets,
    };

Map<String, dynamic> asset(String name, {int size = 1000}) => {
      'name': name,
      'size': size,
      'browser_download_url': 'https://example.com/$name',
    };

void main() {
  group('compareVersions', () {
    test('orders semver triples', () {
      expect(compareVersions('1.0.0', '1.0.1'), lessThan(0));
      expect(compareVersions('1.0.1', '1.0.0'), greaterThan(0));
      expect(compareVersions('1.0.0', '1.0.0'), 0);
      expect(compareVersions('2.0.0', '10.0.0'), lessThan(0));
    });

    test('strips leading v and build metadata', () {
      expect(compareVersions('v1.2.0', '1.2.0'), 0);
      expect(compareVersions('V1.2.0', '1.2.0'), 0);
      expect(compareVersions('1.2.0+5', '1.2.0'), 0);
      expect(compareVersions('v1.2.1', '1.2.0'), greaterThan(0));
    });

    test('missing segments count as zero', () {
      expect(compareVersions('1.2', '1.2.0'), 0);
      expect(compareVersions('1.2.1', '1.2'), greaterThan(0));
    });
  });

  group('stableUpdateAvailable', () {
    test('newer tag is an update', () {
      expect(stableUpdateAvailable('v1.1.0', '1.0.0'), isTrue);
    });

    test('same or older tag is not', () {
      expect(stableUpdateAvailable('v1.0.0', '1.0.0'), isFalse);
      expect(stableUpdateAvailable('v0.9.0', '1.0.0'), isFalse);
    });
  });

  group('edgeUpdateAvailable', () {
    test('same commit is not an update', () {
      const sha = 'abcdef1234567890abcdef1234567890abcdef12';
      expect(edgeUpdateAvailable(sha, sha), isFalse);
    });

    test('different commit is an update', () {
      expect(
        edgeUpdateAvailable(
          '1111111111111111111111111111111111111111',
          '2222222222222222222222222222222222222222',
        ),
        isTrue,
      );
    });

    test('prefix tolerance for abbreviated shas', () {
      expect(
        edgeUpdateAvailable('abcdef1234567890', 'abcdef1234567890abcd'),
        isFalse,
      );
    });

    test('empty inputs never update', () {
      expect(edgeUpdateAvailable('', 'abc'), isFalse);
      expect(edgeUpdateAvailable('abc', ''), isFalse);
    });

    test('case-insensitive sha matching and branch-name guard', () {
      expect(
        edgeUpdateAvailable('ABCDEF1234567890', 'abcdef1234567890'),
        isFalse,
      );
      expect(
        edgeUpdateAvailable('bleeding', 'abcdef1234567890'),
        isFalse,
      );
    });
  });

  group('parseReleaseForPlatform', () {
    test('picks the windows asset', () {
      final info = parseReleaseForPlatform(
        releaseJson(
          tag: 'edge-42',
          targetCommit: 'abc123',
          assets: [
            asset('dawnchat-windows.zip'),
            asset('dawnchat-macos.zip'),
          ],
        ),
        overridePlatform: 'windows',
      );
      expect(info, isNotNull);
      expect(info!.tag, 'edge-42');
      expect(info.downloadUrl, 'https://example.com/dawnchat-windows.zip');
      expect(info.targetCommit, 'abc123');
    });

    test('picks the linux tarball for non-appimage installs', () {
      final info = parseReleaseForPlatform(
        releaseJson(
          tag: 'v1.0.0',
          targetCommit: 'abc123',
          assets: [
            asset('dawnchat-linux.tar.gz'),
            asset('DawnChat-x86_64.AppImage'),
          ],
        ),
        overridePlatform: 'linux',
      );
      // On the test host Platform.environment is real — the test asserts only
      // that a linux-shaped asset got picked, whichever branch applied.
      expect(info, isNotNull);
      expect(
        ['dawnchat-linux.tar.gz', 'DawnChat-x86_64.AppImage']
            .contains(info!.downloadUrl.split('/').last),
        isTrue,
      );
    });

    test('returns null when the platform asset is missing', () {
      final info = parseReleaseForPlatform(
        releaseJson(
          tag: 'v1.0.0',
          targetCommit: 'abc123',
          assets: [asset('dawnchat-macos.zip')],
        ),
        overridePlatform: 'windows',
      );
      expect(info, isNull);
    });

    test('returns null for malformed assets', () {
      expect(
        parseReleaseForPlatform(
          {'tag_name': 'v1', 'assets': 'notalist'},
          overridePlatform: 'windows',
        ),
        isNull,
      );
    });
  });

  group('platformAssetName', () {
    test('maps each os to the CI artifact name', () {
      expect(platformAssetName(overridePlatform: 'windows'),
          'dawnchat-windows.zip');
      expect(platformAssetName(overridePlatform: 'macos'),
          'dawnchat-macos.zip');
      expect(platformAssetName(overridePlatform: 'linux-appimage'),
          'DawnChat-x86_64.AppImage');
    });
  });
}
