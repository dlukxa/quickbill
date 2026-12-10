import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:url_launcher/url_launcher.dart';
import '../../config/theme.dart';
import '../../models/product.dart';
import '../../models/supplier.dart';
import '../../providers/branch_provider.dart';
import '../../providers/preference_provider.dart';
import '../../providers/product_provider.dart';
import '../../services/database_service.dart';
import '../../services/printing_service.dart';
import '../../utils/pos_l10n.dart';

/// Groups Low-Stock & Out-of-Stock products by Supplier so the shopkeeper can
/// send a 1-click WhatsApp reorder message or print a PDF Purchase Order.
class LowStockOrderDialog extends ConsumerStatefulWidget {
  const LowStockOrderDialog({super.key});

  static Future<void> show(BuildContext context) {
    return showDialog<void>(
      context: context,
      builder: (_) => const LowStockOrderDialog(),
    );
  }

  @override
  ConsumerState<LowStockOrderDialog> createState() =>
      _LowStockOrderDialogState();
}

class _LowStockOrderDialogState extends ConsumerState<LowStockOrderDialog> {
  bool _loading = true;
  Map<int, Supplier> _suppliersById = {};
  final Map<int, int> _reorderQtyByProductId = {};

  @override
  void initState() {
    super.initState();
    _loadSuppliers();
  }

  Future<void> _loadSuppliers() async {
    final branchId = ref.read(branchProvider).selectedBranch?.id ?? 1;
    final list = await DatabaseService.instance.getAllSuppliers(branchId);
    if (!mounted) return;
    setState(() {
      _suppliersById = {
        for (final s in list)
          if (s.id != null) s.id!: s,
      };
      _loading = false;
    });
  }

  int _suggestedQty(Product p) {
    if (p.id != null && _reorderQtyByProductId.containsKey(p.id!)) {
      return _reorderQtyByProductId[p.id!]!;
    }
    final deficit = ((p.minStock * 2) - p.calculatedStock).ceil();
    return deficit > 0 ? deficit : 10;
  }

  String _buildWhatsAppMessage(String shopName, String supplierName, List<Product> items) {
    final buf = StringBuffer();
    buf.writeln('📦 *Purchase Order — $shopName*');
    buf.writeln('Supplier: $supplierName');
    buf.writeln('Date: ${DateFormat('yyyy-MM-dd').format(DateTime.now())}');
    buf.writeln('──────────────────');
    for (int i = 0; i < items.length; i++) {
      final p = items[i];
      final qty = _suggestedQty(p);
      buf.writeln('${i + 1}. ${p.name} — *$qty ${p.unit}* (Current: ${p.formattedStock})');
    }
    buf.writeln('──────────────────');
    buf.writeln('Please confirm availability & delivery. Thank you!');
    return buf.toString();
  }

