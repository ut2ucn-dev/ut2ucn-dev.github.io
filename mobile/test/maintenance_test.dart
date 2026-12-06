import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stemik/demo/demo_api.dart';
import 'package:stemik/desktop/desktop_shell.dart';
import 'package:stemik/ui/maintenance.dart';

import 'desktop_test.dart' show closeMacApp, mac, pumpMacApp;

Future<void> settle(WidgetTester tester) async {
  await tester.pumpAndSettle();
  await tester.pump(const Duration(seconds: 1));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => maintenance.value = const MaintenanceState());

  testWidgets('a superadmin switches maintenance on and off; meanwhile a banner shows', (tester) async {
    final store = await pumpMacApp(tester, role: 'superadmin');
    final api = store.api as DemoApi;
    await settle(tester);
    // At the end of the Адміністрування group in the sidebar.
    await tester.scrollUntilVisible(
      find.byType(Switch),
      200,
      scrollable: find.descendant(of: find.byType(DesktopShell), matching: find.byType(Scrollable)).first,
    );
    expect(find.text('Система на обслуговуванні'), findsOneWidget, reason: 'the switch in Адміністрування');

    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Оновлюємо систему до 18:00');
    await tester.tap(find.text('Так, увімкнути'));
    await settle(tester);
    expect(api.maintenanceRow['maintenance_mode'], isTrue);
    expect(api.maintenanceRow['maintenance_message'], 'Оновлюємо систему до 18:00');
    expect(find.textContaining('Режим обслуговування увімкнено'), findsWidgets, reason: 'the superadmin keeps working');
    expect(find.text('Перевірити знову'), findsNothing);

    // The banner moved the sidebar down a little.
    await tester.ensureVisible(find.byType(Switch).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Switch).first);
    await settle(tester);
    expect(api.maintenanceRow['maintenance_mode'], isFalse);
    await closeMacApp(tester, store);
  }, variant: mac);

  testWidgets('everyone else gets the banner over the CRM and can\'t use it', (tester) async {
    final store = await pumpMacApp(tester, role: 'admin');
    final api = store.api as DemoApi;
    api.maintenanceRow = {
      'maintenance_mode': true,
      'maintenance_message': 'Оновлюємо систему до 18:00',
      'maintenance_since': '2026-12-06T14:30:00Z',
    };
    await tester.pump(const Duration(seconds: 31));
    await settle(tester);
    expect(find.text('Система на обслуговуванні'), findsOneWidget);
    expect(find.text('Оновлюємо систему до 18:00'), findsOneWidget);
    expect(find.byType(AbsorbPointer), findsWidgets);
    expect(find.text('Перевірити знову'), findsOneWidget);

    // Switched off: the CRM is back after "Перевірити знову".
    api.maintenanceRow = {'maintenance_mode': false};
    await tester.tap(find.text('Перевірити знову'));
    await settle(tester);
    expect(find.text('Перевірити знову'), findsNothing);
    await closeMacApp(tester, store);
  }, variant: mac);
}
