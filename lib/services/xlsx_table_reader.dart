import 'dart:convert';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:dio/dio.dart';
import 'package:xml/xml.dart';
import 'remote_config_service.dart';

/// Lightweight, 100% offline-capable tabular & invoice reader for:
/// - Excel workbooks (`.xlsx`) via standard OpenXML ZIP/XML parsing
/// - JSON invoice exports (`.json`, both flat row arrays and nested bill objects)
/// - PDF invoices (`.pdf`) via text-stream extraction or Gemini multimodal AI
/// - Invoice photos (`.png`, `.jpg`, `.jpeg`, `.webp`) via Gemini multimodal AI
class XlsxTableReader {
  XlsxTableReader._();

  static const List<String> canonicalSalesHeaders = [
    'Bill Number',
    'Date',
    'Product Name',
    'Barcode',
    'Qty',
    'Unit Price',
    'Line Total',
    'Cost Price',
    'Discount',
    'Payment Method',
    'Customer Name',
    'Customer Phone',
    'Notes',
  ];

  /// Reads the first non-empty worksheet of an `.xlsx` file into a 2D table.
  static List<List<dynamic>> readXlsxRows(Uint8List bytes) {
    final archive = ZipDecoder().decodeBytes(bytes);

    // 1. Parse shared strings table (xl/sharedStrings.xml) if present
    final sharedStrings = <String>[];
    final sharedStringsFile = _findEntry(archive, 'xl/sharedStrings.xml');
    if (sharedStringsFile != null) {
      final doc = XmlDocument.parse(
        utf8.decode(sharedStringsFile.content as List<int>, allowMalformed: true),
      );
      for (final si in doc.findAllElements('si')) {
        final buf = StringBuffer();
        for (final t in si.findAllElements('t')) {
          buf.write(t.innerText);
        }
        sharedStrings.add(buf.toString());
      }
    }

    // 2. Identify date-formatted cell style indices from xl/styles.xml
    final dateStyleIndices = <int>{};
    final stylesFile = _findEntry(archive, 'xl/styles.xml');
    if (stylesFile != null) {
      try {
        final stylesDoc = XmlDocument.parse(
          utf8.decode(stylesFile.content as List<int>, allowMalformed: true),
        );
        final customDateNumFmts = <int>{};
        for (final numFmt in stylesDoc.findAllElements('numFmt')) {
          final id = int.tryParse(numFmt.getAttribute('numFmtId') ?? '');
          final code = (numFmt.getAttribute('formatCode') ?? '').toLowerCase();
          if (id != null &&
              (code.contains('yy') || code.contains('dd') || code.contains('mm'))) {
            customDateNumFmts.add(id);
          }
        }
        final cellXfs = stylesDoc.findAllElements('cellXfs').firstOrNull;
        if (cellXfs != null) {
          int xfIdx = 0;
          for (final xf in cellXfs.findElements('xf')) {
            final numFmtId = int.tryParse(xf.getAttribute('numFmtId') ?? '') ?? 0;
            if ((numFmtId >= 14 && numFmtId <= 22) ||
                (numFmtId >= 45 && numFmtId <= 47) ||
                customDateNumFmts.contains(numFmtId)) {
              dateStyleIndices.add(xfIdx);
            }
            xfIdx++;
          }
        }
      } catch (_) {
        // Ignore style parsing quirks; fall back to raw cell values
      }
    }

    // 3. Locate worksheet XML (prefer xl/worksheets/sheet1.xml, else first worksheet)
    ArchiveFile? sheetFile = _findEntry(archive, 'xl/worksheets/sheet1.xml');
    if (sheetFile == null) {
      for (final f in archive.files) {
        final lower = f.name.toLowerCase();
        if (lower.startsWith('xl/worksheets/sheet') && lower.endsWith('.xml')) {
          sheetFile = f;
          break;
        }
      }
    }
    if (sheetFile == null) {
      throw const FormatException('No worksheet found inside the Excel (.xlsx) file.');
    }

    final sheetDoc = XmlDocument.parse(
      utf8.decode(sheetFile.content as List<int>, allowMalformed: true),
    );

    final rows = <List<dynamic>>[];
    int maxCols = 0;

    for (final rowEl in sheetDoc.findAllElements('row')) {
      final rowValues = <int, String>{};
      int fallbackCol = 0;

      for (final cell in rowEl.findElements('c')) {
        final ref = cell.getAttribute('r');
        final colIndex = ref != null ? _columnRefToIndex(ref) : fallbackCol;
        fallbackCol = colIndex + 1;

        final type = cell.getAttribute('t');
        final styleIdx = int.tryParse(cell.getAttribute('s') ?? '');
        String cellText = '';

        if (type == 's') {
          final vText = cell.getElement('v')?.innerText.trim() ?? '';
          final ssIdx = int.tryParse(vText);
          if (ssIdx != null && ssIdx >= 0 && ssIdx < sharedStrings.length) {
            cellText = sharedStrings[ssIdx];
          }
        } else if (type == 'inlineStr') {
          final buf = StringBuffer();
          for (final t in cell.findAllElements('t')) {
            buf.write(t.innerText);
          }
          cellText = buf.toString();
        } else if (type == 'b') {
          cellText = (cell.getElement('v')?.innerText.trim() == '1') ? 'true' : 'false';
        } else {
          final rawVal = cell.getElement('v')?.innerText.trim() ?? '';
          if (rawVal.isNotEmpty &&
              styleIdx != null &&
              dateStyleIndices.contains(styleIdx)) {
            final serial = double.tryParse(rawVal);
            if (serial != null && serial > 20000 && serial < 90000) {
              cellText = _excelSerialToIso(serial);
            } else {
              cellText = rawVal;
            }
          } else {
            cellText = rawVal;
          }
        }

        if (cellText.isNotEmpty) {
          rowValues[colIndex] = cellText;
          if (colIndex + 1 > maxCols) maxCols = colIndex + 1;
        }
      }

      if (rowValues.isNotEmpty) {
        final dense = List<dynamic>.filled(maxCols, '');
        rowValues.forEach((idx, val) {
          if (idx < dense.length) dense[idx] = val;
        });
        rows.add(dense);
      }
    }

    // Pad earlier rows to maxCols for clean tabular alignment
    for (var i = 0; i < rows.length; i++) {
      if (rows[i].length < maxCols) {
        rows[i] = [...rows[i], ...List<dynamic>.filled(maxCols - rows[i].length, '')];
      }
    }

    if (rows.isEmpty) {
      throw const FormatException('The selected Excel (.xlsx) sheet contains no data.');
    }
    return rows;
  }