  Future<void> _sendWhatsApp(Supplier? supplier, String supplierName, List<Product> items) async {
    final shopName = ref.read(settingsProvider).shopName;
    final msg = _buildWhatsAppMessage(shopName, supplierName, items);
    final rawPhone = supplier?.phone?.replaceAll(RegExp(r'[^0-9]'), '') ?? '';
    String formattedPhone = rawPhone;
    if (formattedPhone.startsWith('0') && formattedPhone.length == 10) {
      formattedPhone = '94${formattedPhone.substring(1)}';
    }
    final uri = formattedPhone.isNotEmpty
        ? Uri.parse('https://wa.me/$formattedPhone?text=${Uri.encodeComponent(msg)}')
        : Uri.parse('https://wa.me/?text=${Uri.encodeComponent(msg)}');

    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } else {
      await Clipboard.setData(ClipboardData(text: msg));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Order list copied to clipboard!')),
        );
      }
    }
  }

  Future<void> _printOrderPdf(String supplierName, List<Product> items) async {
    final settings = ref.read(settingsProvider);
    final doc = pw.Document();
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        build: (_) => [
          pw.Text(
            '${settings.shopName.toUpperCase()} — PURCHASE ORDER',
            style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 4),
          pw.Text('Supplier: $supplierName'),
          pw.Text('Date: ${DateFormat('yyyy-MM-dd HH:mm').format(DateTime.now())}'),
          pw.SizedBox(height: 16),
          pw.TableHelper.fromTextArray(
            headers: ['#', 'Product', 'Barcode', 'Current Stock', 'Order Qty'],
            data: List.generate(items.length, (i) {
              final p = items[i];
              return [
                '${i + 1}',
                p.name,
                p.baseBarcode ?? '-',
                p.formattedStock,
                '${_suggestedQty(p)} ${p.unit}',
              ];
            }),
          ),
        ],
      ),
    );
    final bytes = await doc.save();
    await PrintingService.instance.directPrintPdfBytes(
      pdfBytes: bytes,
      jobName: 'PO_${supplierName.replaceAll(' ', '_')}',
      settings: settings,
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final l10n = PosL10n.of(ref.watch(settingsProvider).languageCode);
    final products = ref.watch(productsProvider).valueOrNull ?? const <Product>[];
    final lowItems = products
        .where((p) => p.type == 'product' && p.calculatedStock <= p.minStock)
        .toList();

    final grouped = <int?, List<Product>>{};
    for (final p in lowItems) {
      grouped.putIfAbsent(p.supplierId, () => []).add(p);
    }

    final bg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final cardBg = isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC);
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSecondary = isDark ? Colors.white70 : const Color(0xFF64748B);
    final border = isDark ? Colors.white12 : const Color(0xFFE2E8F0);

    return Dialog(
      backgroundColor: bg,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 660, maxHeight: 620),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppTheme.primaryGreen.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.local_shipping_outlined,
                        color: AppTheme.primaryGreen, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l10n.isSi
                              ? 'තොග අඩු බඩු — Supplier Order List'
                              : 'Low-Stock Supplier Order List',
                          style: GoogleFonts.notoSansSinhala(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: textPrimary,
                          ),
                        ),
                        Text(
                          '${lowItems.length} item(s) below minimum stock threshold',
                          style: TextStyle(fontSize: 12, color: textSecondary),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: Icon(Icons.close_rounded, color: textSecondary),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : lowItems.isEmpty
                        ? Center(
                            child: Text(
                              l10n.isSi
                                  ? 'සියලුම බඩු තොග ප්‍රමාණවත්! ඇණවුම් කිරීමට අඩු බඩු නැත.'
                                  : 'All inventory items are well stocked!',
                              style: TextStyle(color: textSecondary),
                            ),
                          )
                        : ListView(
                            children: grouped.entries.map((entry) {
                              final supplier =
                                  entry.key != null ? _suppliersById[entry.key!] : null;
                              final supplierName = supplier?.name ??
                                  (l10n.isSi ? 'සැපයුම්කරු නම් නොකළ බඩු' : 'General / Unassigned Supplier');
                              final groupItems = entry.value;

                              return Container(
                                margin: const EdgeInsets.only(bottom: 12),
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  color: cardBg,
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(color: border),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            '$supplierName (${groupItems.length})',
                                            style: GoogleFonts.notoSansSinhala(
                                              fontSize: 14,
                                              fontWeight: FontWeight.w800,
                                              color: textPrimary,
                                            ),
                                          ),
                                        ),
                                        OutlinedButton.icon(
                                          icon: const Icon(Icons.chat_rounded,
                                              size: 15, color: Color(0xFF10B981)),
                                          label: const Text('WhatsApp'),
                                          onPressed: () =>
                                              _sendWhatsApp(supplier, supplierName, groupItems),
                                        ),
                                        const SizedBox(width: 8),
                                        OutlinedButton.icon(
                                          icon: const Icon(Icons.print_rounded, size: 15),
                                          label: const Text('Print PO'),
                                          onPressed: () =>
                                              _printOrderPdf(supplierName, groupItems),
                                        ),
                                      ],
                                    ),
                                    const Divider(height: 16),
                                    for (final p in groupItems)
                                      Padding(
                                        padding: const EdgeInsets.symmetric(vertical: 4),
                                        child: Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                '${p.sinhalaOrName}  (Stock: ${p.formattedStock} / Min: ${p.minStock.toStringAsFixed(0)})',
                                                style: TextStyle(fontSize: 12.5, color: textPrimary),
                                              ),
                                            ),
                                            IconButton(
                                              icon: const Icon(Icons.remove_circle_outline, size: 18),
                                              onPressed: () {
                                                if (p.id == null) return;
                                                final cur = _suggestedQty(p);
                                                if (cur > 1) {
                                                  setState(() => _reorderQtyByProductId[p.id!] = cur - 1);
                                                }
                                              },
                                            ),
                                            Text(
                                              '${_suggestedQty(p)} ${p.unit}',
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w700,
                                                color: AppTheme.primaryGreen,
                                              ),
                                            ),
                                            IconButton(
                                              icon: const Icon(Icons.add_circle_outline, size: 18),
                                              onPressed: () {
                                                if (p.id == null) return;
                                                setState(() => _reorderQtyByProductId[p.id!] = _suggestedQty(p) + 1);
                                              },
                                            ),
                                          ],
                                        ),
                                      ),
                                  ],
                                ),
                              );
                            }).toList(),
                          ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
