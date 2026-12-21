import 'dart:convert';
import 'dart:typed_data';

import 'package:dawnchat/src/core/image_cache.dart';
import 'package:dawnchat/src/ui/net_image.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _svg =
    '<svg xmlns="http://www.w3.org/2000/svg" width="10" height="10">'
    '<rect width="10" height="10" fill="#fff"/></svg>';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'NetSvg adopts bytes recovered by another widget instead of sticking on '
    'the fallback',
    (tester) async {
      useDiskImageCache = false;
      const url = 'http://0.0.0.0:1/nonexistent-icon.svg';
      final firstKey = GlobalKey();

      Widget tree() => MaterialApp(
        home: Scaffold(
          body: NetSvg(
            url,
            key: firstKey,
            width: 10,
            height: 10,
            errorBuilder: (c, e, s) => const Text('fallback'),
          ),
        ),
      );

      // The widget's own fetch fails (tests get a mocked 400) — fallback.
      await tester.pumpWidget(tree());
      await tester.pump();
      expect(find.text('fallback'), findsOneWidget);

      // Another widget then fetches the same URL successfully — the bytes
      // land in the shared memory cache.
      seedCachedBytesForTest(url, Uint8List.fromList(utf8.encode(_svg)));

      // Rebuilding must adopt the recovered bytes rather than keeping the
      // failed future until the URL changes or the widget remounts.
      await tester.pumpWidget(tree());
      await tester.pump();
      expect(find.text('fallback'), findsNothing);
    },
  );
}
