import 'package:flutter_test/flutter_test.dart';
import 'package:quickbill/services/seasonal_theme_service.dart';

void main() {
  group('SeasonalThemeService', () {
    test('detects Christmas season throughout December', () {
      expect(SeasonalThemeService.resolveForDate(DateTime(2026, 12, 25)).id, RetailSeasonId.christmas);
      expect(SeasonalThemeService.resolveForDate(DateTime(2026, 12, 1)).id, RetailSeasonId.christmas);
    });

    test('detects New Year week Jan 1-7', () {
      expect(SeasonalThemeService.resolveForDate(DateTime(2027, 1, 1)).id, RetailSeasonId.newYear);
      expect(SeasonalThemeService.resolveForDate(DateTime(2027, 1, 7)).id, RetailSeasonId.newYear);
    });

    test('detects Avurudu retail season Apr 1-20', () {
      expect(SeasonalThemeService.resolveForDate(DateTime(2026, 4, 14)).id, RetailSeasonId.avurudu);
      expect(SeasonalThemeService.resolveForDate(DateTime(2026, 4, 21)).id, RetailSeasonId.none);
    });

    test('detects Vesak/Poson windows', () {
      expect(SeasonalThemeService.resolveForDate(DateTime(2026, 5, 25)).id, RetailSeasonId.vesakPoson);
      expect(SeasonalThemeService.resolveForDate(DateTime(2026, 6, 22)).id, RetailSeasonId.vesakPoson);
    });

    test('detects Deepavali window Oct 25 - Nov 10', () {
      expect(SeasonalThemeService.resolveForDate(DateTime(2026, 11, 2)).id, RetailSeasonId.deepavali);
    });

    test('returns none on regular non-seasonal days', () {
      final normal = SeasonalThemeService.resolveForDate(DateTime(2026, 8, 15));
      expect(normal.id, RetailSeasonId.none);
      expect(normal.isActive, isFalse);
    });
  });
}
