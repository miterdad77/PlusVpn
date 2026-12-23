import 'package:flutter_test/flutter_test.dart';
import '../main.dart';

void main() {
  testWidgets('PlusVPN dashboard mounts without crashing', (tester) async {
    await tester.pumpWidget(const PlusVpnApp());
    await tester.pump();
    expect(find.byType(DashboardScreen), findsOneWidget);
    expect(find.byType(PlusVpnApp), findsOneWidget);
  });
}
