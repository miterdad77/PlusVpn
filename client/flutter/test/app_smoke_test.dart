import 'package:flutter_test/flutter_test.dart';
import '../main.dart';

void main() {
  testWidgets('PlusVPN startup splash transitions to dashboard', (tester) async {
    await tester.pumpWidget(const PlusVpnApp());
    await tester.pump();
    expect(find.byType(AppStartupSplash), findsOneWidget);
    expect(find.text('PlusVPN'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.byType(DashboardScreen), findsOneWidget);
    expect(find.byType(PlusVpnApp), findsOneWidget);
  });
}
