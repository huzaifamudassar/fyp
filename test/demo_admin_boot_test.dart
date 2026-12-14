import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_safety/application/app_dependencies.dart';
import 'package:smart_safety/main.dart';
import 'package:smart_safety/presentation/admin/admin_console_screen.dart';

/// End-to-end guard for the demo sign-in path: booting the real app with
/// demo dependencies, signing in through the Administrator portal, and
/// landing in an Admin Console that shows the seeded demo data.
void main() {
  testWidgets('demo boot: admin signs in and console shows seeded data', (
    tester,
  ) async {
    await tester.pumpWidget(
      MyApp(
        dependencies: AppDependencies.allMocks(),
        splashDuration: Duration.zero,
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(find.text('Administrator'), 80);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Administrator'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue as Administrator'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField).first,
      'admin@example.test',
    );
    await tester.enterText(find.byType(TextField).last, 'demo-password');
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();

    expect(find.byType(AdminConsoleScreen), findsOneWidget);
    // Overview is populated from the demo data set (5 seeded users).
    expect(find.text('Users'), findsWidgets);
    expect(find.text('5'), findsWidgets);

    // The Users section lists the seeded demo accounts.
    await tester.tap(find.text('Users').last);
    await tester.pumpAndSettle();
    expect(find.text('Demo Administrator'), findsOneWidget);
    expect(find.text('Hamza Inayat'), findsOneWidget);
  });
}
