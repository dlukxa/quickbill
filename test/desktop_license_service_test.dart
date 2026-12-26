import 'package:flutter_test/flutter_test.dart';
import 'package:quickbill/services/desktop_license_service.dart';

void main() {
  final baseNow = DateTime(2026, 12, 25, 12, 0);

  Map<String, dynamic> buildBlob({
    String status = 'trial',
    bool isTrial = true,
    bool? activatedOnline,
    required DateTime expiry,
    required DateTime lastVerified,
  }) =>
      {
        'machineId': 'ABCD1234EFGH5678',
        'shopUid': 'shop_test_01',
        'status': status,
        'isTrial': isTrial,
        if (activatedOnline != null) 'activatedOnline': activatedOnline,
        'expiryMs': expiry.millisecondsSinceEpoch,
        'lastVerifiedMs': lastVerified.millisecondsSinceEpoch,
        'maxSeenMs': lastVerified.millisecondsSinceEpoch,
      };

  group('DesktopLicenseService.evaluateStoredState', () {
    test('allows active 30-day free trial', () {
      final state = DesktopLicenseService.evaluateStoredState(
        stored: buildBlob(
          expiry: baseNow.add(const Duration(days: 30)),
          lastVerified: baseNow,
        ),
        machineId: 'ABCD1234EFGH5678',
        shopUid: 'shop_test_01',
        now: baseNow,
        clockRolledBack: false,
      );
      expect(state.status, DesktopLicenseStatus.trial);
      expect(state.isLocked, isFalse);
      expect(state.daysRemaining, 30);
    });

    test('warns when 5 or fewer days remain', () {
      final state = DesktopLicenseService.evaluateStoredState(
        stored: buildBlob(
          expiry: baseNow.add(const Duration(days: 4)),
          lastVerified: baseNow,
        ),
        machineId: 'ABCD1234EFGH5678',
        shopUid: 'shop_test_01',
        now: baseNow,
        clockRolledBack: false,
      );
      expect(state.status, DesktopLicenseStatus.expiringSoon);
      expect(state.isLocked, isFalse);
    });

    test('locks when 30-day trial expires', () {
      final state = DesktopLicenseService.evaluateStoredState(
        stored: buildBlob(
          expiry: baseNow.subtract(const Duration(minutes: 5)),
          lastVerified: baseNow.subtract(const Duration(days: 2)),
        ),
        machineId: 'ABCD1234EFGH5678',
        shopUid: 'shop_test_01',
        now: baseNow,
        clockRolledBack: false,
      );
      expect(state.status, DesktopLicenseStatus.expired);
      expect(state.isLocked, isTrue);
    });

    test('locks when offline grace period (14 days) is exceeded', () {
      final state = DesktopLicenseService.evaluateStoredState(
        stored: buildBlob(
          status: 'active',
          isTrial: false,
          expiry: baseNow.add(const Duration(days: 20)),
          lastVerified: baseNow.subtract(const Duration(days: 15)),
        ),
        machineId: 'ABCD1234EFGH5678',
        shopUid: 'shop_test_01',
        now: baseNow,
        clockRolledBack: false,
      );
      expect(state.status, DesktopLicenseStatus.expired);
      expect(state.isLocked, isTrue);
    });

    test('locks immediately when PC clock rollback is detected', () {
      final state = DesktopLicenseService.evaluateStoredState(
        stored: buildBlob(
          status: 'active',
          isTrial: false,
          expiry: baseNow.add(const Duration(days: 25)),
          lastVerified: baseNow,
        ),
        machineId: 'ABCD1234EFGH5678',
        shopUid: 'shop_test_01',
        now: baseNow,
        clockRolledBack: true,
      );
      expect(state.status, DesktopLicenseStatus.clockTampered);
      expect(state.isLocked, isTrue);
    });

    test('locks immediately when remotely suspended', () {
      final state = DesktopLicenseService.evaluateStoredState(
        stored: buildBlob(
          status: 'suspended',
          isTrial: false,
          expiry: baseNow.add(const Duration(days: 25)),
          lastVerified: baseNow,
        ),
        machineId: 'ABCD1234EFGH5678',
        shopUid: 'shop_test_01',
        now: baseNow,
        clockRolledBack: false,
      );
      expect(state.status, DesktopLicenseStatus.suspended);
      expect(state.isLocked, isTrue);
    });

    test('warns during 3-day offline grace for unregistered first install', () {
      final state = DesktopLicenseService.evaluateStoredState(
        stored: buildBlob(
          activatedOnline: false,
          expiry: baseNow.add(const Duration(days: 2)),
          lastVerified: baseNow.subtract(const Duration(days: 1)),
        ),
        machineId: 'ABCD1234EFGH5678',
        shopUid: 'local_pc_shop',
        now: baseNow,
        clockRolledBack: false,
      );
      expect(state.status, DesktopLicenseStatus.graceWarning);
      expect(state.isLocked, isFalse);
      expect(state.message, contains('2 days'));
    });

    test('locks unregistered offline install after 3-day grace ends', () {
      final state = DesktopLicenseService.evaluateStoredState(
        stored: buildBlob(
          activatedOnline: false,
          expiry: baseNow.add(const Duration(hours: 2)),
          lastVerified: baseNow.subtract(const Duration(days: 3)),
        ),
        machineId: 'ABCD1234EFGH5678',
        shopUid: 'local_pc_shop',
        now: baseNow,
        clockRolledBack: false,
      );
      expect(state.status, DesktopLicenseStatus.activationRequired);
      expect(state.isLocked, isTrue);
    });

    test('locks unregistered offline install when short expiry passes', () {
      final state = DesktopLicenseService.evaluateStoredState(
        stored: buildBlob(
          activatedOnline: false,
          expiry: baseNow.subtract(const Duration(minutes: 1)),
          lastVerified: baseNow.subtract(const Duration(hours: 12)),
        ),
        machineId: 'ABCD1234EFGH5678',
        shopUid: 'local_pc_shop',
        now: baseNow,
        clockRolledBack: false,
      );
      expect(state.status, DesktopLicenseStatus.activationRequired);
      expect(state.isLocked, isTrue);
    });

    test('computes deterministic offline activation signature', () {
      final s1 = DesktopLicenseService.computeActivationSignature(
        machineId: 'ABCD1234EFGH5678',
        yyyymmdd: '20270125',
        nonce: 'X9K2M1',
        secret: 'TEST_SECRET',
      );
      final s2 = DesktopLicenseService.computeActivationSignature(
        machineId: 'ABCD1234EFGH5678',
        yyyymmdd: '20270125',
        nonce: 'X9K2M1',
        secret: 'TEST_SECRET',
      );
      final s3 = DesktopLicenseService.computeActivationSignature(
        machineId: 'DIFFERENTMACHINE',
        yyyymmdd: '20270125',
        nonce: 'X9K2M1',
        secret: 'TEST_SECRET',
      );
      expect(s1.length, 8);
      expect(s1, s2);
      expect(s1, isNot(s3));
    });
  });
}
