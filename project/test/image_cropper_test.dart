import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

import 'package:dawnchat/src/ui/image_cropper.dart';

void main() {
  testWidgets(
    'ImageCropDialog preserves original image aspect ratio inside crop viewport',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      // 400x200 (2:1) landscape image cropped in a 1:1 viewport.
      final src = img.Image(width: 400, height: 200);
      img.fill(src, color: img.ColorRgb8(40, 120, 200));
      final bytes = Uint8List.fromList(img.encodePng(src));

      PickedImage? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  result = await showDialog<PickedImage>(
                    context: context,
                    builder: (_) => ImageCropDialog(
                      bytes: bytes,
                      image: src,
                      shape: CropShape.circle,
                      aspectRatio: 1,
                      name: 'avatar',
                    ),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      // The rendered Image inside InteractiveViewer must keep its 2:1 aspect
      // ratio rather than being forced to the 1:1 viewport size.
      final imageSize = tester.getSize(find.byType(Image));
      expect(
        imageSize.width / imageSize.height,
        closeTo(2.0, 0.01),
      );

      await tester.tap(find.text('Crop'));
      await tester.pumpAndSettle();

      expect(result, isNotNull);
      final out = img.decodePng(result!.bytes);
      expect(out, isNotNull);
      expect(out!.width, 200);
      expect(out.height, 200);
    },
  );
}