  /// Parses JSON invoice files (either a flat list of row maps, or a list/object
  /// of nested bills with an `items` array) into tabular rows ready for Sales import.
  static List<List<dynamic>> readSalesJsonRows(Uint8List bytes) {
    final raw = utf8.decode(bytes, allowMalformed: true).trim();
    if (raw.isEmpty) {
      throw const FormatException('The selected JSON file is empty.');
    }

    final dynamic decoded = jsonDecode(raw);
    List<dynamic> records;
    if (decoded is List) {
      records = decoded;
    } else if (decoded is Map<String, dynamic>) {
      if (decoded['sales'] is List) {
        records = decoded['sales'] as List;
      } else if (decoded['invoices'] is List) {
        records = decoded['invoices'] as List;
      } else if (decoded['items'] is List) {
        records = [decoded];
      } else {
        records = [decoded];
      }
    } else {
      throw const FormatException('Unsupported JSON structure for invoices.');
    }

    final rows = <List<dynamic>>[List<dynamic>.from(canonicalSalesHeaders)];

    for (final entry in records) {
      if (entry is! Map) continue;
      final map = Map<String, dynamic>.from(entry);

      final billNo = _pickStr(map, ['billNumber', 'bill_number', 'invoiceNumber', 'invoice_no', 'billNo', 'id']);
      final date = _pickStr(map, ['date', 'createdAt', 'created_at', 'invoiceDate', 'timestamp']);
      final payMethod = _pickStr(map, ['paymentMethod', 'payment_method', 'payment', 'method']);
      final custName = _pickStr(map, ['customerName', 'customer_name', 'customer', 'client']);
      final custPhone = _pickStr(map, ['customerPhone', 'customer_phone', 'phone', 'mobile']);
      final notes = _pickStr(map, ['notes', 'note', 'remarks']);

      if (map['items'] is List && (map['items'] as List).isNotEmpty) {
        for (final itemRaw in (map['items'] as List)) {
          if (itemRaw is! Map) continue;
          final item = Map<String, dynamic>.from(itemRaw);
          rows.add([
            billNo,
            date,
            _pickStr(item, ['productName', 'product_name', 'name', 'item', 'description']),
            _pickStr(item, ['barcode', 'sku', 'code']),
            _pickStr(item, ['quantity', 'qty', 'count'], fallback: '1'),
            _pickStr(item, ['unitPrice', 'unit_price', 'price', 'rate']),
            _pickStr(item, ['total', 'lineTotal', 'line_total', 'amount']),
            _pickStr(item, ['costPrice', 'cost_price', 'cost']),
            _pickStr(item, ['discount', 'disc']),
            payMethod.isNotEmpty ? payMethod : 'Cash',
            custName,
            custPhone,
            notes,
          ]);
        }
      } else {
        rows.add([
          billNo,
          date,
          _pickStr(map, ['productName', 'product_name', 'name', 'item', 'description']),
          _pickStr(map, ['barcode', 'sku', 'code']),
          _pickStr(map, ['quantity', 'qty', 'count'], fallback: '1'),
          _pickStr(map, ['unitPrice', 'unit_price', 'price', 'rate']),
          _pickStr(map, ['total', 'lineTotal', 'line_total', 'amount']),
          _pickStr(map, ['costPrice', 'cost_price', 'cost']),
          _pickStr(map, ['discount', 'disc']),
          payMethod.isNotEmpty ? payMethod : 'Cash',
          custName,
          custPhone,
          notes,
        ]);
      }
    }

    if (rows.length <= 1) {
      throw const FormatException('No invoice items found inside the JSON file.');
    }
    return rows;
  }

