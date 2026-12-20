import 'package:dawnchat/src/ui/widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('serverBadgeKind parses Go named map and legacy bitmask flags', () {
    expect(serverBadgeKind(null), isNull);
    expect(serverBadgeKind(0), isNull);
    expect(serverBadgeKind(<String, dynamic>{}), isNull);
    expect(
      serverBadgeKind({'com.dawnchat.flags.Official': true}),
      ServerBadgeKind.official,
    );
    expect(
      serverBadgeKind({'com.dawnchat.flags.Verified': true}),
      ServerBadgeKind.verified,
    );
    expect(
      serverBadgeKind({
        'com.dawnchat.flags.Official': true,
        'com.dawnchat.flags.Verified': true,
      }),
      ServerBadgeKind.official,
    );
    expect(serverBadgeKind(1), ServerBadgeKind.official);
    expect(serverBadgeKind(2), ServerBadgeKind.verified);
  });

  testWidgets('ServerBadge renders Official and Verified icons with tooltips', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Row(
            children: [
              ServerBadge(flags: {'com.dawnchat.flags.Official': true}),
              ServerBadge(flags: {'com.dawnchat.flags.Verified': true}),
              ServerBadge(flags: null),
            ],
          ),
        ),
      ),
    );

    expect(find.byIcon(Icons.verified), findsOneWidget);
    expect(find.byIcon(Icons.verified_outlined), findsOneWidget);
    expect(find.byTooltip('Official Server'), findsOneWidget);
    expect(find.byTooltip('Verified'), findsOneWidget);
  });
}
