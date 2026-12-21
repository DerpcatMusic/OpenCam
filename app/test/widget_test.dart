import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opencam/main.dart';

void main() {
  testWidgets('OpenCam Studio renders vertical rail, QR onboarding, and Looks panel',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(const OpenCamApp());
    await tester.pump();

    expect(find.text('Connect'), findsOneWidget);
    expect(find.text('Looks'), findsOneWidget);
    expect(find.text('Camera'), findsOneWidget);
    expect(find.text('Scopes'), findsOneWidget);
    expect(find.text('Output'), findsOneWidget);
    expect(find.text('Connect Your Phone'), findsOneWidget);

    await tester.tap(find.text('Looks'));
    await tester.pump();
    expect(find.text('Looks & Shaders'), findsOneWidget);
    expect(find.text('Cinema'), findsOneWidget);
    expect(find.text('Noir'), findsOneWidget);

    await tester.tap(find.text('Camera'));
    await tester.pump();
    expect(find.text('HEVC'), findsOneWidget);
    expect(find.text('AV1'), findsOneWidget);
    expect(find.text('H.264'), findsOneWidget);

    await tester.tap(find.text('Output'));
    await tester.pump();
    expect(find.text('Virtual Camera Output'), findsOneWidget);
  });

  testWidgets('OpenCam Studio renders cleanly at narrow mobile size without overflow',
      (tester) async {
    tester.view.physicalSize = const Size(400, 820);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(const OpenCamApp());
    await tester.pump();

    expect(find.text('Connect'), findsOneWidget);
    expect(find.text('Looks'), findsOneWidget);
    expect(find.text('Camera'), findsOneWidget);
    expect(find.text('Scopes'), findsOneWidget);
  });
}