  /// Extracts invoice rows from a PDF or image file.
  /// Uses Gemini multimodal AI when configured; falls back to offline PDF text
  /// extraction for text-based PDFs.
  static Future<List<List<dynamic>>> readInvoiceDocumentRows({
    required Uint8List bytes,
    required String fileName,
  }) async {
    final ext = fileName.split('.').last.toLowerCase();
    final apiKey = RemoteConfigService.instance.geminiApiKey;

    if (apiKey.isNotEmpty) {
      final mimeType = switch (ext) {
        'pdf' => 'application/pdf',
        'png' => 'image/png',
        'webp' => 'image/webp',
        _ => 'image/jpeg',
      };
      final aiRows = await _extractWithGemini(
        bytes: bytes,
        mimeType: mimeType,
        apiKey: apiKey,
      );
      if (aiRows != null && aiRows.length > 1) {
        return aiRows;
      }
    }

    if (ext == 'pdf') {
      final text = extractPlainTextFromPdf(bytes);
      final parsedRows = parseInvoiceTextToRows(text, fallbackBillName: fileName);
      if (parsedRows.length > 1) {
        return parsedRows;
      }
      throw const FormatException(
        'Could not automatically read table lines from this PDF. '
        'If this is a scanned image PDF, export it as Excel (.xlsx) or CSV (.csv) for 100% accurate import.',
      );
    }

    throw const FormatException(
      'Image invoice scanning requires Cloud AI configuration. '
      'On Windows offline mode, please upload Excel (.xlsx), CSV (.csv), or JSON (.json) invoices.',
    );
  }

