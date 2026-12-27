import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opencam/controller.dart';
import 'package:opencam/main.dart';
import 'package:opencam/theme.dart';
import 'package:opencam/widgets/phone_view.dart';

void main() {
  testWidgets(
      'OpenCam Studio supports Simple & Pro modes, param reset icons, Full Sensor & Custom Resolution',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(const OpenCamApp());
    await tester.pump();

    // Simple mode default: clean rail without Scopes clutter
    expect(find.text('Connect'), findsOneWidget);
    expect(find.text('Looks'), findsOneWidget);
    expect(find.text('Camera'), findsOneWidget);
    expect(find.text('Output'), findsOneWidget);
    expect(find.text('Scopes'), findsNothing);
    expect(find.text('Connect Your Phone'), findsOneWidget);

    // Looks panel has per-param reset tooltip buttons
    await tester.tap(find.text('Looks'));
    await tester.pump();
    expect(find.text('Looks & Shaders'), findsOneWidget);
    expect(find.byTooltip('Reset Exposure'), findsOneWidget);
    expect(find.byTooltip('Reset Temperature'), findsOneWidget);
    expect(find.byTooltip('Reset Sharpen'), findsOneWidget);

    // Camera panel in Simple mode has Full Sensor & clean presets
    await tester.tap(find.text('Camera'));
    await tester.pump();
    expect(find.text('Full Sensor (Uncropped Open Gate)'), findsOneWidget);
    expect(find.text('1080p HD'), findsOneWidget);
    expect(find.text('4K Ultra'), findsOneWidget);

    // Switch to Pro mode -> unlocks Scopes, Custom Resolution, HEVC/AV1/H.264 & manual controls
    await tester.tap(find.text('Pro'));
    await tester.pump();
    expect(find.text('Scopes'), findsOneWidget);
    expect(find.text('Custom Resolution (W × H)'), findsOneWidget);
    expect(find.text('HEVC'), findsOneWidget);
    expect(find.text('AV1'), findsOneWidget);
    expect(find.text('H.264'), findsOneWidget);
    expect(find.byTooltip('Reset resolution to 1920×1080'), findsOneWidget);

    // Output tab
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
  });

  testWidgets('PhoneCameraView shows permission gate (not PC UI) when camera not started, and live HUD once started',
      (tester) async {
    tester.view.physicalSize = const Size(400, 820);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final controller = StudioController()
      ..role = AppRole.phone
      ..cameraPermissionDenied = true;

    await tester.pumpWidget(
      MaterialApp(
        theme: StudioTheme.dark(),
        home: ListenableBuilder(
          listenable: controller,
          builder: (_, _) => PhoneCameraView(controller: controller),
        ),
      ),
    );
    await tester.pump();

    // Must show phone permission gate, NOT desktop onboarding
    expect(find.text('Camera Access Needed'), findsOneWidget);
    expect(find.text('Allow Camera Access'), findsOneWidget);
    expect(find.text('Connect Your Phone'), findsNothing);
    expect(find.text('Try Test Camera & Shaders'), findsNothing);

    // Simulate camera starting -> live viewfinder + Scan PC QR CTA appear
    controller
      ..textureId = 7
      ..cameraPermissionDenied = false
      ..notifyListeners();
    await tester.pump();

    expect(find.text('Scan PC QR Code'), findsOneWidget);
    expect(find.byType(Texture), findsOneWidget);
  });
}
