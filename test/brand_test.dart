import 'package:donasi_transparan/brand.dart';
import 'package:donasi_transparan/impact_theme.dart';
import 'package:donasi_transparan/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Sign-in shows the brand and replays the mascot animation', (
    tester,
  ) async {
    await tester.pumpWidget(
        MaterialApp(theme: ImpactTheme.light, home: const AuthPage()));
    await tester.pumpAndSettle();

    expect(find.text('DecentraDonate'), findsOneWidget);
    expect(find.byType(BrandLogo), findsOneWidget);
    final mascot = find.byType(BrandMascot);
    final motion = find.descendant(
      of: mascot,
      matching: find.byType(TweenAnimationBuilder<double>),
    );
    final originalAnimation = tester.widget(motion).key;

    await tester.tap(find.byTooltip('Putar animasi maskot'));
    await tester.pumpAndSettle();

    expect(tester.widget(motion).key, isNot(originalAnimation));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Mascot stays visible with reduced motion enabled',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: Scaffold(body: BrandMascot()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(Image), findsOneWidget);
    expect(find.byTooltip('Putar animasi maskot'), findsNothing);
    expect(find.byType(TweenAnimationBuilder<double>), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
