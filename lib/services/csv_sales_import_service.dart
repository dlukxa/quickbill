import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:csv/csv.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import '../models/csv_import_model.dart';
import '../models/product.dart';
import '../models/sale.dart';
import '../models/sales_csv_import_model.dart';
import 'database_service.dart';
import 'xlsx_table_reader.dart';

/// Service handling Sales / Invoices CSV parsing, multi-row bill grouping,
/// product matching, duplicate checks, and transactional SQLite import.
class CsvSalesImportService {
  CsvSalesImportService._();
  static final CsvSalesImportService instance = CsvSalesImportService._();

  /// Parses raw CSV bytes and evaluates every row against existing products
  /// and existing `sales.bill_number` entries in the database.
  Future<SalesCsvPreviewData> parseAndValidateCsv({
    required Uint8List bytes,
    Map<int, SalesCsvColumnType>? overrideMapping,
    int branchId = 1,
  }) {
    return parseAndValidateFile(
      bytes: bytes,
      fileName: 'sales.csv',
      overrideMapping: overrideMapping,
      branchId: branchId,
    );
  }

  /// Parses Sales / Invoice files in Excel (`.xlsx`), CSV/TSV/TXT, JSON (`.json`),
  /// PDF (`.pdf`), or invoice image formats and evaluates every row against
  /// existing products and `sales.bill_number` entries.
  Future<SalesCsvPreviewData> parseAndValidateFile({
    required Uint8List bytes,
    required String fileName,
    Map<int, SalesCsvColumnType>? overrideMapping,
    int branchId = 1,
  }) async {
    final ext = fileName.contains('.')
        ? fileName.split('.').last.toLowerCase()
        : 'csv';

    late final List<List<dynamic>> allRawRows;
    String detectedDelimiter = ',';

    if (ext == 'xlsx') {
      allRawRows = XlsxTableReader.readXlsxRows(bytes);
      detectedDelimiter = 'xlsx';
    } else if (ext == 'json') {
      allRawRows = XlsxTableReader.readSalesJsonRows(bytes);
      detectedDelimiter = 'json';
    } else if (ext == 'pdf' ||
        ext == 'png' ||
        ext == 'jpg' ||
        ext == 'jpeg' ||
        ext == 'webp') {
      allRawRows = await XlsxTableReader.readInvoiceDocumentRows(
        bytes: bytes,
        fileName: fileName,
      );
      detectedDelimiter = ext;
    } else {
      String rawContent = utf8.decode(bytes, allowMalformed: true);
      if (rawContent.startsWith('\uFEFF')) {
        rawContent = rawContent.substring(1);
      }

      final normalizedContent =
          rawContent.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
      detectedDelimiter = _detectDelimiter(normalizedContent);

      allRawRows = CsvToListConverter(
        fieldDelimiter: detectedDelimiter,
        eol: '\n',
        shouldParseNumbers: false,
      ).convert(normalizedContent);
    }

    if (allRawRows.isEmpty) {
      throw const FormatException('The selected file is empty.');
    }

    final headers = allRawRows.first
        .map((e) => e.toString().trim())
        .toList();

    final columnMapping = overrideMapping ??
        _autoDetectColumnMapping(
          headers: headers,
          firstDataRow: allRawRows.length > 1 ? allRawRows[1] : null,
        );

    final existingProducts =
        await DatabaseService.instance.getAllProducts(branchId);
    final Map<String, Product> existingByBarcode = {};
    final Map<String, Product> existingByName = {};

    for (final p in existingProducts) {
      if (p.baseBarcode != null && p.baseBarcode!.trim().isNotEmpty) {
        existingByBarcode[p.baseBarcode!.trim().toLowerCase()] = p;
      }
      existingByName[p.name.trim().toLowerCase()] = p;
      if (p.nameSinhala != null && p.nameSinhala!.trim().isNotEmpty) {
        existingByName[p.nameSinhala!.trim().toLowerCase()] = p;
      }
      if (p.nameEnglish != null && p.nameEnglish!.trim().isNotEmpty) {
        existingByName[p.nameEnglish!.trim().toLowerCase()] = p;
      }
    }

    final db = await DatabaseService.instance.database;
    final billRows = await db.query('sales', columns: ['bill_number']);
    final Set<String> existingBillNumbers = billRows
        .map((r) => (r['bill_number'] as String?)?.trim().toLowerCase() ?? '')
        .where((b) => b.isNotEmpty)
        .toSet();

    final List<SalesCsvParsedRow> parsedRows = [];
    int validCount = 0;
    int warningCount = 0;
    int errorCount = 0;
    int matchedProductsCount = 0;
    int unmatchedProductsCount = 0;

    for (var i = 1; i < allRawRows.length; i++) {
      final rawRow = allRawRows[i];
      if (rawRow.isEmpty ||
          (rawRow.length == 1 && rawRow.first.toString().trim().isEmpty)) {
        continue;
      }

      final errorMessages = <String>[];
      final warningMessages = <String>[];

      String billNumber = '';
      DateTime? date;
      String? dateRaw;
      String productName = '';
      String? barcode;
      double? quantity;
      double? unitPrice;
      double? lineTotal;
      double? costPrice;
      double discount = 0.0;
      String paymentMethod = 'cash';
      String? customerName;
      String? customerPhone;
      String? notes;

      for (var colIdx = 0; colIdx < rawRow.length; colIdx++) {
        final colType = columnMapping[colIdx] ?? SalesCsvColumnType.ignore;
        final rawVal = rawRow[colIdx]?.toString().trim() ?? '';
        if (rawVal.isEmpty) continue;

        switch (colType) {
          case SalesCsvColumnType.billNumber:
            billNumber = rawVal;
            break;
          case SalesCsvColumnType.date:
            dateRaw = rawVal;
            date = _parseDateTime(rawVal);
            break;
          case SalesCsvColumnType.productName:
            productName = rawVal;
            break;
          case SalesCsvColumnType.barcode:
            barcode = rawVal;
            break;
          case SalesCsvColumnType.quantity:
            quantity = _cleanAndParseDouble(rawVal);
            break;
          case SalesCsvColumnType.unitPrice:
            unitPrice = _cleanAndParseDouble(rawVal);
            break;
          case SalesCsvColumnType.lineTotal:
            lineTotal = _cleanAndParseDouble(rawVal);
            break;
          case SalesCsvColumnType.costPrice:
            costPrice = _cleanAndParseDouble(rawVal);
            break;
          case SalesCsvColumnType.discount:
            discount = (_cleanAndParseDouble(rawVal) ?? 0.0).abs();
            break;
          case SalesCsvColumnType.paymentMethod:
            paymentMethod = normalizePaymentMethod(rawVal);
            break;
          case SalesCsvColumnType.customerName:
            customerName = rawVal;
            break;
          case SalesCsvColumnType.customerPhone:
            customerPhone = rawVal;
            break;
          case SalesCsvColumnType.notes:
            notes = rawVal;
            break;
          case SalesCsvColumnType.ignore:
            break;
        }
      }

      // Match product in inventory by barcode or name
      Product? matchedProduct;
      if (barcode != null && barcode.isNotEmpty) {
        matchedProduct = existingByBarcode[barcode.toLowerCase()];
      }
      if (matchedProduct == null && productName.isNotEmpty) {
        matchedProduct = existingByName[productName.toLowerCase()];
      }

      if (productName.isEmpty && matchedProduct != null) {
        productName = matchedProduct.name;
      }

      if (productName.isEmpty) {
        errorMessages.add('Missing Item / Product Name');
      }

      final double resolvedQty = quantity ?? 1.0;
      if (resolvedQty <= 0) {
        errorMessages.add('Quantity must be greater than 0');
      }

      // Derive unitPrice and lineTotal flexibly
      double resolvedUnitPrice = unitPrice ?? 0.0;
      double resolvedLineTotal = lineTotal ?? 0.0;

      if (unitPrice == null && lineTotal == null) {
        if (matchedProduct != null && matchedProduct.price > 0) {
          resolvedUnitPrice = matchedProduct.price;
          resolvedLineTotal =
              (resolvedUnitPrice * resolvedQty - discount).clamp(0.0, double.infinity);
          warningMessages.add('Price filled from inventory item');
        } else {
          errorMessages.add('Missing Unit Price or Line Total');
        }
      } else if (lineTotal == null && unitPrice != null) {
        resolvedUnitPrice = unitPrice;
        resolvedLineTotal =
            (unitPrice * resolvedQty - discount).clamp(0.0, double.infinity);
      } else if (unitPrice == null && lineTotal != null) {
        resolvedLineTotal = lineTotal;
        resolvedUnitPrice =
            resolvedQty > 0 ? (lineTotal + discount) / resolvedQty : lineTotal;
      } else {
        resolvedUnitPrice = unitPrice!;
        resolvedLineTotal = lineTotal!;
      }

      if (resolvedLineTotal < 0 || resolvedUnitPrice < 0) {
        errorMessages.add('Price / Total cannot be negative');
      }

      if (dateRaw != null && date == null) {
        warningMessages.add('Unrecognized date "$dateRaw" (used today)');
      }

      final DateTime resolvedDate = date ?? DateTime.now();

      if (billNumber.isEmpty) {
        final dateTag =
            '${resolvedDate.year}${resolvedDate.month.toString().padLeft(2, '0')}${resolvedDate.day.toString().padLeft(2, '0')}';
        billNumber = 'CSV-$dateTag-${i.toString().padLeft(4, '0')}';
      }

      if (existingBillNumbers.contains(billNumber.trim().toLowerCase())) {
        warningMessages.add('Bill "$billNumber" already exists in POS');
      }

      if (errorMessages.isEmpty) {
        if (matchedProduct != null) {
          matchedProductsCount++;
        } else {
          unmatchedProductsCount++;
          warningMessages.add('Item not in catalog (saved as historical entry)');
        }
      }

      final double resolvedCost =
          (costPrice != null && costPrice > 0)
              ? costPrice
              : (matchedProduct?.costPrice ?? 0.0);

      final CsvRowValidationStatus status;
      if (errorMessages.isNotEmpty) {
        status = CsvRowValidationStatus.error;
        errorCount++;
      } else if (warningMessages.isNotEmpty) {
        status = CsvRowValidationStatus.warning;
        warningCount++;
      } else {
        status = CsvRowValidationStatus.valid;
        validCount++;
      }

      parsedRows.add(
        SalesCsvParsedRow(
          rowIndex: i + 1,
          rawValues: rawRow,
          billNumber: billNumber.trim(),
          date: resolvedDate,
          productName: productName,
          barcode: barcode,
          quantity: resolvedQty,
          unitPrice: resolvedUnitPrice,
          lineTotal: resolvedLineTotal,
          costPrice: resolvedCost,
          discount: discount,
          paymentMethod: paymentMethod,
          customerName: customerName,
          customerPhone: customerPhone,
          notes: notes,
          matchedProduct: matchedProduct,
          status: status,
          errorMessages: errorMessages,
          warningMessages: warningMessages,
        ),
      );
    }

    // Group valid/warning rows into bills by normalized Bill Number
    final Map<String, List<SalesCsvParsedRow>> groupedMap = {};
    for (final row in parsedRows) {
      if (row.hasError) continue;
      groupedMap.putIfAbsent(row.billNumber, () => []).add(row);
    }

    final List<SalesCsvBillGroup> billGroups = [];
    int duplicateBillCount = 0;
    double totalRevenue = 0.0;

    groupedMap.forEach((billNo, rows) {
      final first = rows.first;
      final double billTotal =
          rows.fold(0.0, (sum, r) => sum + r.lineTotal);
      final double billDiscount =
          rows.fold(0.0, (sum, r) => sum + r.discount);
      final String? custName = rows
          .map((r) => r.customerName)
          .firstWhere((v) => v != null && v.isNotEmpty, orElse: () => null);
      final String? custPhone = rows
          .map((r) => r.customerPhone)
          .firstWhere((v) => v != null && v.isNotEmpty, orElse: () => null);
      final String? billNotes = rows
          .map((r) => r.notes)
          .firstWhere((v) => v != null && v.isNotEmpty, orElse: () => null);

      final bool isDup =
          existingBillNumbers.contains(billNo.trim().toLowerCase());
      if (isDup) duplicateBillCount++;
      totalRevenue += billTotal;

      final sale = Sale(
        branchId: branchId,
        billNumber: billNo,
        total: billTotal,
        discount: billDiscount,
        itemsCount: rows.length,
        paymentMethod: first.paymentMethod,
        customerName: custName,
        customerPhone: custPhone,
        notes: billNotes ?? 'Imported via Sales CSV',
        cashierName: 'CSV Import',
        createdAt: first.date,
      );

      billGroups.add(
        SalesCsvBillGroup(
          billNumber: billNo,
          sale: sale,
          rows: rows,
          isDuplicateInDb: isDup,
        ),
      );
    });

    final sampleRows = allRawRows.skip(1).take(5).toList();

    return SalesCsvPreviewData(
      headers: headers,
      sampleRows: sampleRows,
      columnMapping: columnMapping,
      parsedRows: parsedRows,
      billGroups: billGroups,
      totalRows: parsedRows.length,
      totalBills: billGroups.length,
      validCount: validCount,
      warningCount: warningCount,
      errorCount: errorCount,
      duplicateBillCount: duplicateBillCount,
      matchedProductsCount: matchedProductsCount,
      unmatchedProductsCount: unmatchedProductsCount,
      totalRevenue: totalRevenue,
      detectedDelimiter: detectedDelimiter,
    );
  }

