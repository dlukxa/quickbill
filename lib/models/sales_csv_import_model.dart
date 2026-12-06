import 'product.dart';
import 'sale.dart';
import 'sale_item.dart';
import 'csv_import_model.dart';

/// Identifies which type of records the CSV Import Wizard is importing.
enum CsvImportTarget {
  inventory,
  sales;
}

/// Fields mappable for a Sales / Invoices CSV file.
enum SalesCsvColumnType {
  ignore,
  billNumber,
  date,
  productName,
  barcode,
  quantity,
  unitPrice,
  lineTotal,
  costPrice,
  discount,
  paymentMethod,
  customerName,
  customerPhone,
  notes;

  String get displayLabel {
    switch (this) {
      case SalesCsvColumnType.ignore:
        return 'Ignore Column';
      case SalesCsvColumnType.billNumber:
        return 'Bill / Invoice No';
      case SalesCsvColumnType.date:
        return 'Date / Time';
      case SalesCsvColumnType.productName:
        return 'Item / Product Name *';
      case SalesCsvColumnType.barcode:
        return 'Barcode / SKU';
      case SalesCsvColumnType.quantity:
        return 'Quantity';
      case SalesCsvColumnType.unitPrice:
        return 'Unit Price';
      case SalesCsvColumnType.lineTotal:
        return 'Line Total';
      case SalesCsvColumnType.costPrice:
        return 'Cost Price';
      case SalesCsvColumnType.discount:
        return 'Discount';
      case SalesCsvColumnType.paymentMethod:
        return 'Payment Method';
      case SalesCsvColumnType.customerName:
        return 'Customer Name';
      case SalesCsvColumnType.customerPhone:
        return 'Customer Phone';
      case SalesCsvColumnType.notes:
        return 'Notes';
    }
  }

  bool get isRequired => this == SalesCsvColumnType.productName;
}

/// Strategy when an imported Bill Number already exists in `sales`.
enum SalesImportConflictStrategy {
  skipExisting,
  renameDuplicate;

  String get title {
    switch (this) {
      case SalesImportConflictStrategy.skipExisting:
        return 'Skip Duplicate Bills (Recommended)';
      case SalesImportConflictStrategy.renameDuplicate:
        return 'Import as Copy (-DUP suffix)';
    }
  }

  String get subtitle {
    switch (this) {
      case SalesImportConflictStrategy.skipExisting:
        return 'Leave existing bills untouched if the Bill Number is already recorded.';
      case SalesImportConflictStrategy.renameDuplicate:
        return 'Keep existing bills and save conflicting CSV bills with a -DUP suffix.';
    }
  }
}

/// A single validated CSV line item before/during grouping into a bill.
class SalesCsvParsedRow {
  final int rowIndex;
  final List<dynamic> rawValues;
  final String billNumber;
  final DateTime date;
  final String productName;
  final String? barcode;
  final double quantity;
  final double unitPrice;
  final double lineTotal;
  final double costPrice;
  final double discount;
  final String paymentMethod;
  final String? customerName;
  final String? customerPhone;
  final String? notes;
  final Product? matchedProduct;
  final CsvRowValidationStatus status;
  final List<String> errorMessages;
  final List<String> warningMessages;

  const SalesCsvParsedRow({
    required this.rowIndex,
    required this.rawValues,
    required this.billNumber,
    required this.date,
    required this.productName,
    this.barcode,
    required this.quantity,
    required this.unitPrice,
    required this.lineTotal,
    required this.costPrice,
    this.discount = 0.0,
    required this.paymentMethod,
    this.customerName,
    this.customerPhone,
    this.notes,
    this.matchedProduct,
    required this.status,
    this.errorMessages = const [],
    this.warningMessages = const [],
  });

  bool get isValid =>
      status == CsvRowValidationStatus.valid ||
      status == CsvRowValidationStatus.warning;
  bool get hasError => status == CsvRowValidationStatus.error;

  SaleItem toSaleItem() {
    return SaleItem(
      saleId: 0,
      productId: matchedProduct?.id ?? 999999999,
      itemType: matchedProduct?.type ?? 'product',
      productName: productName,
      quantity: quantity,
      unitPrice: unitPrice,
      total: lineTotal,
      costPrice: costPrice,
      discount: discount,
      soldUnit: matchedProduct?.unit,
      soldQuantity: quantity,
      sellingMode: 'unit',
    );
  }
}

/// A bill grouped from one or more valid CSV rows sharing the same Bill Number.
class SalesCsvBillGroup {
  final String billNumber;
  final Sale sale;
  final List<SalesCsvParsedRow> rows;
  final bool isDuplicateInDb;

  const SalesCsvBillGroup({
    required this.billNumber,
    required this.sale,
    required this.rows,
    this.isDuplicateInDb = false,
  });
}

/// Preview analytics returned before running the Sales CSV import.
class SalesCsvPreviewData {
  final List<String> headers;
  final List<List<dynamic>> sampleRows;
  final Map<int, SalesCsvColumnType> columnMapping;
  final List<SalesCsvParsedRow> parsedRows;
  final List<SalesCsvBillGroup> billGroups;
  final int totalRows;
  final int totalBills;
  final int validCount;
  final int warningCount;
  final int errorCount;
  final int duplicateBillCount;
  final int matchedProductsCount;
  final int unmatchedProductsCount;
  final double totalRevenue;
  final String detectedDelimiter;

  const SalesCsvPreviewData({
    required this.headers,
    required this.sampleRows,
    required this.columnMapping,
    required this.parsedRows,
    required this.billGroups,
    required this.totalRows,
    required this.totalBills,
    required this.validCount,
    required this.warningCount,
    required this.errorCount,
    required this.duplicateBillCount,
    required this.matchedProductsCount,
    required this.unmatchedProductsCount,
    required this.totalRevenue,
    required this.detectedDelimiter,
  });
}

/// Summary displayed after Sales CSV import finishes.
class SalesCsvImportSummary {
  final int totalBillsProcessed;
  final int billsImported;
  final int itemsImported;
  final int billsSkipped;
  final int unmatchedItems;
  final int failed;
  final List<String> errorMessages;
  final Duration duration;

  const SalesCsvImportSummary({
    required this.totalBillsProcessed,
    required this.billsImported,
    required this.itemsImported,
    required this.billsSkipped,
    required this.unmatchedItems,
    required this.failed,
    this.errorMessages = const [],
    required this.duration,
  });
}
