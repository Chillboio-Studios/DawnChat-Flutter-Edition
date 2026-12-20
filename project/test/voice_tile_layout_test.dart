import 'package:dawnchat/src/ui/voice/voice_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('voice participant tiles fit inside wide shallow modal without overflow (#10)', () {
    // 1 user in a 900x250 voice card: 16:9 height must not exceed 250.
    final w1 = computeVoiceTileWidth(
      maxWidth: 900,
      maxHeight: 250,
      count: 1,
      phone: false,
      fullscreen: false,
    );
    expect(w1 * 9 / 16, lessThanOrEqualTo(250.01));
    expect(w1, lessThanOrEqualTo(900));

    // 2 users in a 900x250 voice card: 2 side-by-side tiles fit in height.
    final w2 = computeVoiceTileWidth(
      maxWidth: 900,
      maxHeight: 250,
      count: 2,
      phone: false,
      fullscreen: false,
    );
    expect(w2 * 9 / 16, lessThanOrEqualTo(250.01));
    expect(w2 * 2, lessThanOrEqualTo(900));

    // 4 users in a 500x250 voice card: 2x2 grid fits inside both dimensions.
    final w4 = computeVoiceTileWidth(
      maxWidth: 500,
      maxHeight: 250,
      count: 4,
      phone: false,
      fullscreen: false,
    );
    expect(w4 * 9 / 16 * 2, lessThanOrEqualTo(250.01));
    expect(w4 * 2, lessThanOrEqualTo(500));

    // Short 640x360 window keeps unfocused tiles wide enough for names & icons.
    final wShort = computeVoiceTileWidth(
      maxWidth: 600,
      maxHeight: 36,
      count: 2,
      phone: true,
      fullscreen: false,
    );
    expect(wShort, greaterThanOrEqualTo(120));
  });
}
