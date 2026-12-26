import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Developer-only live preview override for seasonal themes.
/// `null` = Auto (by today's date), `RetailSeasonId.none` = Force off.
final seasonalThemeOverrideProvider = StateProvider<RetailSeasonId?>((ref) => null);

enum RetailSeasonId {
  none,
  christmas,
  newYear,
  avurudu,
  vesakPoson,
  deepavali,
}

class RetailSeasonTheme {
  final RetailSeasonId id;
  final String titleSi;
  final String titleEn;
  final String subtitleSi;
  final String subtitleEn;
  final String emoji;
  final Color primaryAccent;
  final Color secondaryAccent;
  final IconData icon;
  final String receiptGreetingSi;
  final String receiptGreetingEn;

  const RetailSeasonTheme({
    required this.id,
    required this.titleSi,
    required this.titleEn,
    required this.subtitleSi,
    required this.subtitleEn,
    required this.emoji,
    required this.primaryAccent,
    required this.secondaryAccent,
    required this.icon,
    this.receiptGreetingSi = '',
    this.receiptGreetingEn = '',
  });

  bool get isActive => id != RetailSeasonId.none;

  String receiptGreeting({required bool isSi}) =>
      isSi ? receiptGreetingSi : receiptGreetingEn;
}

/// Pure, 100% offline resolver for Sri Lankan peak retail/shopping seasons.
/// Zero Firestore reads, zero network calls — purely tasteful UI adaptation.
class SeasonalThemeService {
  SeasonalThemeService._();

  static const RetailSeasonTheme none = RetailSeasonTheme(
    id: RetailSeasonId.none,
    titleSi: '',
    titleEn: '',
    subtitleSi: '',
    subtitleEn: '',
    emoji: '',
    primaryAccent: Color(0xFF10B981),
    secondaryAccent: Color(0xFF059669),
    icon: Icons.storefront_rounded,
  );

  static const RetailSeasonTheme christmas = RetailSeasonTheme(
    id: RetailSeasonId.christmas,
    titleSi: 'සුබ නත්තලක්! නත්තල් වෙළඳ සමය',
    titleEn: 'Merry Christmas • Festive Season',
    subtitleSi: 'Gift packs & වසර අවසාන විශේෂ අලෙවිය සඳහා සූදානම්',
    subtitleEn: 'Ready for gift packs & year-end festive rush',
    emoji: '🎄',
    primaryAccent: Color(0xFFDC2626), // Warm festive crimson
    secondaryAccent: Color(0xFF15803D), // Pine green
    icon: Icons.park_rounded,
    receiptGreetingSi: 'සුබ නත්තලක් වේවා!',
    receiptGreetingEn: 'Merry Christmas!',
  );

  static const RetailSeasonTheme newYear = RetailSeasonTheme(
    id: RetailSeasonId.newYear,
    titleSi: 'සුබ නව වසරක් වේවා!',
    titleEn: 'Happy New Year • Clearance Season',
    subtitleSi: 'නව වසරේ අලෙවි ඉලක්ක ජය ගනිමු',
    subtitleEn: 'Fresh start & January shopping season',
    emoji: '✨',
    primaryAccent: Color(0xFFD97706), // Warm champagne gold
    secondaryAccent: Color(0xFF4F46E5), // Royal indigo
    icon: Icons.auto_awesome_rounded,
    receiptGreetingSi: 'සුබ නව වසරක් වේවා!',
    receiptGreetingEn: 'Happy New Year!',
  );

  static const RetailSeasonTheme avurudu = RetailSeasonTheme(
    id: RetailSeasonId.avurudu,
    titleSi: 'සුබ අලුත් අවුරුද්දක්! අවුරුදු සමය',
    titleEn: 'Avurudu Season • Sinhala & Tamil New Year',
    subtitleSi: 'උත්සව තොග සහ කඩිනම් බිල්පත් සඳහා සූදානම්',
    subtitleEn: 'Peak Avurudu retail rush mode active',
    emoji: '🌞',
    primaryAccent: Color(0xFFEA580C), // Erabadu warm orange
    secondaryAccent: Color(0xFFD97706), // Sun gold
    icon: Icons.wb_sunny_rounded,
    receiptGreetingSi: 'සුබ අලුත් අවුරුද්දක් වේවා!',
    receiptGreetingEn: 'Happy Sinhala & Tamil New Year!',
  );

