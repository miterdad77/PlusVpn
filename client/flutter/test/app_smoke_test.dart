import 'package:flutter_test/flutter_test.dart';
import 'package:plusvpn/main.dart';

void main() {
  testWidgets('PlusVPN dashboard and navigation render', (tester) async {
    await tester.pumpWidget(const PlusVpnApp());
    await tester.pump();

    expect(find.text('Dashboard'), findsOneWidget);
    expect(find.text('Proxies'), findsOneWidget);
    expect(find.text('Profiles'), findsOneWidget);
    expect(find.text('Tools'), findsOneWidget);
    expect(find.text('No profile selected'), findsOneWidget);
  });
}
