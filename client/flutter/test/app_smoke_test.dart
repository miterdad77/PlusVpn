import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import '../main.dart';

void main() {
  testWidgets('PlusVPN dashboard mounts and tab navigation responds', (tester) async {
    await tester.pumpWidget(const PlusVpnApp());
    await tester.pump();

    expect(find.byType(DashboardScreen), findsOneWidget);
    expect(find.byType(Scaffold), findsOneWidget);
    expect(find.byIcon(Icons.dashboard), findsOneWidget);
    expect(find.byIcon(Icons.language), findsOneWidget);
    expect(find.byIcon(Icons.description), findsOneWidget);
    expect(find.byIcon(Icons.work), findsOneWidget);

    await tester.tap(find.byIcon(Icons.language));
    await tester.pump();
    expect(find.byType(DashboardScreen), findsOneWidget);
  });
}