  /// Executes transactional batch import of grouped bills.
  Future<SalesCsvImportSummary> executeBatchImport({
    required SalesCsvPreviewData previewData,
    required SalesImportConflictStrategy conflictStrategy,
    bool deductStock = false,
    int branchId = 1,
    void Function(CsvImportProgress progress)? onProgress,
  }) async {
    final stopwatch = Stopwatch()..start();
    final bills = previewData.billGroups;

    int totalBillsProcessed = 0;
    int billsImported = 0;
    int itemsImported = 0;
    int billsSkipped = 0;
    int unmatchedItems = 0;
    int failed = 0;
    final List<String> errorMessages = [];

    const int batchSize = 25;
    final bool skipDuplicates =
        conflictStrategy == SalesImportConflictStrategy.skipExisting;

    for (var i = 0; i < bills.length; i += batchSize) {
      final end = (i + batchSize < bills.length) ? i + batchSize : bills.length;
      final chunk = bills.sublist(i, end);

      final payload = chunk
          .map((group) => {
                'sale': group.sale,
                'items': group.rows
                    .map((row) => {
                          'item': row.toSaleItem(),
                          'barcode': row.barcode,
                        })
                    .toList(),
              })
          .toList();

      final result = await DatabaseService.instance.importSalesCsvBatch(
        bills: payload,
        branchId: branchId,
        skipDuplicateBillNumbers: skipDuplicates,
        deductStock: deductStock,
      );

      billsImported += (result['importedBills'] as int?) ?? 0;
      itemsImported += (result['importedItems'] as int?) ?? 0;
      billsSkipped += (result['skippedBills'] as int?) ?? 0;
      unmatchedItems += (result['unmatchedProducts'] as int?) ?? 0;
      failed += (result['failedBills'] as int?) ?? 0;

      final chunkErrors = result['errors'] as List<dynamic>? ?? const [];
      for (final err in chunkErrors) {
        if (errorMessages.length < 15) {
          errorMessages.add(err.toString());
        }
      }

      totalBillsProcessed += chunk.length;
      onProgress?.call(
        CsvImportProgress(
          total: bills.length,
          processed: totalBillsProcessed,
          currentName: chunk.last.billNumber,
          progress: bills.isEmpty ? 1.0 : totalBillsProcessed / bills.length,
        ),
      );

      await Future.delayed(const Duration(milliseconds: 10));
    }

    stopwatch.stop();
    return SalesCsvImportSummary(
      totalBillsProcessed: totalBillsProcessed,
      billsImported: billsImported,
      itemsImported: itemsImported,
      billsSkipped: billsSkipped,
      unmatchedItems: unmatchedItems,
      failed: failed,
      errorMessages: errorMessages,
      duration: stopwatch.elapsed,
    );
  }

