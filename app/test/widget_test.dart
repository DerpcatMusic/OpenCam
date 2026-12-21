import 'package:flutter_test/flutter_test.dart';
import 'package:opencam/main.dart';

void main() {
  testWidgets('OpenCam Studio renders clean 4-tab dock and opens Looks panel',
      (tester) async {
    await tester.pumpWidget(const OpenCamApp());
    await tester.pump();

    expect(find.text('Looks'), findsOneWidget);
    expect(find.text('Camera'), findsOneWidget);
    expect(find.text('Scopes'), findsOneWidget);
    expect(find.text('Connect'), findsOneWidget);

    await tester.tap(find.text('Looks'));
    await tester.pump();
    expect(find.text('Looks & WGSL Shaders'), findsOneWidget);
    expect(find.text('Cinema'), findsOneWidget);
    expect(find.text('Noir'), findsOneWidget);
  });
}
