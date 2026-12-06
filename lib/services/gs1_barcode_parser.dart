/// Parsed result from a GS1-128 / GS1 DataMatrix barcode.
class Gs1ParseResult {
  final String raw;
  final String? gtin; // AI (01)
  final String? batchNumber; // AI (10)
  final DateTime? productionDate; // AI (11)
  final DateTime? expiryDate; // AI (17)

  const Gs1ParseResult({
    required this.raw,
    this.gtin,
    this.batchNumber,
    this.productionDate,
    this.expiryDate,
  });

  bool get isGs1 => gtin != null || batchNumber != null || expiryDate != null || productionDate != null;
}

/// Safe parser for GS1-128 / GS1 DataMatrix barcodes.
/// Supports parenthesized format e.g. `(01)04790001234567(10)B001(17)270115`
/// and FNC1 (`\x1d`) separated raw AI format.
/// Returns `null` for ordinary EAN-13 / UPC-A / Code-128 barcodes.
class Gs1BarcodeParser {
  Gs1BarcodeParser._();

  static final RegExp _parenPattern = RegExp(r'\((\d{2,4})\)([^\(]+)');

  static final RegExp _symbologyPrefix = RegExp(r'^\](C1|d2|Q3|e0)');

  static Gs1ParseResult? parse(String raw) {
    var trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    trimmed = trimmed.replaceFirst(_symbologyPrefix, '');

    // 1. Parenthesized GS1 format: (01)...(10)...(17)...
    if (trimmed.startsWith('(')) {
      final matches = _parenPattern.allMatches(trimmed).toList();
      if (matches.isEmpty) return null;

      String? gtin;
      String? batch;
      DateTime? prodDate;
      DateTime? expDate;

      for (final m in matches) {
        final ai = m.group(1)!;
        final val = m.group(2)!.trim();
        switch (ai) {
          case '01':
            gtin = val;
            break;
          case '10':
            batch = val;
            break;
          case '11':
            prodDate = _parseGs1Date(val);
            break;
          case '17':
            expDate = _parseGs1Date(val);
            break;
        }
      }

      if (gtin == null && batch == null && prodDate == null && expDate == null) {
        return null;
      }
      return Gs1ParseResult(
        raw: trimmed,
        gtin: gtin,
        batchNumber: batch,
        productionDate: prodDate,
        expiryDate: expDate,
      );
    }

    // 2. Raw FNC1 / unparenthesized GS1-128 starting with 01 + 14-digit GTIN
    // Must be > 16 chars so ordinary 13/14-digit EAN/GTIN is never misparsed.
    if (trimmed.length > 16 && trimmed.startsWith('01') && RegExp(r'^01\d{14}').hasMatch(trimmed)) {
      final gtin = trimmed.substring(2, 16);
      var rest = trimmed.substring(16);
      String? batch;
      DateTime? prodDate;
      DateTime? expDate;

      while (rest.isNotEmpty) {
        if (rest.startsWith('\x1d')) {
          rest = rest.substring(1);
          continue;
        }
        if (rest.startsWith('17') && rest.length >= 8) {
          expDate = _parseGs1Date(rest.substring(2, 8));
          rest = rest.substring(8);
        } else if (rest.startsWith('11') && rest.length >= 8) {
          prodDate = _parseGs1Date(rest.substring(2, 8));
          rest = rest.substring(8);
        } else if (rest.startsWith('10')) {
          final sepIdx = rest.indexOf('\x1d', 2);
          if (sepIdx == -1) {
            batch = rest.substring(2).trim();
            rest = '';
          } else {
            batch = rest.substring(2, sepIdx).trim();
            rest = rest.substring(sepIdx + 1);
          }
        } else {
          break;
        }
      }

      return Gs1ParseResult(
        raw: trimmed,
        gtin: gtin,
        batchNumber: (batch != null && batch.isNotEmpty) ? batch : null,
        productionDate: prodDate,
        expiryDate: expDate,
      );
    }

    return null;
  }

  static DateTime? _parseGs1Date(String yymmdd) {
    if (yymmdd.length != 6 || int.tryParse(yymmdd) == null) return null;
    final yy = int.parse(yymmdd.substring(0, 2));
    final mm = int.parse(yymmdd.substring(2, 4));
    final dd = int.parse(yymmdd.substring(4, 6));
    if (mm < 1 || mm > 12 || dd < 1 || dd > 31) return null;
    return DateTime(2000 + yy, mm, dd);
  }
}