  /// Generates a shopkeeper-friendly sample Sales CSV template with UTF-8 BOM.
  Future<void> generateAndDownloadSampleCsv() async {
    final rows = [
      [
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
      ],
      [
        'INV-2026-001',
        '2026-03-10 10:15',
        'Sunlight Soap 115g',
        '4792024001012',
        '2',
        '140.00',
        '280.00',
        '112.00',
        '0',
        'Cash',
        'Kamal Perera',
        '0771234567',
        'Same bill number groups items together',
      ],
      [
        'INV-2026-001',
        '2026-03-10 10:15',
        'Samba Rice 1kg',
        '4796001234567',
        '3',
        '250.00',
        '740.00',
        '215.00',
        '10',
        'Cash',
        'Kamal Perera',
        '0771234567',
        '',
      ],
      [
        'INV-2026-002',
        '2026-03-11 16:40',
        'Anchor Milk Powder 400g',
        '',
        '1',
        '1150.00',
        '1150.00',
        '980.00',
        '0',
        'Card',
        '',
        '',
        'Historical bill import',
      ],
    ];

    final csvString = const ListToCsvConverter().convert(rows);
    final List<int> bytesWithBom = [
      0xEF,
      0xBB,
      0xBF,
      ...utf8.encode(csvString),
    ];

    try {
      final selectedPath = await FilePicker.platform.saveFile(
        dialogTitle: 'Save Sample Sales CSV Template',
        fileName: 'quickbill_sales_sample_template.csv',
        type: FileType.custom,
        allowedExtensions: ['csv'],
        bytes: Uint8List.fromList(bytesWithBom),
      );

      if (selectedPath != null) {
        final file = File(selectedPath);
        await file.writeAsBytes(bytesWithBom);
        return;
      }
    } catch (_) {
      final directory = await getTemporaryDirectory();
      final file =
          File('${directory.path}/quickbill_sales_sample_template.csv');
      await file.writeAsBytes(bytesWithBom);

      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path)],
          subject: 'QuickBill Sales Sample CSV Template',
        ),
      );
    }
  }

  /// Normalizes payment methods into `'cash'`, `'card'`, or `'credit'`.
  static String normalizePaymentMethod(String raw) {
    final clean = raw.trim().toLowerCase();
    if (clean.contains('card') ||
        clean.contains('visa') ||
        clean.contains('master') ||
        clean.contains('pos') ||
        clean.contains('qr') ||
        clean.contains('lankapay') ||
        clean.contains('bank') ||
        clean.contains('transfer') ||
        clean.contains('කාඩ්')) {
      return 'card';
    }
    if (clean.contains('credit') ||
        clean.contains('loan') ||
        clean.contains('due') ||
        clean.contains('unpaid') ||
        clean.contains('pay later') ||
        clean.contains('naya') ||
        clean.contains('ණය')) {
      return 'credit';
    }
    return 'cash';
  }

  Map<int, SalesCsvColumnType> _autoDetectColumnMapping({
    required List<String> headers,
    List<dynamic>? firstDataRow,
  }) {
    final Map<int, SalesCsvColumnType> mapping = {};
    final Set<SalesCsvColumnType> assigned = {};

    for (var i = 0; i < headers.length; i++) {
      final h = headers[i].toLowerCase().trim();
      SalesCsvColumnType detected = SalesCsvColumnType.ignore;

      if (_matches(h, ['bill', 'invoice', 'receipt', 'inv no', 'bill no', 'order no', 'බිල්', 'ඉන්වොයිස්'])) {
        detected = SalesCsvColumnType.billNumber;
      } else if (_matches(h, ['date', 'time', 'timestamp', 'created', 'sold at', 'දිනය'])) {
        detected = SalesCsvColumnType.date;
      } else if (_matches(h, ['barcode', 'sku', 'item code', 'ean', 'upc', 'කේතය']) || h == 'code') {
        detected = SalesCsvColumnType.barcode;
      } else if (_matches(h, ['cost', 'buying', 'purchase', 'cogs', 'ගත් මිල'])) {
        detected = SalesCsvColumnType.costPrice;
      } else if (_matches(h, ['discount', 'disc', 'rebate', 'වට්ටම්'])) {
        detected = SalesCsvColumnType.discount;
      } else if (_matches(h, ['unit price', 'rate', 'selling price', 'mrp', 'price', 'මිල'])) {
        detected = SalesCsvColumnType.unitPrice;
      } else if (_matches(h, ['line total', 'subtotal', 'grand total', 'net amount', 'total', 'amount', 'මුළු', 'එකතුව'])) {
        detected = SalesCsvColumnType.lineTotal;
      } else if (_matches(h, ['qty', 'quantity', 'units', 'count', 'ප්‍රමාණය'])) {
        detected = SalesCsvColumnType.quantity;
      } else if (_matches(h, ['payment', 'pay mode', 'method', 'tender', 'ගෙවීම්'])) {
        detected = SalesCsvColumnType.paymentMethod;
      } else if (_matches(h, ['phone', 'mobile', 'tel', 'contact', 'දුරකථන'])) {
        detected = SalesCsvColumnType.customerPhone;
      } else if (_matches(h, ['customer', 'client', 'buyer', 'පාරිභෝගික'])) {
        detected = SalesCsvColumnType.customerName;
      } else if (_matches(h, ['note', 'remark', 'comment', 'memo', 'සටහන්'])) {
        detected = SalesCsvColumnType.notes;
      } else if (_matches(h, ['product', 'item', 'description', 'particulars', 'name', 'භාණ්ඩය', 'නම'])) {
        detected = SalesCsvColumnType.productName;
      }

      if (detected != SalesCsvColumnType.ignore && assigned.contains(detected)) {
        detected = SalesCsvColumnType.ignore;
      }

      if (detected != SalesCsvColumnType.ignore) {
        assigned.add(detected);
      }
      mapping[i] = detected;
    }

    // Fallback: if no productName mapped yet, inspect first row for longest text
    if (!assigned.contains(SalesCsvColumnType.productName) &&
        firstDataRow != null) {
      for (var i = 0; i < headers.length && i < firstDataRow.length; i++) {
        if (mapping[i] != SalesCsvColumnType.ignore) continue;
        final val = firstDataRow[i]?.toString().trim() ?? '';
        if (val.isNotEmpty && _cleanAndParseDouble(val) == null) {
          mapping[i] = SalesCsvColumnType.productName;
          break;
        }
      }
    }

    return mapping;
  }

  bool _matches(String header, List<String> keywords) {
    for (final k in keywords) {
      if (header.contains(k)) return true;
    }
    return false;
  }

  String _detectDelimiter(String content) {
    final lines = content
        .split(RegExp(r'\r?\n'))
        .where((l) => l.trim().isNotEmpty)
        .take(5)
        .toList();
    if (lines.isEmpty) return ',';

    const candidates = [',', ';', '\t', '|'];
    String bestDelimiter = ',';
    int maxConsistentCols = 0;

    for (final delimiter in candidates) {
      final counts = lines.map((l) => l.split(delimiter).length).toList();
      if (counts.first > 1 && counts.every((c) => c == counts.first)) {
        if (counts.first > maxConsistentCols) {
          maxConsistentCols = counts.first;
          bestDelimiter = delimiter;
        }
      }
    }
    return bestDelimiter;
  }

  double? _cleanAndParseDouble(dynamic value) {
    if (value == null) return null;
    if (value is num) return value.toDouble();

    String str = value.toString().trim();
    if (str.isEmpty) return null;

    str = str
        .replaceAll(RegExp(r'^(rs\.?|lkr|\$|€|£)\s*', caseSensitive: false), '')
        .replaceAll(RegExp(r'\s*(rs\.?|lkr|\$|€|£)$', caseSensitive: false), '')
        .replaceAll(',', '')
        .trim();

    return double.tryParse(str);
  }

  DateTime? _parseDateTime(String dateStr) {
    final clean = dateStr.trim();
    if (clean.isEmpty) return null;

    // 1. Direct ISO parse (e.g. 2026-03-10, 2026-03-10 14:30:00, 2026-03-10T14:30:00Z)
    final direct = DateTime.tryParse(clean);
    if (direct != null) return direct;

    // 2. Split date and optional time
    final spaceParts = clean.split(RegExp(r'\s+'));
    final datePart = spaceParts.first;
    int hour = 0;
    int minute = 0;
    int second = 0;

    if (spaceParts.length > 1) {
      final timePart = spaceParts[1];
      final timeChunks = timePart.split(':');
      if (timeChunks.length >= 2) {
        hour = int.tryParse(timeChunks[0]) ?? 0;
        minute = int.tryParse(timeChunks[1]) ?? 0;
        if (timeChunks.length >= 3) {
          second = int.tryParse(timeChunks[2]) ?? 0;
        }
      }
      if (spaceParts.length > 2) {
        final ampm = spaceParts[2].toLowerCase();
        if (ampm == 'pm' && hour < 12) hour += 12;
        if (ampm == 'am' && hour == 12) hour = 0;
      }
    }

    final parts = datePart.split(RegExp(r'[/.-]'));
    if (parts.length == 3) {
      if (parts[0].length == 4) {
        final y = int.tryParse(parts[0]);
        final m = int.tryParse(parts[1]);
        final d = int.tryParse(parts[2]);
        if (y != null && m != null && d != null && m >= 1 && m <= 12 && d >= 1 && d <= 31) {
          return DateTime(y, m, d, hour, minute, second);
        }
      } else {
        final d = int.tryParse(parts[0]);
        final m = int.tryParse(parts[1]);
        final y = int.tryParse(parts[2]);
        if (y != null && m != null && d != null && m >= 1 && m <= 12 && d >= 1 && d <= 31) {
          final fullYear = y < 100 ? (2000 + y) : y;
          return DateTime(fullYear, m, d, hour, minute, second);
        }
      }
    }

    return null;
  }
}