  /// Lightweight offline PDF text-stream extractor (handles uncompressed and
  /// FlateDecode PDF content streams).
  static String extractPlainTextFromPdf(Uint8List bytes) {
    final latin = latin1.decode(bytes, allowInvalid: true);
    final buffer = StringBuffer();

    void collectTextOperators(String streamText) {
      // Match literal strings inside (...) followed by Tj or inside [...] TJ
      final tjMatches = RegExp(r'\(([^()\\]*(?:\\.[^()\\]*)*)\)\s*Tj').allMatches(streamText);
      for (final m in tjMatches) {
        final decoded = _unescapePdfString(m.group(1) ?? '');
        if (decoded.trim().isNotEmpty) buffer.writeln(decoded);
      }
      final tjArrayMatches = RegExp(r'\[(.*?)\]\s*TJ', dotAll: true).allMatches(streamText);
      for (final arr in tjArrayMatches) {
        final inner = arr.group(1) ?? '';
        final lineBuf = StringBuffer();
        for (final part in RegExp(r'\(([^()\\]*(?:\\.[^()\\]*)*)\)').allMatches(inner)) {
          lineBuf.write(_unescapePdfString(part.group(1) ?? ''));
        }
        final line = lineBuf.toString().trim();
        if (line.isNotEmpty) buffer.writeln(line);
      }
    }

    // Extract raw streams and attempt zlib decompression when compressed
    final streamRegex = RegExp(r'stream\r?\n(.*?)\r?\nendstream', dotAll: true);
    for (final match in streamRegex.allMatches(latin)) {
      final rawStream = match.group(1);
      if (rawStream == null || rawStream.isEmpty) continue;
      final streamBytes = latin1.encode(rawStream);
      try {
        final inflated = const ZLibDecoder().decodeBytes(streamBytes);
        collectTextOperators(utf8.decode(inflated, allowMalformed: true));
      } catch (_) {
        collectTextOperators(rawStream);
      }
    }

    return buffer.toString();
  }

  /// Heuristic parser turning extracted invoice plain text into canonical Sales rows.
  static List<List<dynamic>> parseInvoiceTextToRows(
    String text, {
    String fallbackBillName = '',
  }) {
    final rows = <List<dynamic>>[List<dynamic>.from(canonicalSalesHeaders)];
    if (text.trim().isEmpty) return rows;

    final lines = text
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();

    String billNo = '';
    String dateStr = '';
    String paymentMethod = 'Cash';
    String customerName = '';

    for (final line in lines) {
      if (billNo.isEmpty) {
        final m = RegExp(r'(?:bill|invoice|inv|receipt)\s*(?:no\.?|#|:)?\s*([A-Za-z0-9\-/]{3,})',
                caseSensitive: false)
            .firstMatch(line);
        if (m != null) billNo = m.group(1)!.trim();
      }
      if (dateStr.isEmpty) {
        final m = RegExp(r'(\d{4}[-/]\d{1,2}[-/]\d{1,2}|\d{1,2}[-/]\d{1,2}[-/]\d{2,4})')
            .firstMatch(line);
        if (m != null) dateStr = m.group(1)!;
      }
      if (customerName.isEmpty) {
        final m = RegExp(r'(?:customer|bill to|client)\s*[:\-]\s*(.+)',
                caseSensitive: false)
            .firstMatch(line);
        if (m != null) customerName = m.group(1)!.trim();
      }
      if (RegExp(r'\b(card|visa|master)\b', caseSensitive: false).hasMatch(line)) {
        paymentMethod = 'Card';
      } else if (RegExp(r'\b(credit|due)\b', caseSensitive: false).hasMatch(line)) {
        paymentMethod = 'Credit';
      }
    }

    if (billNo.isEmpty) {
      billNo = fallbackBillName
          .replaceAll(RegExp(r'\.[^.]+$'), '')
          .replaceAll(RegExp(r'[^A-Za-z0-9\-_]'), '')
          .trim();
    }

    // Match typical invoice lines: "<Item Name> <qty> <unitPrice> <lineTotal>"
    final itemLinePattern = RegExp(
      r'^(.+?)\s+(\d+(?:\.\d+)?)\s+(?:Rs\.?\s*)?([\d,]+(?:\.\d{1,2})?)\s+(?:Rs\.?\s*)?([\d,]+(?:\.\d{1,2})?)$',
      caseSensitive: false,
    );
    final skipHeaders = RegExp(
      r'^(sub\s*total|grand\s*total|total|discount|vat|tax|change|cash\s*paid|balance|item|product|description)',
      caseSensitive: false,
    );

    for (final line in lines) {
      if (skipHeaders.hasMatch(line)) continue;
      final m = itemLinePattern.firstMatch(line);
      if (m != null) {
        final name = m.group(1)!.trim();
        if (name.length < 2) continue;
        rows.add([
          billNo,
          dateStr,
          name,
          '',
          m.group(2)!,
          m.group(3)!.replaceAll(',', ''),
          m.group(4)!.replaceAll(',', ''),
          '',
          '0',
          paymentMethod,
          customerName,
          '',
          'Imported from PDF',
        ]);
      }
    }

    return rows;
  }

