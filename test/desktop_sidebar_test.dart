import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quickbill/models/employee.dart';
import 'package:quickbill/providers/desktop_nav_provider.dart';
import 'package:quickbill/providers/employee_provider.dart';
import 'package:quickbill/screens/desktop/desktop_shell.dart';

class _TestEmployeeNotifier extends CurrentEmployeeNotifier {
  _TestEmployeeNotifier(super.ref, Employee initial) {
    state = AsyncValue.data(initial);
  }

  @override
  Future<void> loadSession() async {}
}

Employee _ownerEmployee() => Employee(
      id: 1,
      name: 'Shop Owner',
      pin: Employee.hashPin('1234'),
      role: EmployeeRole.owner,
      status: EmployeeStatus.active,
    );

Employee _restrictedCashier() => Employee(
      id: 2,
      name: 'Cashier 1',
      pin: Employee.hashPin('5678'),
      role: EmployeeRole.staff,
      permissions: EmployeePermissions.cashier(),
      status: EmployeeStatus.active,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Desktop Sidebar - Collapsible & Resizable Navigation Suite', () {
    testWidgets('1. Sized-up mode displays full labels, shortcuts, and default width for Owner', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            currentEmployeeProvider.overrideWith((ref) => _TestEmployeeNotifier(ref, _ownerEmployee())),
          ],
          child: const MaterialApp(
            home: DesktopShell(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // In expanded/sized-up mode:
      expect(find.text('POS Terminal'), findsOneWidget);
      expect(find.text('Dashboard'), findsOneWidget);
      expect(find.text('Inventory'), findsOneWidget);
      expect(find.text('Invoices & Sales'), findsOneWidget);
      expect(find.text('F1'), findsOneWidget);
      expect(find.text('F2'), findsWidgets);
      expect(find.text('F3'), findsOneWidget);
    });

    testWidgets('2. Collapsing to icon-only rail hides text labels and shows icons with tooltips', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final container = ProviderContainer(
        overrides: [
          desktopSidebarCollapsedProvider.overrideWith((ref) => true),
          currentEmployeeProvider.overrideWith((ref) => _TestEmployeeNotifier(ref, _ownerEmployee())),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: DesktopShell(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // In icon-only mode:
      // Text labels should NOT be rendered in the sidebar
      expect(find.text('POS Terminal'), findsNothing);
      expect(find.text('Invoices & Sales'), findsNothing);

      // But icons must exist
      expect(find.byIcon(Icons.point_of_sale_rounded), findsWidgets);
      expect(find.byIcon(Icons.analytics_rounded), findsWidgets);
      expect(find.byIcon(Icons.inventory_2_rounded), findsWidgets);

      // Tooltips should be present for accessibility and user guidance
      expect(find.byType(Tooltip), findsWidgets);
    });

    testWidgets('3. Toggling sidebar state switches between icon-only and sized-up modes', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final container = ProviderContainer(
        overrides: [
          currentEmployeeProvider.overrideWith((ref) => _TestEmployeeNotifier(ref, _ownerEmployee())),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: DesktopShell(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Initially expanded
      expect(find.text('POS Terminal'), findsOneWidget);

      // Find and click the collapse button in the header
      final collapseBtn = find.byIcon(Icons.menu_open_rounded);
      expect(collapseBtn, findsWidgets);
      await tester.tap(collapseBtn.first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Now collapsed to icons only
      expect(container.read(desktopSidebarCollapsedProvider), isTrue);
      expect(find.text('POS Terminal'), findsNothing);

      // Click the expand button to size up again
      final expandBtn = find.byIcon(Icons.menu_rounded);
      expect(expandBtn, findsWidgets);
      await tester.tap(expandBtn.first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Now sized up again
      expect(container.read(desktopSidebarCollapsedProvider), isFalse);
      expect(find.text('POS Terminal'), findsOneWidget);
    });

    testWidgets('4. Navigation item selection switches active desktop view index', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final container = ProviderContainer(
        overrides: [
          currentEmployeeProvider.overrideWith((ref) => _TestEmployeeNotifier(ref, _ownerEmployee())),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: DesktopShell(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(container.read(desktopNavIndexProvider), 0);

      // Tap Inventory (F3) in sidebar
      await tester.tap(find.text('Inventory'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(container.read(desktopNavIndexProvider), 2);
    });

    testWidgets('5. Restricted cashier cannot bypass permissions via F2/F3/F10 shortcuts', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final container = ProviderContainer(
        overrides: [
          currentEmployeeProvider.overrideWith((ref) => _TestEmployeeNotifier(ref, _restrictedCashier())),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: DesktopShell(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Restricted nav items are hidden
      expect(find.text('Dashboard'), findsNothing);
      expect(find.text('Inventory'), findsNothing);

      // Pressing F2 (Dashboard), F3 (Inventory), F10 (Settings) must stay on POS (index 0)
      await tester.sendKeyEvent(LogicalKeyboardKey.f2);
      await tester.pump();
      expect(container.read(desktopNavIndexProvider), 0);

      await tester.sendKeyEvent(LogicalKeyboardKey.f3);
      await tester.pump();
      expect(container.read(desktopNavIndexProvider), 0);

      await tester.sendKeyEvent(LogicalKeyboardKey.f10);
      await tester.pump();
      expect(container.read(desktopNavIndexProvider), 0);

      // Pressing F4 (Invoices & Sales — allowed for cashiers) succeeds
      await tester.sendKeyEvent(LogicalKeyboardKey.f4);
      await tester.pump();
      expect(container.read(desktopNavIndexProvider), 3);
    });
  });
}
