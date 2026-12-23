import 'package:flutter_test/flutter_test.dart';
import '../main.dart';

void main() {
  testWidgets('PlusVPN shows the branded splash then opens dashboard after two seconds', (tester) async {
    await tester.pumpWidget(const PlusVpnApp());

    expect(find.byType(StartupSplashScreen), findsOneWidget);
    expect(find.byType(DashboardScreen), findsNothing);

    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();

    expect(find.byType(DashboardScreen), findsOneWidget);
    expect(find.byType(PlusVpnApp), findsOneWidget);
  });
}