  static Future<List<List<dynamic>>?> _extractWithGemini({
    required Uint8List bytes,
    required String mimeType,
    required String apiKey,
  }) async {
    try {
      final dio = Dio(BaseOptions(
        connectTimeout: const Duration(seconds: 20),
        receiveTimeout: const Duration(seconds: 40),
      ));
      final b64 = base64Encode(bytes);
      final response = await dio.post(
        'https://generativelanguage.googleapis.com/v1beta/models/gemini-2.0-flash:generateContent?key=$apiKey',
        data: {
          'contents': [
            {
              'parts': [
                {
                  'text': 'Extract all sales invoice line items from this document as a strict JSON array of objects with keys: '
                      'billNumber, date (YYYY-MM-DD), productName, barcode, quantity, unitPrice, lineTotal, discount, paymentMethod (Cash/Card/Credit), customerName, customerPhone. '
                      'Return ONLY valid JSON array, no markdown.'
                },
                {
                  'inline_data': {
                    'mime_type': mimeType,
                    'data': b64,
                  }
                }
              ]
            }
          ],
          'generationConfig': {'temperature': 0.1}
        },
      );

      final text = response.data['candidates']?[0]?['content']?['parts']?[0]?['text'] as String?;
      if (text == null || text.trim().isEmpty) return null;
      final cleaned = text
          .replaceAll(RegExp(r'^```json\s*', multiLine: true), '')
          .replaceAll(RegExp(r'^```\s*', multiLine: true), '')
          .trim();
      return readSalesJsonRows(Uint8List.fromList(utf8.encode(cleaned)));
    } catch (_) {
      return null;
    }
  }

  static ArchiveFile? _findEntry(Archive archive, String path) {
    final target = path.toLowerCase();
    for (final f in archive.files) {
      if (f.name.toLowerCase() == target) return f;
    }
    return null;
  }

  static int _columnRefToIndex(String cellRef) {
    int col = 0;
    for (var i = 0; i < cellRef.length; i++) {
      final code = cellRef.codeUnitAt(i);
      if (code >= 65 && code <= 90) {
        col = col * 26 + (code - 64);
      } else if (code >= 97 && code <= 122) {
        col = col * 26 + (code - 96);
      } else {
        break;
      }
    }
    return col > 0 ? col - 1 : 0;
  }

  static String _excelSerialToIso(double serial) {
    // Excel epoch starts 1899-12-30 (accounting for Excel's 1900 leap-year bug)
    final days = serial.floor();
    final fractionalDay = serial - days;
    final seconds = (fractionalDay * 86400).round();
    final dt = DateTime(1899, 12, 30).add(Duration(days: days, seconds: seconds));
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    if (seconds > 0) {
      final hh = dt.hour.toString().padLeft(2, '0');
      final mm = dt.minute.toString().padLeft(2, '0');
      return '$y-$m-$d $hh:$mm';
    }
    return '$y-$m-$d';
  }

  static String _pickStr(
    Map<String, dynamic> map,
    List<String> keys, {
    String fallback = '',
  }) {
    for (final k in keys) {
      if (map.containsKey(k) && map[k] != null) {
        final s = map[k].toString().trim();
        if (s.isNotEmpty) return s;
      }
    }
    return fallback;
  }

  static String _unescapePdfString(String s) {
    return s
        .replaceAll(r'\n', '\n')
        .replaceAll(r'\r', '')
        .replaceAll(r'\t', ' ')
        .replaceAll(r'\(', '(')
        .replaceAll(r'\)', ')')
        .replaceAll(r'\\', r'\');
  }
}
