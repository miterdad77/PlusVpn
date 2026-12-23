import 'package:flutter_test/flutter_test.dart';
import '../main.dart';

void main() {
  testWidgets('PlusVPN dashboard and navigation render', (tester) async {
    await tester.pumpWidget(const PlusVpnApp());
    await tester.pumpAndSettle();

    // Verify visible dashboard content and all four bottom-navigation labels.
    expect(find.text('Network speed'), findsOneWidget);
    expect(find.text('Dashboard'), findsOneWidget);
    expect(find.text('Proxies'), findsOneWidget);
    expect(find.text('Profiles'), findsOneWidget);
    expect(find.text('Tools'), findsOneWidget);
    expect(find.text('No profile selected'), findsOneWidget);
  });
}