  static const RetailSeasonTheme vesakPoson = RetailSeasonTheme(
    id: RetailSeasonId.vesakPoson,
    titleSi: 'වෙසක් / පොසොන් සමය',
    titleEn: 'Vesak & Poson Season',
    subtitleSi: 'ශාන්ත හා සුබ උත්සව සමයක් වේවා',
    subtitleEn: 'Calm festive lighting & lantern accents',
    emoji: '🪔',
    primaryAccent: Color(0xFFF59E0B), // Calm lantern amber
    secondaryAccent: Color(0xFFB45309), // Soft bronze
    icon: Icons.light_mode_rounded,
    receiptGreetingSi: 'සාමකාමී වෙසක් / පොසොන් සමයක් වේවා!',
    receiptGreetingEn: 'Peaceful Vesak & Poson Season!',
  );

  static const RetailSeasonTheme deepavali = RetailSeasonTheme(
    id: RetailSeasonId.deepavali,
    titleSi: 'සුබ දීපවාලි! උත්සව සමය',
    titleEn: 'Happy Deepavali • Festive Season',
    subtitleSi: 'රසකැවිලි, තෑගි සහ උත්සව භාණ්ඩ අලෙවි සමය',
    subtitleEn: 'Festival of lights retail season',
    emoji: '🪔',
    primaryAccent: Color(0xFF9333EA), // Royal violet
    secondaryAccent: Color(0xFFF59E0B), // Marigold gold
    icon: Icons.flare_rounded,
    receiptGreetingSi: 'සුබ දීපවාලි දිනයක් වේවා!',
    receiptGreetingEn: 'Happy Deepavali!',
  );

  static const List<RetailSeasonTheme> allSeasons = [
    christmas,
    newYear,
    avurudu,
    vesakPoson,
    deepavali,
  ];

  /// Returns the theme object for a specific [RetailSeasonId].
  static RetailSeasonTheme byId(RetailSeasonId id) {
    switch (id) {
      case RetailSeasonId.christmas:
        return christmas;
      case RetailSeasonId.newYear:
        return newYear;
      case RetailSeasonId.avurudu:
        return avurudu;
      case RetailSeasonId.vesakPoson:
        return vesakPoson;
      case RetailSeasonId.deepavali:
        return deepavali;
      case RetailSeasonId.none:
        return none;
    }
  }

  /// Resolves the active theme respecting an optional developer preview [override].
  static RetailSeasonTheme resolve({RetailSeasonId? override, DateTime? date}) {
    if (override != null) return byId(override);
    return resolveForDate(date);
  }

  /// Resolves the active Sri Lankan retail season for [date] (defaults to today).
  static RetailSeasonTheme resolveForDate([DateTime? date]) {
    final d = date ?? DateTime.now();
    final m = d.month;
    final day = d.day;

    // 1. Christmas & Year-End Shopping (Dec 1 – Dec 31)
    if (m == 12) return christmas;

    // 2. New Year Week (Jan 1 – Jan 7)
    if (m == 1 && day <= 7) return newYear;

    // 3. Sinhala & Tamil New Year / Avurudu (Apr 1 – Apr 20)
    if (m == 4 && day <= 20) return avurudu;

    // 4. Vesak / Poson Week (May 18 – May 31 or Jun 18 – Jun 30)
    if ((m == 5 && day >= 18) || (m == 6 && day >= 18)) return vesakPoson;

    // 5. Deepavali Retail Window (Oct 25 – Nov 10)
    if ((m == 10 && day >= 25) || (m == 11 && day <= 10)) return deepavali;

    return none;
  }
}
