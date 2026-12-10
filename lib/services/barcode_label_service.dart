import 'dart:typed_data';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import '../models/product.dart';
import '../providers/preference_provider.dart';
import '../utils/formatters.dart';
import 'printing_service.dart';

/// Generates scannable Code128 barcode & price tag PDFs for either:
/// - Thermal sticker roll (`50x30mm` / `58mm`)
/// - A4 sticker sheet (3 columns x 8 rows = 24 labels per page)
class BarcodeLabelService {
  BarcodeLabelService._();
  static final BarcodeLabelService instance = BarcodeLabelService._();

  Future<Uint8List> buildBarcodeLabelsPdf({
    required Product product,
    required String shopName,
    int copies = 1,
    bool isA4Sheet = false,
    DateTime? expiryDate,
  }) async {
    final doc = pw.Document();
    final safeCopies = copies.clamp(1, 200);
    final code = (product.baseBarcode != null && product.baseBarcode!.trim().isNotEmpty)
        ? product.baseBarcode!.trim()
        : 'QB${(product.id ?? 1000).toString().padLeft(6, '0')}';
    final expText = expiryDate != null
        ? 'EXP: ${DateFormat('yyyy-MM-dd').format(expiryDate)}'
        : (product.expiryDate != null
            ? 'EXP: ${DateFormat('yyyy-MM-dd').format(product.expiryDate!)}'
            : null);

    pw.Widget buildSingleLabel({required double width, required double height}) {
      return pw.Container(
        width: width,
        height: height,
        padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4),
        decoration: isA4Sheet
            ? pw.BoxDecoration(
                border: pw.Border.all(color: PdfColors.grey400, width: 0.5),
                borderRadius: pw.BorderRadius.circular(3),
              )
            : null,
        child: pw.Column(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          crossAxisAlignment: pw.CrossAxisAlignment.center,
          children: [
            pw.Text(
              shopName.toUpperCase(),
              style: pw.TextStyle(fontSize: 6.5, fontWeight: pw.FontWeight.bold),
              maxLines: 1,
            ),
            pw.Text(
              product.name,
              style: pw.TextStyle(fontSize: 7.5, fontWeight: pw.FontWeight.bold),
              maxLines: 1,
              textAlign: pw.TextAlign.center,
            ),
            pw.BarcodeWidget(
              barcode: pw.Barcode.code128(),
              data: code,
              width: width - 14,
              height: height * 0.36,
              drawText: true,
              textStyle: const pw.TextStyle(fontSize: 6.5),
            ),
            pw.Row(
              mainAxisAlignment: expText != null
                  ? pw.MainAxisAlignment.spaceBetween
                  : pw.MainAxisAlignment.center,
              children: [
                pw.Text(
                  Formatters.currency(product.price),
                  style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold),
                ),
                if (expText != null)
                  pw.Text(
                    expText,
                    style: const pw.TextStyle(fontSize: 6.5),
                  ),
              ],
            ),
          ],
        ),
      );
    }

    if (!isA4Sheet) {
      final pageFormat = PdfPageFormat(
        50 * PdfPageFormat.mm,
        30 * PdfPageFormat.mm,
        marginAll: 1.5 * PdfPageFormat.mm,
      );
      for (int i = 0; i < safeCopies; i++) {
        doc.addPage(
          pw.Page(
            pageFormat: pageFormat,
            build: (_) => buildSingleLabel(
              width: 47 * PdfPageFormat.mm,
              height: 27 * PdfPageFormat.mm,
            ),
          ),
        );
      }
    } else {
      const cols = 3;
      const rowsPerPage = 8;
      const perPage = cols * rowsPerPage;
      final labelW = 62 * PdfPageFormat.mm;
      final labelH = 33 * PdfPageFormat.mm;

      for (int offset = 0; offset < safeCopies; offset += perPage) {
        final countOnPage = (safeCopies - offset).clamp(0, perPage);
        doc.addPage(
          pw.Page(
            pageFormat: PdfPageFormat.a4,
            margin: const pw.EdgeInsets.all(10 * PdfPageFormat.mm),
            build: (_) => pw.Wrap(
              spacing: 4 * PdfPageFormat.mm,
              runSpacing: 2.5 * PdfPageFormat.mm,
              children: List.generate(
                countOnPage,
                (_) => buildSingleLabel(width: labelW, height: labelH),
              ),
            ),
          ),
        );
      }
    }

    return doc.save();
  }

  Future<void> printBarcodeLabels({
    required Product product,
    required AppSettings settings,
    int copies = 1,
    bool isA4Sheet = false,
    DateTime? expiryDate,
  }) async {
    final bytes = await buildBarcodeLabelsPdf(
      product: product,
      shopName: settings.shopName,
      copies: copies,
      isA4Sheet: isA4Sheet,
      expiryDate: expiryDate,
    );
    await PrintingService.instance.directPrintPdfBytes(
      pdfBytes: bytes,
      jobName: 'BarcodeLabel_${product.baseBarcode ?? product.id ?? 'item'}',
      settings: settings,
    );
  }
}
