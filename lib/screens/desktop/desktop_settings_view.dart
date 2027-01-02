import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'package:shared_preferences/shared_preferences.dart';
import '../../config/theme.dart';
import '../../main.dart';
import '../../services/auth_service.dart';
import '../../services/desktop_auth_service.dart';
import '../../models/employee.dart';
import '../../providers/branch_provider.dart';
import '../../providers/business_modules_provider.dart';
import '../../providers/employee_provider.dart';
import '../../providers/pinned_products_provider.dart';
import '../../providers/product_provider.dart';
import '../settings/add_employee_screen.dart';
import 'desktop_staff_access_view.dart';
import '../../providers/preference_provider.dart';
import 'package:printing/printing.dart';
import '../../services/backup_service.dart';
import '../../services/cash_drawer_service.dart';
import '../../services/export_service.dart';
import '../../services/launch_at_startup_service.dart';
import '../../services/local_media_storage_service.dart';
import '../../services/printing_service.dart';
import '../../services/pos_sound_service.dart';
import '../../services/seasonal_theme_service.dart';
import '../../widgets/settings/logo_crop_dialog.dart';
import '../../widgets/settings/firebase_cloud_connect_panel.dart';
import '../../services/windows_update_service.dart';
import '../../widgets/update_dialog.dart';
import '../../widgets/inventory/min_stock_settings_dialog.dart';
import '../../models/sale.dart';
import '../../models/sale_item.dart';
import '../../utils/pos_l10n.dart';
import '../../widgets/sinhala_transliteration_input.dart';
import '../../widgets/receipt/receipt_preview_dialog.dart';
import '../../widgets/auth/phone_otp_dialog.dart';
import '../../widgets/store_logo_widget.dart';
import '../settings/receipt_print_settings_screen.dart';

/// Comprehensive tabbed desktop settings view
class DesktopSettingsView extends ConsumerStatefulWidget {
  const DesktopSettingsView({super.key});

  @override
  ConsumerState<DesktopSettingsView> createState() => _DesktopSettingsViewState();
}

class _DesktopSettingsViewState extends ConsumerState<DesktopSettingsView> {
  int _selectedTab = 0;

  // Controllers for Store Profile
  late TextEditingController _shopNameCtrl;
  late TextEditingController _shopPhoneCtrl;
  late TextEditingController _shopAddressCtrl;
  late TextEditingController _receiptFooterCtrl;

  // Controllers for Tax & Pricing
  late TextEditingController _taxRateCtrl;
  late TextEditingController _serviceChargeCtrl;
  late TextEditingController _lowStockCtrl;

  // Sri Lanka VAT & Tax Configuration
  late bool _isVatEnabled;
  late bool _isVatRegistered;
  late TextEditingController _tinCtrl;
  late TextEditingController _vatNumberCtrl;
  late TextEditingController _defaultVatRateCtrl;
  late String _vatPricingType;
  late String _vatInvoiceMode;

  // Controllers for Printer
  late TextEditingController _printerIpCtrl;
  late TextEditingController _printerPortCtrl;

  bool _isCheckingUpdate = false;

  @override
  void initState() {
    super.initState();
    final settings = ref.read(settingsProvider);
    _shopNameCtrl = TextEditingController(text: settings.shopName);
    _shopPhoneCtrl = TextEditingController(text: settings.shopPhone);
    _shopAddressCtrl = TextEditingController(text: settings.shopAddress);
    _receiptFooterCtrl = TextEditingController(text: settings.receiptFooter);

    _taxRateCtrl = TextEditingController(text: settings.taxRate.toString());
    _serviceChargeCtrl = TextEditingController(text: settings.serviceChargeRate.toString());
    _lowStockCtrl = TextEditingController(text: settings.lowStockThreshold.toString());

    _isVatEnabled = settings.isVatEnabled;
    _isVatRegistered = settings.isVatRegistered;
    _tinCtrl = TextEditingController(text: settings.taxIdentificationNumber);
    _vatNumberCtrl = TextEditingController(text: settings.vatRegistrationNumber);
    _defaultVatRateCtrl = TextEditingController(text: settings.defaultVatRate.toString());
    _vatPricingType = settings.vatPricingType;
    _vatInvoiceMode = settings.vatInvoiceMode;

    _printerIpCtrl = TextEditingController(text: settings.printerIpAddress);
    _printerPortCtrl = TextEditingController(text: settings.printerPort.toString());

    _loadSystemPrinters();
  }

  List<Printer> _systemPrinters = [];
  bool _loadingPrinters = false;

  Future<void> _loadSystemPrinters() async {
    if (!mounted) return;
    setState(() => _loadingPrinters = true);
    try {
      final printers = await Printing.listPrinters();
      if (mounted) {
        setState(() {
          _systemPrinters = printers;
          _loadingPrinters = false;
        });
      }
    } catch (e) {
      debugPrint('Error listing system printers: $e');
      if (mounted) setState(() => _loadingPrinters = false);
    }
  }

  @override
  void dispose() {
    _shopNameCtrl.dispose();
    _shopPhoneCtrl.dispose();
    _shopAddressCtrl.dispose();
    _receiptFooterCtrl.dispose();
    _taxRateCtrl.dispose();
    _serviceChargeCtrl.dispose();
    _lowStockCtrl.dispose();
    _tinCtrl.dispose();
    _vatNumberCtrl.dispose();
    _defaultVatRateCtrl.dispose();
    _printerIpCtrl.dispose();
    _printerPortCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final settings = ref.watch(settingsProvider);
    final currentEmp = ref.watch(currentEmployeeProvider).value;
    final posL10n = PosL10n.of(settings.languageCode);
    final bg = isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC);
    final cardBg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final borderColor = isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0);

    // Defense-in-depth permission guard: block restricted staff from Settings
    if (currentEmp == null || (!currentEmp.isAdmin && !currentEmp.canManageEmployees)) {
      return Scaffold(
        backgroundColor: bg,
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.lock_outline_rounded, size: 56, color: Colors.orange),
              const SizedBox(height: 16),
              Text(
                settings.languageCode == 'si' ? 'Owner අවසරය අවශ්‍යයි' : 'Owner Access Required',
                style: GoogleFonts.plusJakartaSans(fontSize: 20, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Text(
                settings.languageCode == 'si'
                    ? 'සැකසුම් වෙනස් කිරීමට Owner ගිණුමකින් පිවිසෙන්න.'
                    : 'Please switch to the Shop Owner account to access store settings.',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 14,
                  color: isDark ? Colors.white60 : const Color(0xFF64748B),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: bg,
      body: Row(
        children: [
          // Settings Navigation Sidebar
          Container(
            width: 260,
            decoration: BoxDecoration(
              color: cardBg,
              border: Border(right: BorderSide(color: borderColor)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.all(20),
                  child: Row(
                    children: [
                      const Icon(Icons.settings_suggest_rounded, color: AppTheme.primaryGreen, size: 28),
                      const SizedBox(width: 10),
                      Text(
                        posL10n.settingsTitle,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: isDark ? Colors.white : const Color(0xFF0F172A),
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
                    children: [
                      _buildNavItem(0, posL10n.storeProfileTab, Icons.storefront_rounded),
                      _buildNavItem(1, posL10n.printersHardwareTab, Icons.print_rounded),
                      _buildNavItem(2, posL10n.taxesChargesTab, Icons.percent_rounded),
                      _buildNavItem(3, posL10n.businessModulesTab, Icons.dashboard_customize_rounded),
                      _buildNavItem(4, posL10n.cloudSyncTab, Icons.cloud_sync_rounded),
                      _buildNavItem(5, posL10n.staffPermissionsTab, Icons.badge_rounded),
                      _buildNavItem(6, 'System & Updates', Icons.system_update_rounded),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // Main Content Area
          Expanded(
            child: Container(
              color: bg,
              padding: const EdgeInsets.all(32),
              child: _buildSelectedTabContent(cardBg, borderColor, isDark),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNavItem(int index, String label, IconData icon) {
    final isSelected = _selectedTab == index;
    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      decoration: BoxDecoration(
        color: isSelected ? AppTheme.primaryGreen.withValues(alpha: 0.12) : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
      ),
      child: ListTile(
        dense: true,
        leading: Icon(
          icon,
          color: isSelected ? AppTheme.primaryGreen : Colors.grey,
          size: 20,
        ),
        title: Text(
          label,
          style: GoogleFonts.plusJakartaSans(
            fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
            color: isSelected ? AppTheme.primaryGreen : null,
            fontSize: 14,
          ),
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        onTap: () => setState(() => _selectedTab = index),
      ),
    );
  }

  Widget _buildSelectedTabContent(Color cardBg, Color borderColor, bool isDark) {
    switch (_selectedTab) {
      case 0: return _buildStoreProfileTab(cardBg, borderColor, isDark);
      case 1: return _buildPrintersTab(cardBg, borderColor, isDark);
      case 2: return _buildTaxesTab(cardBg, borderColor, isDark);
      case 3: return _buildModulesTab(cardBg, borderColor, isDark);
      case 4: return _buildSyncTab(cardBg, borderColor, isDark);
      case 5: return _buildStaffTab(cardBg, borderColor, isDark);
      case 6: return _buildSystemUpdateTab(cardBg, borderColor, isDark);
      default: return const SizedBox.shrink();
    }
  }

  // ==========================================
  // TAB 0: STORE PROFILE & RECEIPT BRANDING
  // ==========================================
  Widget _buildStoreProfileTab(Color cardBg, Color borderColor, bool isDark) {
    final settings = ref.watch(settingsProvider);
    final posL10n = PosL10n.of(settings.languageCode);
    final notifier = ref.read(settingsProvider.notifier);

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildTabHeader(
            posL10n.storeProfileTab,
            posL10n.appInterfaceLanguageDesc,
          ),
          const SizedBox(height: 24),

          // 1. Store Logo Card
          _buildCard(cardBg, borderColor, [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Logo Avatar / Preview Box
                StoreLogoWidget(
                  logoUrl: settings.shopLogoUrl,
                  size: 90,
                  borderRadius: 12,
                  backgroundColor: isDark ? Colors.white10 : Colors.grey.shade100,
                  border: Border.all(
                    color: isDark ? Colors.white24 : Colors.grey.shade300,
                    width: 1.5,
                  ),
                  padding: const EdgeInsets.all(6),
                ),
                const SizedBox(width: 20),
                // Logo Info and Actions
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            'Store Logo (ආයතනයේ ලාංඡනය)',
                            style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.bold, fontSize: 16),
                          ),
                          const SizedBox(width: 10),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: (settings.shopLogoUrl != null && settings.shopLogoUrl!.isNotEmpty)
                                  ? AppTheme.primaryGreen.withValues(alpha: 0.15)
                                  : Colors.blue.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              (settings.shopLogoUrl != null && settings.shopLogoUrl!.isNotEmpty)
                                  ? 'Custom Logo Active'
                                  : 'Default Logo',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: (settings.shopLogoUrl != null && settings.shopLogoUrl!.isNotEmpty)
                                    ? AppTheme.primaryGreen
                                    : Colors.blue,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'This logo appears on customer receipts (thermal & PDF), invoices, and the desktop application header. PNG or JPG recommended.',
                        style: TextStyle(color: isDark ? Colors.white60 : Colors.grey.shade600, fontSize: 13),
                      ),
                      const SizedBox(height: 14),
                      Wrap(
                        spacing: 12,
                        runSpacing: 8,
                        children: [
                          ElevatedButton.icon(
                            onPressed: () async {
                              final result = await FilePicker.platform.pickFiles(
                                type: FileType.image,
                                allowMultiple: false,
                              );
                              if (result != null && result.files.single.path != null) {
                                final sourceFile = File(result.files.single.path!);
                                if (!context.mounted) return;
                                final croppedFile = await LogoCropDialog.show(
                                  context,
                                  sourceFile,
                                  isSi: settings.languageCode == 'si',
                                );
                                if (croppedFile == null) return;
                                try {
                                  final savedPath = await LocalMediaStorageService.instance
                                      .saveLocalImagePermanently(croppedFile, customPrefix: 'shop_logo');
                                  await notifier.updateShopLogo(savedPath);
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(content: Text('Store logo cropped & updated successfully!')),
                                    );
                                  }
                                } catch (e) {
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(content: Text('Failed to save logo: $e')),
                                    );
                                  }
                                }
                              }
                            },
                            icon: const Icon(Icons.upload_file_rounded, size: 18),
                            label: const Text('Upload / Change Logo'),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppTheme.primaryGreen,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                            ),
                          ),
                          if (settings.shopLogoUrl != null &&
                              settings.shopLogoUrl!.isNotEmpty &&
                              !settings.shopLogoUrl!.startsWith('http') &&
                              File(settings.shopLogoUrl!).existsSync())
                            OutlinedButton.icon(
                              onPressed: () async {
                                final existingFile = File(settings.shopLogoUrl!);
                                final croppedFile = await LogoCropDialog.show(
                                  context,
                                  existingFile,
                                  isSi: settings.languageCode == 'si',
                                );
                                if (croppedFile == null) return;
                                final savedPath = await LocalMediaStorageService.instance
                                    .saveLocalImagePermanently(croppedFile, customPrefix: 'shop_logo');
                                await notifier.updateShopLogo(savedPath);
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(content: Text('Store logo cropped & saved!')),
                                  );
                                }
                              },
                              icon: const Icon(Icons.crop_rounded, size: 18),
                              label: Text(settings.languageCode == 'si' ? 'Logo Crop කරන්න' : 'Crop Logo'),
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                              ),
                            ),
                          if (settings.shopLogoUrl != null && settings.shopLogoUrl!.isNotEmpty)
                            OutlinedButton.icon(
                              onPressed: () async {
                                await notifier.updateShopLogo(null);
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(content: Text('Store logo removed. Using default template logo.')),
                                  );
                                }
                              },
                              icon: const Icon(Icons.delete_outline_rounded, size: 18, color: Colors.red),
                              label: const Text('Remove Logo', style: TextStyle(color: Colors.red)),
                              style: OutlinedButton.styleFrom(
                                side: BorderSide(color: Colors.red.withValues(alpha: 0.5)),
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                              ),
                            ),
                          OutlinedButton.icon(
                            onPressed: () => _previewReceipt(settings),
                            icon: const Icon(Icons.receipt_long_rounded, size: 18),
                            label: const Text('Preview on Receipt'),
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const Divider(height: 28),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Print Logo on Receipts (බිල්පතේ ලාංඡනය මුද්‍රණය කරන්න)',
                        style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                      ),
                      Text(
                        'When enabled, the logo is printed at the top of customer bills',
                        style: TextStyle(color: isDark ? Colors.white60 : Colors.grey.shade600, fontSize: 12),
                      ),
                    ],
                  ),
                ),
                Switch(
                  value: settings.showReceiptLogo,
                  activeColor: AppTheme.primaryGreen,
                  onChanged: (val) => notifier.updateReceiptToggles(showLogo: val),
                ),
              ],
            ),
          ]),
          const SizedBox(height: 24),

          // 2. Business Info Card
          _buildCard(cardBg, borderColor, [
            Text(
              'Store Information',
              style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.bold, fontSize: 16),
            ),
            const SizedBox(height: 4),
            Text(
              'This information appears at the top and bottom of customer receipts',
              style: TextStyle(color: isDark ? Colors.white60 : Colors.grey.shade600, fontSize: 13),
            ),
            const SizedBox(height: 16),
            SinglishTextField(
              controller: _shopNameCtrl,
              decoration: const InputDecoration(labelText: 'Store / Company Name', border: OutlineInputBorder()),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _shopPhoneCtrl,
              decoration: const InputDecoration(labelText: 'Store Phone Number', border: OutlineInputBorder()),
            ),
            const SizedBox(height: 16),
            SinglishTextField(
              controller: _shopAddressCtrl,
              maxLines: 2,
              decoration: const InputDecoration(labelText: 'Business Address', border: OutlineInputBorder()),
            ),
            const SizedBox(height: 16),
            SinglishTextField(
              controller: _receiptFooterCtrl,
              decoration: const InputDecoration(labelText: 'Receipt Footer Thank-You Message', border: OutlineInputBorder()),
            ),
            const SizedBox(height: 12),
            Builder(
              builder: (context) {
                final activeSeason = SeasonalThemeService.resolveForDate();
                final preview = activeSeason.isActive
                    ? activeSeason.receiptGreeting(isSi: settings.languageCode == 'si')
                    : 'සුබ නත්තලක් වේවා! / සුබ අලුත් අවුරුද්දක්!';
                return SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: settings.showSeasonalReceiptGreeting,
                  onChanged: (v) => notifier.setShowSeasonalReceiptGreeting(v),
                  title: Text(
                    settings.languageCode == 'si'
                        ? 'බිල්පතේ උත්සව සුබපැතුම් පෙන්වන්න'
                        : 'Print Seasonal Greetings on Receipts',
                    style: GoogleFonts.notoSansSinhala(fontSize: 13.5, fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    'Auto: "~ $preview ~"',
                    style: GoogleFonts.notoSansSinhala(fontSize: 12, color: Colors.grey),
                  ),
                );
              },
            ),
            const SizedBox(height: 14),
            ElevatedButton.icon(
              onPressed: () async {
                await notifier.updateShopName(_shopNameCtrl.text.trim());
                await notifier.updateShopPhone(_shopPhoneCtrl.text.trim());
                await notifier.updateShopAddress(_shopAddressCtrl.text.trim());
                await notifier.updateReceiptFooter(_receiptFooterCtrl.text.trim());
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Store profile saved successfully!')),
                  );
                }
              },
              icon: const Icon(Icons.check_rounded, color: Colors.white),
              label: Text(posL10n.saveChanges, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryGreen,
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
              ),
            ),
          ]),

          const SizedBox(height: 24),

          // 2. Receipt Design Template Card
          _buildCard(cardBg, borderColor, [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Receipt Design Template',
                        style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.bold, fontSize: 16),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Choose the visual format for thermal printing and PDF receipts',
                        style: TextStyle(color: isDark ? Colors.white60 : Colors.grey.shade600, fontSize: 13),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                OutlinedButton.icon(
                  onPressed: () => _previewReceipt(settings),
                  icon: const Icon(Icons.preview_rounded, size: 18),
                  label: const Text('Live Preview'),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: _buildDesktopTemplateCard(
                    title: 'Template 2 — Sri Lankan Retail POS',
                    subtitle: 'Itemized superstore receipt layout with standard price, our price, customer savings & localized labels.',
                    badgeText: 'POPULAR / DEFAULT',
                    badgeColor: AppTheme.primaryGreen,
                    isSelected: settings.receiptTemplate == 'sri_lankan_retail',
                    onTap: () => notifier.updateReceiptTemplate('sri_lankan_retail'),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: _buildDesktopTemplateCard(
                    title: 'Template 1 — QuickBill Classic',
                    subtitle: 'Compact 4-column POS slip (ITEM, QTY, PRICE, TOTAL) with prominent boxed totals.',
                    badgeText: 'CLASSIC',
                    badgeColor: Colors.blueGrey,
                    isSelected: settings.receiptTemplate == 'classic',
                    onTap: () => notifier.updateReceiptTemplate('classic'),
                  ),
                ),
              ],
            ),
          ]),

          const SizedBox(height: 24),

          // 3. Language & Paper Size Card
          _buildCard(cardBg, borderColor, [
            Text(
              posL10n.appInterfaceLanguage,
              style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.bold, fontSize: 16),
            ),
            const SizedBox(height: 4),
            Text(
              posL10n.appInterfaceLanguageDesc,
              style: TextStyle(color: isDark ? Colors.white60 : Colors.grey.shade600, fontSize: 13),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                // App UI Language
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.language_rounded, size: 18, color: AppTheme.primaryGreen),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              posL10n.appInterfaceLanguage,
                              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      DropdownButtonFormField<String>(
                        value: settings.languageCode,
                        isExpanded: true,
                        decoration: const InputDecoration(border: OutlineInputBorder()),
                        items: const [
                          DropdownMenuItem(value: 'en', child: Text('English (English)', overflow: TextOverflow.ellipsis)),
                          DropdownMenuItem(value: 'si', child: Text('සිංහල (Sinhala)', overflow: TextOverflow.ellipsis)),
                          DropdownMenuItem(value: 'ta', child: Text('தமிழ் (Tamil)', overflow: TextOverflow.ellipsis)),
                          DropdownMenuItem(value: 'hi', child: Text('हिन्दी (Hindi)', overflow: TextOverflow.ellipsis)),
                          DropdownMenuItem(value: 'bn', child: Text('বাংলা (Bengali)', overflow: TextOverflow.ellipsis)),
                          DropdownMenuItem(value: 'dv', child: Text('ދިވެހි (Dhivehi)', overflow: TextOverflow.ellipsis)),
                        ],
                        onChanged: (val) {
                          if (val != null) notifier.updateLanguage(val);
                        },
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 16),

                // Receipt Language
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.receipt_long_rounded, size: 18, color: Colors.blue),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              posL10n.receiptLanguageTitle,
                              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      DropdownButtonFormField<String>(
                        value: settings.receiptLanguage,
                        isExpanded: true,
                        decoration: const InputDecoration(border: OutlineInputBorder()),
                        items: const [
                          DropdownMenuItem(value: 'si', child: Text('සිංහල (Sinhala) — Default', overflow: TextOverflow.ellipsis)),
                          DropdownMenuItem(value: 'en', child: Text('English', overflow: TextOverflow.ellipsis)),
                          DropdownMenuItem(value: 'ta', child: Text('தமிழ் (Tamil)', overflow: TextOverflow.ellipsis)),
                          DropdownMenuItem(value: 'bilingual', child: Text('ද්විභාෂා (Bilingual)', overflow: TextOverflow.ellipsis)),
                        ],
                        onChanged: (val) {
                          if (val != null) notifier.updateReceiptLanguage(val);
                        },
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 16),

                // Paper Size
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.print_outlined, size: 18, color: Colors.orange),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              posL10n.paperSizeTitle,
                              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      DropdownButtonFormField<String>(
                        value: settings.printerPaperSize,
                        isExpanded: true,
                        decoration: const InputDecoration(border: OutlineInputBorder()),
                        items: const [
                          DropdownMenuItem(value: '80mm', child: Text('80mm (Standard POS)', overflow: TextOverflow.ellipsis)),
                          DropdownMenuItem(value: '58mm', child: Text('58mm (Mobile Roll)', overflow: TextOverflow.ellipsis)),
                        ],
                        onChanged: (val) {
                          if (val != null) {
                            notifier.updatePrinterPaperSize(val);
                            notifier.updateReceiptPaper(widthMm: val == '58mm' ? 58.0 : 80.0, isCustom: false);
                          }
                        },
                      ),
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.tune_rounded, size: 16),
                        label: const Text('Margins, Fonts & Live Preview', style: TextStyle(fontSize: 12)),
                        onPressed: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const ReceiptPrintSettingsScreen(),
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ]),

          const SizedBox(height: 24),

          // 4. Field Visibility Switches Card
          _buildCard(cardBg, borderColor, [
            Text(
              'Visible Receipt Fields',
              style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.bold, fontSize: 16),
            ),
            const SizedBox(height: 4),
            Text(
              'Show or hide specific fields to match your retail business requirements',
              style: TextStyle(color: isDark ? Colors.white60 : Colors.grey.shade600, fontSize: 13),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 24,
              runSpacing: 8,
              children: [
                SizedBox(
                  width: 320,
                  child: SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Store Logo'),
                    subtitle: const Text('Print store logo at top of receipt'),
                    value: settings.showReceiptLogo,
                    activeThumbColor: AppTheme.primaryGreen,
                    onChanged: (val) => notifier.updateReceiptToggles(showLogo: val),
                  ),
                ),
                SizedBox(
                  width: 320,
                  child: SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('1D Barcode'),
                    subtitle: const Text('Print Code128 barcode at bottom'),
                    value: settings.showReceiptBarcode,
                    activeThumbColor: AppTheme.primaryGreen,
                    onChanged: (val) => notifier.updateReceiptToggles(showBarcode: val),
                  ),
                ),
                SizedBox(
                  width: 320,
                  child: SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Standard Price (සදාන් මිල)'),
                    subtitle: const Text('Show original / gross item price'),
                    value: settings.showReceiptStandardPrice,
                    activeThumbColor: AppTheme.primaryGreen,
                    onChanged: (val) => notifier.updateReceiptToggles(showStandardPrice: val),
                  ),
                ),
                SizedBox(
                  width: 320,
                  child: SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Our Price (අපේ මිල)'),
                    subtitle: const Text('Show discounted sale price'),
                    value: settings.showReceiptOurPrice,
                    activeThumbColor: AppTheme.primaryGreen,
                    onChanged: (val) => notifier.updateReceiptToggles(showOurPrice: val),
                  ),
                ),
                SizedBox(
                  width: 320,
                  child: SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Customer Savings (සම්පූර්ණ ලාභය)'),
                    subtitle: const Text('Display customer profit / total savings breakdown'),
                    value: settings.showReceiptDiscount,
                    activeThumbColor: AppTheme.primaryGreen,
                    onChanged: (val) => notifier.updateReceiptToggles(showDiscount: val),
                  ),
                ),
                SizedBox(
                  width: 320,
                  child: SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Tax (VAT) Breakdown'),
                    subtitle: const Text('Show tax breakdown when applicable'),
                    value: settings.showReceiptTax,
                    activeThumbColor: AppTheme.primaryGreen,
                    onChanged: (val) => notifier.updateReceiptToggles(showTax: val),
                  ),
                ),
                SizedBox(
                  width: 320,
                  child: SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Payment & Change Details'),
                    subtitle: const Text('Show cash received & change returned'),
                    value: settings.showReceiptPaymentDetails,
                    activeThumbColor: AppTheme.primaryGreen,
                    onChanged: (val) => notifier.updateReceiptToggles(showPaymentDetails: val),
                  ),
                ),
                SizedBox(
                  width: 320,
                  child: SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Cashier Name'),
                    subtitle: const Text('Show cashier / operator name on slip'),
                    value: settings.showReceiptCashier,
                    activeThumbColor: AppTheme.primaryGreen,
                    onChanged: (val) => notifier.updateReceiptToggles(showCashier: val),
                  ),
                ),
                SizedBox(
                  width: 320,
                  child: SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Customer Details'),
                    subtitle: const Text('Show customer name and telephone'),
                    value: settings.showReceiptCustomer,
                    activeThumbColor: AppTheme.primaryGreen,
                    onChanged: (val) => notifier.updateReceiptToggles(showCustomer: val),
                  ),
                ),
              ],
            ),
          ]),

          const SizedBox(height: 24),

          // 5. Sensitive Merchant Internal Margins Card
          _buildCard(cardBg, borderColor, [
            Container(
              margin: const EdgeInsets.only(bottom: 16),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.amber.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.amber.shade300),
              ),
              child: Row(
                children: [
                  Icon(Icons.shield_outlined, color: Colors.amber.shade900, size: 22),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Sensitive Merchant Margins: Keep disabled for customer receipts. Only enable for internal back-office audit slips.',
                      style: TextStyle(fontSize: 13, color: Colors.amber.shade900, fontWeight: FontWeight.w500),
                    ),
                  ),
                ],
              ),
            ),
            Wrap(
              spacing: 24,
              children: [
                SizedBox(
                  width: 320,
                  child: SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Show Cost Price (ගැනුම් මිල)'),
                    subtitle: const Text('Print product cost price per item'),
                    value: settings.showReceiptCostPrice,
                    activeThumbColor: Colors.amber.shade800,
                    onChanged: (val) => notifier.updateReceiptToggles(showCostPrice: val),
                  ),
                ),
                SizedBox(
                  width: 320,
                  child: SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Show Business Profit (ව්‍යාපාරික ලාභය)'),
                    subtitle: const Text('Print business margin on receipt'),
                    value: settings.showReceiptProfit,
                    activeThumbColor: Colors.amber.shade800,
                    onChanged: (val) => notifier.updateReceiptToggles(showProfit: val),
                  ),
                ),
              ],
            ),
          ]),

          const SizedBox(height: 24),

          // 6. Test Print Button
          ElevatedButton.icon(
            onPressed: () => _previewReceipt(settings),
            icon: const Icon(Icons.print_rounded, color: Colors.white),
            label: const Text('Preview & Test Print Receipt', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15)),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryGreen,
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
          const SizedBox(height: 40),
        ],
      ),
    );
  }

  // ==========================================
  // TAB 1: PRINTERS & HARDWARE
  // ==========================================
  Widget _buildPrintersTab(Color cardBg, Color borderColor, bool isDark) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildTabHeader('Printers & POS Hardware', 'Thermal receipt printer (58mm/80mm), cash drawer & auto-print'),
          const SizedBox(height: 24),
          _buildCard(cardBg, borderColor, [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Thermal Paper Width & Receipt Margins', style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.bold, fontSize: 15)),
                      const SizedBox(height: 4),
                      Text(
                        'Supports 80mm, 58mm & custom roll widths with mm margins, font scaling, and zero A4 paper waste',
                        style: TextStyle(fontSize: 13, color: isDark ? Colors.white60 : Colors.black54),
                      ),
                    ],
                  ),
                ),
                FilledButton.icon(
                  icon: const Icon(Icons.tune_rounded, size: 16),
                  label: const Text('Print Settings & Live Roll Preview'),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.primaryGreen,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  ),
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const ReceiptPrintSettingsScreen(),
                      ),
                    );
                  },
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                _buildPaperSizeOption('80mm (Standard POS)', '80mm', settings.printerPaperSize == '80mm' && !settings.isCustomPaperWidth, () {
                  notifier.updatePrinterPaperSize('80mm');
                  notifier.updateReceiptPaper(widthMm: 80.0, isCustom: false);
                }),
                const SizedBox(width: 16),
                _buildPaperSizeOption('58mm (Compact Mobile)', '58mm', settings.printerPaperSize == '58mm' && !settings.isCustomPaperWidth, () {
                  notifier.updatePrinterPaperSize('58mm');
                  notifier.updateReceiptPaper(widthMm: 58.0, isCustom: false);
                }),
                if (settings.isCustomPaperWidth) ...[
                  const SizedBox(width: 16),
                  _buildPaperSizeOption('Custom (${settings.effectivePaperWidthMm.toInt()}mm)', 'custom', true, () {}),
                ],
              ],
            ),
            const SizedBox(height: 24),
            const Divider(),
            const SizedBox(height: 16),

            Text('Printer Connection Type', style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.bold, fontSize: 15)),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              value: settings.printerConnectionType,
              decoration: const InputDecoration(border: OutlineInputBorder()),
              items: const [
                DropdownMenuItem(value: 'system', child: Text('Direct Windows / USB Thermal Printer (Silent — No Print Dialog)')),
                DropdownMenuItem(value: 'network', child: Text('Network / LAN ESC-POS Thermal Printer (Ethernet/WiFi IP)')),
                DropdownMenuItem(value: 'bluetooth', child: Text('Bluetooth ESC-POS Printer (Mobile / Fallback)')),
              ],
              onChanged: (val) {
                if (val != null) notifier.updatePrinterConnectionType(val);
              },
            ),
            if (settings.printerConnectionType != 'network') ...[
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String?>(
                      value: _systemPrinters.any((p) => p.name == settings.selectedPrinterName)
                          ? settings.selectedPrinterName
                          : null,
                      decoration: const InputDecoration(
                        labelText: 'Installed POS / Windows Thermal Printer',
                        border: OutlineInputBorder(),
                        helperText: 'Receipts print directly to this printer without opening the Windows print dialog',
                      ),
                      items: [
                        const DropdownMenuItem<String?>(
                          value: null,
                          child: Text('Windows Default Printer (Auto Silent Direct Print)'),
                        ),
                        ..._systemPrinters.map((p) => DropdownMenuItem<String?>(
                          value: p.name,
                          child: Text('${p.name}${p.isDefault ? ' (Default)' : ''}'),
                        )),
                      ],
                      onChanged: (val) {
                        if (settings.printerConnectionType != 'system') {
                          notifier.updatePrinterConnectionType('system');
                        }
                        notifier.updateSelectedPrinterName(val);
                      },
                    ),
                  ),
                  const SizedBox(width: 12),
                  IconButton.outlined(
                    tooltip: 'Refresh Printers',
                    icon: _loadingPrinters
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.refresh_rounded),
                    onPressed: _loadSystemPrinters,
                  ),
                ],
              ),
            ],
            if (settings.printerConnectionType == 'network') ...[
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: TextField(
                      controller: _printerIpCtrl,
                      decoration: const InputDecoration(labelText: 'Printer IP Address (e.g. 192.168.1.100)', border: OutlineInputBorder()),
                      onChanged: (val) => notifier.updatePrinterNetworkConfig(ip: val, port: int.tryParse(_printerPortCtrl.text) ?? 9100),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    flex: 1,
                    child: TextField(
                      controller: _printerPortCtrl,
                      decoration: const InputDecoration(labelText: 'Port', border: OutlineInputBorder()),
                      onChanged: (val) => notifier.updatePrinterNetworkConfig(ip: _printerIpCtrl.text, port: int.tryParse(val) ?? 9100),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 24),
            const Divider(),
            const SizedBox(height: 16),

            // Cash Drawer Hardware Connection Mode (Printer RJ11 vs USB Trigger COM Port)
            Text(
              settings.languageCode == 'si'
                  ? 'මුදල් ලාච්චුව සම්බන්ධ කර ඇති ආකාරය (Cash Drawer Connection)'
                  : 'Cash Drawer Hardware Connection',
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: DropdownButtonFormField<String>(
                    value: settings.cashDrawerTriggerType == 'com_port' ? 'com_port' : 'printer',
                    decoration: InputDecoration(
                      labelText: settings.languageCode == 'si'
                          ? 'Cash Box Trigger ක්‍රමය'
                          : 'Cash Drawer Trigger Method',
                      border: const OutlineInputBorder(),
                      helperText: settings.cashDrawerTriggerType == 'com_port'
                          ? 'Direct USB Cash Drawer Trigger Adapter (BT-100U / Serial COM)'
                          : 'RJ11/RJ12 cable plugged into back of Thermal Receipt Printer (DK port)',
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: 'printer',
                        child: Text('Thermal Printer RJ11/DK Port (Recommended)'),
                      ),
                      DropdownMenuItem(
                        value: 'com_port',
                        child: Text('Direct USB Trigger Box (COM Port / BT-100U)'),
                      ),
                    ],
                    onChanged: (val) {
                      if (val != null) notifier.updateCashDrawerTriggerType(val);
                    },
                  ),
                ),
                if (settings.cashDrawerTriggerType == 'com_port') ...[
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: DropdownButtonFormField<String>(
                      value: const [
                        'AUTO',
                        'COM1',
                        'COM2',
                        'COM3',
                        'COM4',
                        'COM5',
                        'COM6',
                        'COM7',
                        'COM8',
                        'COM9',
                      ].contains(settings.cashDrawerComPort.toUpperCase())
                          ? settings.cashDrawerComPort.toUpperCase()
                          : 'AUTO',
                      decoration: const InputDecoration(
                        labelText: 'USB COM Port',
                        border: OutlineInputBorder(),
                        helperText: 'AUTO scans active COM ports',
                      ),
                      items: const [
                        DropdownMenuItem(value: 'AUTO', child: Text('AUTO (Auto-Detect)')),
                        DropdownMenuItem(value: 'COM1', child: Text('COM1')),
                        DropdownMenuItem(value: 'COM2', child: Text('COM2')),
                        DropdownMenuItem(value: 'COM3', child: Text('COM3')),
                        DropdownMenuItem(value: 'COM4', child: Text('COM4')),
                        DropdownMenuItem(value: 'COM5', child: Text('COM5')),
                        DropdownMenuItem(value: 'COM6', child: Text('COM6')),
                        DropdownMenuItem(value: 'COM7', child: Text('COM7')),
                        DropdownMenuItem(value: 'COM8', child: Text('COM8')),
                        DropdownMenuItem(value: 'COM9', child: Text('COM9')),
                      ],
                      onChanged: (val) {
                        if (val != null) notifier.updateCashDrawerComPort(val);
                      },
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 16),

            // Automation toggles
            SwitchListTile(
              title: Text(
                settings.languageCode == 'si'
                    ? 'Animations (චලන ප්‍රයෝග) සක්‍රීය කරන්න'
                    : 'Enable UI Animations & Motion Effects',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                settings.languageCode == 'si'
                    ? 'OFF කළහොත් සියලු screen transitions, hover scale සහ fly-to-cart animations නවත්වා වේගය වැඩි කරයි'
                    : 'Turn OFF to disable transitions, hover scaling, and fly-to-cart animations for maximum speed',
              ),
              value: settings.enableAnimations,
              onChanged: (val) => notifier.updateEnableAnimations(val),
            ),
            SwitchListTile(
              title: Text(
                settings.languageCode == 'si'
                    ? 'Hover Effects (මූසිකය ගෙන යාමේ ප්‍රයෝග) සක්‍රීය කරන්න'
                    : 'Enable Hover Effects (Highlight & Glow)',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                settings.languageCode == 'si'
                    ? 'OFF කළහොත් NavBar, POS භාණ්ඩ සහ Quick Items මත මූසිකය ගෙන යන විට highlight/zoom වීම නවතී'
                    : 'Turn OFF to disable mouse hover highlights, glows, and micro-scaling on NavBar, POS cards & Quick Items',
              ),
              value: settings.enableHoverEffects,
              onChanged: (val) => notifier.updateEnableHoverEffects(val),
            ),
            if (LaunchAtStartupService.instance.isSupported)
              _LaunchAtStartupTile(isSi: settings.languageCode == 'si'),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.push_pin_rounded, color: AppTheme.primaryGreen),
              title: Text(
                settings.languageCode == 'si'
                    ? 'POS ඉක්මන් භාණ්ඩ (Quick Products)'
                    : 'POS Quick Products (Pinned Items)',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                settings.languageCode == 'si'
                    ? 'දැනට ${ref.watch(pinnedProductsProvider).length} ක් POS ඉක්මන් බඩු වලට දාලා ඇත — වෙනස් කිරීමට click කරන්න'
                    : '${ref.watch(pinnedProductsProvider).length} pinned — click to add or remove quick products',
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => _showQuickProductsManagerDialog(context, settings.languageCode == 'si'),
            ),
            SwitchListTile(
              title: Text(
                settings.languageCode == 'si'
                    ? 'තොග ඉවර වූ භාණ්ඩ Quick Pins වලින් ස්වයංක්‍රීයව ඉවත් කරන්න'
                    : 'Auto-Hide Out-of-Stock Items from Quick Pins',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                settings.languageCode == 'si'
                    ? 'ON නම් තොග 0 වූ විට භාණ්ඩය Quick Pins තීරුවෙන් ඉවත් වී නැවත තොග දැමූ විට ඉබේම පෙන්වයි • OFF නම් දිගටම තියේ'
                    : 'When ON, pinned products with 0 stock hide automatically and reappear once restocked • When OFF, they stay visible',
              ),
              value: settings.hideOutOfStockQuickPins,
              onChanged: (val) => notifier.updateHideOutOfStockQuickPins(val),
            ),
            SwitchListTile(
              title: Text(
                settings.languageCode == 'si'
                    ? 'බිල අවසන් වූ සැණින් Auto-Print කරන්න'
                    : 'Auto-Print Receipt on Sale Complete',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                settings.languageCode == 'si'
                    ? 'ගෙවීම තහවුරු කළ ගමන් සෑම බිලක්ම ස්වයංක්‍රීයව print වේ'
                    : 'Automatically triggers receipt print as soon as payment is confirmed',
              ),
              value: settings.autoPrintReceipt,
              onChanged: (val) => notifier.updateAutoPrintReceipt(val),
            ),
            SwitchListTile(
              title: Text(
                settings.languageCode == 'si'
                    ? 'බිල අවසන් කළ පසු "Sale Completed / Print" Popup එක මඟහරින්න (Fast Mode)'
                    : 'Skip "Sale Completed" Popup After Checkout (Fast Mode)',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                settings.languageCode == 'si'
                    ? 'Auto-Print ON නම් කෙලින්ම print වී අලුත් බිලට යයි — print screen එකට යන්න ඕන නෑ'
                    : 'Goes straight to a fresh bill after payment (prints silently if Auto-Print is ON)',
              ),
              value: settings.skipPostSaleDialog,
              onChanged: (val) => notifier.updateSkipPostSaleDialog(val),
            ),
            SwitchListTile(
              title: Text(
                settings.languageCode == 'si'
                    ? 'POS Cart හි "⚡ ඉක්මන් Cash (බිල Print නැතිව)" Button එක පෙන්වන්න'
                    : 'Show "Quick Cash (No Bill)" Express Button in POS Cart',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                settings.languageCode == 'si'
                    ? 'කුඩා බිල් print නොකර 1-click එකෙන් Cash complete කරන්න'
                    : 'Allows 1-tap cash checkout without printing or popup',
              ),
              value: settings.showQuickCashNoBillButton,
              onChanged: (val) => notifier.updateShowQuickCashNoBillButton(val),
            ),
            SwitchListTile(
              title: Text(
                settings.languageCode == 'si'
                    ? 'POS Cart හි "⚡ කෙටි බිල් (Quick Bills)" Mode එක පෙන්වන්න'
                    : 'Enable "⚡ Quick Bills" Multi-Group Mode in POS Cart',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                settings.languageCode == 'si'
                    ? 'ටොෆි, අයිස්ක්‍රීම් වගේ කෙටි බිල් කිහිපයක් පහළින් පහළට දාලා මාරු සල්ලි බේරා වෙන වෙනම බිල් විදිහට Save කරන්න'
                    : 'Stack multiple fast mini-bills with live change tracking, then save each group as a separate printable bill (No Print)',
              ),
              value: settings.showQuickBillsMode,
              onChanged: (val) => notifier.updateShowQuickBillsMode(val),
            ),
            SwitchListTile(
              title: Text(
                settings.languageCode == 'si'
                    ? 'POS Cart උඩින් කුඩා මුදල් Buttons (Quick Price Chips) පෙන්වන්න'
                    : 'Show 1-Tap Quick Price Chips in POS Cart',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                settings.languageCode == 'si'
                    ? 'ටොෆි/අයිස්ක්‍රීම් වැනි කුඩා මිල ගණන් 1-tap එකෙන් Cart එකට දාන්න'
                    : 'Show customizable small amount buttons above the POS cart',
              ),
              value: settings.showQuickItemChips,
              onChanged: (val) => notifier.updateShowQuickItemChips(val),
            ),
            if (settings.showQuickItemChips)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            settings.languageCode == 'si'
                                ? 'දැනට ඇති ගණන්:'
                                : 'Active Chips:',
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          for (final amt in settings.quickItemAmounts)
                            Chip(
                              label: Text(
                                'Rs.$amt',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              visualDensity: VisualDensity.compact,
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.edit_rounded, size: 16),
                      label: Text(
                        settings.languageCode == 'si'
                            ? 'ගණන් වෙනස් කරන්න'
                            : 'Customize Amounts',
                      ),
                      onPressed: () async {
                        final ctrl = TextEditingController(
                          text: settings.quickItemAmounts.join(', '),
                        );
                        final isSi = settings.languageCode == 'si';
                        final saved = await showDialog<List<int>>(
                          context: context,
                          builder: (dCtx) => AlertDialog(
                            title: Text(
                              isSi
                                  ? 'කුඩා මුදල් Buttons වෙනස් කරන්න'
                                  : 'Customize Quick Price Chips',
                            ),
                            content: SizedBox(
                              width: 380,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    isSi
                                        ? 'කැමති මුදල් ගණන් කොමා (,) වලින් වෙන් කර ලියන්න (උදා: 5, 10, 20, 50):'
                                        : 'Enter amounts separated by commas (e.g. 5, 10, 20, 50):',
                                    style: const TextStyle(fontSize: 12.5),
                                  ),
                                  const SizedBox(height: 10),
                                  TextField(
                                    controller: ctrl,
                                    autofocus: true,
                                    decoration: const InputDecoration(
                                      border: OutlineInputBorder(),
                                      hintText: '5, 10, 20, 50',
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            actions: [
                              TextButton(
                                onPressed: () =>
                                    Navigator.pop(dCtx, const [5, 10, 20, 50]),
                                child: Text(isSi ? 'Default (5,10,20,50)' : 'Reset Default'),
                              ),
                              TextButton(
                                onPressed: () => Navigator.pop(dCtx),
                                child: Text(isSi ? 'අවලංගු' : 'Cancel'),
                              ),
                              ElevatedButton(
                                onPressed: () {
                                  final parsed = ctrl.text
                                      .split(RegExp(r'[,\s]+'))
                                      .map((e) => int.tryParse(e.trim()))
                                      .whereType<int>()
                                      .where((v) => v > 0)
                                      .toSet()
                                      .toList();
                                  Navigator.pop(dCtx, parsed);
                                },
                                child: Text(isSi ? 'Save කරන්න' : 'Save'),
                              ),
                            ],
                          ),
                        );
                        ctrl.dispose();
                        if (saved != null && saved.isNotEmpty) {
                          await notifier.updateQuickItemAmounts(saved);
                        }
                      },
                    ),
                  ],
                ),
              ),
            SwitchListTile(
              title: const Text('Auto-Open Cash Drawer on Cash Payment', style: TextStyle(fontWeight: FontWeight.w600)),
              subtitle: const Text('Opens the cash drawer once when you select/enter the cash amount given (or when completing a cash sale)'),
              value: settings.autoOpenCashDrawerOnSaleComplete,
              onChanged: (val) => notifier.updateAutoOpenCashDrawerOnSaleComplete(val),
            ),
            SwitchListTile(
              title: const Text('Open Cash Drawer Immediately on Checkout Open (Optional)', style: TextStyle(fontWeight: FontWeight.w600)),
              subtitle: const Text('Opens the cash drawer as soon as the checkout dialog opens instead of waiting for cash amount selection'),
              value: settings.autoOpenCashDrawerOnCashStart,
              onChanged: (val) => notifier.updateAutoOpenCashDrawerOnCashStart(val),
            ),
            SwitchListTile(
              title: Text(
                settings.languageCode == 'si'
                    ? 'බාර්කෝඩ් Scan ශබ්ද සංඥා (POS Beep Sounds)'
                    : 'POS Barcode Scan Beep & Error Sounds',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                settings.languageCode == 'si'
                    ? 'බාර්කෝඩ් scan කළ විට සාර්ථක/වැරදි ශබ්ද සංඥාවක් නිකුත් කරයි'
                    : 'Plays audio feedback when a barcode scan succeeds or fails',
              ),
              value: PosSoundService.instance.isEnabled,
              onChanged: (val) async {
                await PosSoundService.instance.setEnabled(val);
                if (mounted) setState(() {});
              },
            ),
            const SizedBox(height: 24),

            // Test Buttons
            Row(
              children: [
                OutlinedButton.icon(
                  onPressed: () async {
                    try {
                      if (settings.printerConnectionType == 'network') {
                        final res = await PrintingService.instance.testNetworkPrinter(
                          ip: settings.printerIpAddress,
                          port: settings.printerPort,
                        );
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(res.message),
                              backgroundColor: res.success ? AppTheme.primaryGreen : Colors.red,
                            ),
                          );
                        }
                      } else {
                        final testSale = Sale(
                          billNumber: 'INV000001',
                          total: 145.0,
                          discount: 5.0,
                          itemsCount: 1,
                          paymentMethod: 'cash',
                          cashierName: 'Harshana',
                          customerName: 'Kusal Mendis',
                          customerPhone: '077 123 4567',
                          createdAt: DateTime.now(),
                          notes: 'Cash: 200.00\nChange: 55.00',
                        );
                        final sampleItems = [
                          SaleItem(
                            saleId: 0,
                            productId: 0,
                            productName: 'කිරි තේ (Milk Tea)',
                            quantity: 1,
                            unitPrice: 150.0,
                            costPrice: 85.0,
                            discount: 5.0,
                            total: 145.0,
                          ),
                        ];
                        await PrintingService.instance.printReceiptUnified(
                          testSale,
                          sampleItems,
                          settings,
                          cashReceived: 200.0,
                          change: 55.0,
                        );
                      }
                    } catch (e) {
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Test print failed: $e'), backgroundColor: Colors.red),
                        );
                      }
                    }
                  },
                  icon: const Icon(Icons.print_outlined),
                  label: const Text('Test Thermal Print'),
                ),
                const SizedBox(width: 16),
                OutlinedButton.icon(
                  onPressed: () async {
                    try {
                      final res = await CashDrawerService.instance.openCashDrawer(settings, isManual: true);
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(res.message),
                            backgroundColor: res.success ? AppTheme.primaryGreen : Colors.red,
                          ),
                        );
                      }
                    } catch (e) {
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Cash drawer error: $e'), backgroundColor: Colors.red),
                        );
                      }
                    }
                  },
                  icon: const Icon(Icons.point_of_sale_outlined),
                  label: const Text('Test Cash Drawer Kick'),
                ),
              ],
            ),
          ]),
        ],
      ),
    );
  }

  Widget _buildPaperSizeOption(String label, String value, bool isSelected, VoidCallback onTap) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: isSelected ? AppTheme.primaryGreen.withValues(alpha: 0.1) : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isSelected ? AppTheme.primaryGreen : Colors.grey.withValues(alpha: 0.3),
              width: isSelected ? 2 : 1,
            ),
          ),
          child: Row(
            children: [
              Icon(
                isSelected ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                color: isSelected ? AppTheme.primaryGreen : Colors.grey,
              ),
              const SizedBox(width: 12),
              Text(label, style: TextStyle(fontWeight: isSelected ? FontWeight.bold : FontWeight.w500)),
            ],
          ),
        ),
      ),
    );
  }

  // ==========================================
  // TAB 2: TAXES & CHARGES
  // ==========================================
  Widget _buildTaxesTab(Color cardBg, Color borderColor, bool isDark) {
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildTabHeader(
            'Sri Lanka VAT & Tax Configuration',
            'Configure VAT registration, TIN, 18% standard rate, pricing models (inclusive/exclusive), and invoice modes',
          ),
          const SizedBox(height: 24),

          // ─── CARD 1: SRI LANKA VAT SYSTEM ───
          _buildCard(cardBg, borderColor, [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: AppTheme.primaryGreen.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(Icons.account_balance_rounded, color: AppTheme.primaryGreen, size: 22),
                ),
                const SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Value Added Tax (VAT) System',
                      style: GoogleFonts.plusJakartaSans(fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                    Text(
                      'Compliant with Sri Lanka Inland Revenue Department (IRD) specifications',
                      style: TextStyle(fontSize: 12, color: isDark ? Colors.white60 : Colors.grey[600]),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 20),
            const Divider(height: 1),
            const SizedBox(height: 16),

            // VAT Enabled Toggle
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              activeColor: AppTheme.primaryGreen,
              title: const Text('Enable VAT / Tax System', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
              subtitle: const Text('Calculate and record VAT across product inventory, POS register, and receipts', style: TextStyle(fontSize: 12)),
              value: _isVatEnabled,
              onChanged: (val) => setState(() => _isVatEnabled = val),
            ),
            const SizedBox(height: 8),

            // VAT Registered Toggle
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              activeColor: AppTheme.primaryGreen,
              title: const Text('VAT Registered Business', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
              subtitle: const Text('Turn ON if business has an official VAT Registration Number from IRD', style: TextStyle(fontSize: 12)),
              value: _isVatRegistered,
              onChanged: (val) => setState(() => _isVatRegistered = val),
            ),
            const SizedBox(height: 16),

            // Tax Numbers Row
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _tinCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Taxpayer Identification Number (TIN)',
                      hintText: 'e.g. 102345678',
                      prefixIcon: Icon(Icons.badge_outlined, size: 20),
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: TextField(
                    controller: _vatNumberCtrl,
                    decoration: const InputDecoration(
                      labelText: 'VAT Registration Number',
                      hintText: 'e.g. 102345678-7000',
                      prefixIcon: Icon(Icons.receipt_long_outlined, size: 20),
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),

            // Default VAT Rate & Quick Selection Chips
            Text('Default VAT Rate (%)', style: TextStyle(fontWeight: FontWeight.w600, color: isDark ? Colors.white70 : const Color(0xFF334155))),
            const SizedBox(height: 8),
            Row(
              children: [
                SizedBox(
                  width: 180,
                  child: TextField(
                    controller: _defaultVatRateCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      hintText: '18.0',
                      suffixText: '%',
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (val) {
                      _taxRateCtrl.text = val;
                    },
                  ),
                ),
                const SizedBox(width: 16),
                Wrap(
                  spacing: 8,
                  children: [
                    ActionChip(
                      avatar: const Icon(Icons.flash_on_rounded, size: 14, color: AppTheme.primaryGreen),
                      label: const Text('18% (Standard Rate)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                      onPressed: () {
                        setState(() {
                          _defaultVatRateCtrl.text = '18.0';
                          _taxRateCtrl.text = '18.0';
                        });
                      },
                    ),
                    ActionChip(
                      label: const Text('0% (Zero-Rated)', style: TextStyle(fontSize: 12)),
                      onPressed: () {
                        setState(() {
                          _defaultVatRateCtrl.text = '0.0';
                          _taxRateCtrl.text = '0.0';
                        });
                      },
                    ),
                    ActionChip(
                      label: const Text('8% (Simplified)', style: TextStyle(fontSize: 12)),
                      onPressed: () {
                        setState(() {
                          _defaultVatRateCtrl.text = '8.0';
                          _taxRateCtrl.text = '8.0';
                        });
                      },
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 20),

            // Pricing Model (Inclusive vs Exclusive)
            Text('Pricing Architecture', style: TextStyle(fontWeight: FontWeight.w600, color: isDark ? Colors.white70 : const Color(0xFF334155))),
            const SizedBox(height: 8),
            Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: borderColor),
              ),
              child: Column(
                children: [
                  RadioListTile<String>(
                    activeColor: AppTheme.primaryGreen,
                    title: const Text('VAT-Inclusive Pricing (Recommended for Retail & Supermarkets)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                    subtitle: const Text('Catalog and shelf prices already include VAT. Tax is backed out cleanly without price inflation at checkout.', style: TextStyle(fontSize: 12)),
                    value: 'inclusive',
                    groupValue: _vatPricingType,
                    onChanged: (val) => setState(() => _vatPricingType = val ?? 'inclusive'),
                  ),
                  const Divider(height: 1),
                  RadioListTile<String>(
                    activeColor: AppTheme.primaryGreen,
                    title: const Text('VAT-Exclusive Pricing (Common for B2B & Wholesale)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                    subtitle: const Text('Shelf prices are net of tax. VAT is added on top at the register.', style: TextStyle(fontSize: 12)),
                    value: 'exclusive',
                    groupValue: _vatPricingType,
                    onChanged: (val) => setState(() => _vatPricingType = val ?? 'exclusive'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),

            // Default Invoice Printing Mode
            Text('Default Receipt / Invoice Mode', style: TextStyle(fontWeight: FontWeight.w600, color: isDark ? Colors.white70 : const Color(0xFF334155))),
            const SizedBox(height: 8),
            Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: borderColor),
              ),
              child: Column(
                children: [
                  RadioListTile<String>(
                    activeColor: AppTheme.primaryGreen,
                    title: const Text('Normal POS Receipt', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                    subtitle: const Text('Standard retail slip without mandatory tax invoice headers.', style: TextStyle(fontSize: 12)),
                    value: 'normal',
                    groupValue: _vatInvoiceMode,
                    onChanged: (val) => setState(() => _vatInvoiceMode = val ?? 'normal'),
                  ),
                  const Divider(height: 1),
                  RadioListTile<String>(
                    activeColor: AppTheme.primaryGreen,
                    title: const Text('Official VAT / Tax Invoice (IRD Compliant)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                    subtitle: const Text('Prints "TAX INVOICE", Business TIN, VAT Reg No, Customer TIN, and itemized VAT breakdown.', style: TextStyle(fontSize: 12)),
                    value: 'tax_invoice',
                    groupValue: _vatInvoiceMode,
                    onChanged: (val) => setState(() => _vatInvoiceMode = val ?? 'tax_invoice'),
                  ),
                ],
              ),
            ),
          ]),

          const SizedBox(height: 24),

          // ─── CARD 2: SERVICE CHARGE & INVENTORY LIMITS ───
          _buildCard(cardBg, borderColor, [
            Text('Service Charges & Stock Triggers', style: GoogleFonts.plusJakartaSans(fontSize: 15, fontWeight: FontWeight.bold)),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _serviceChargeCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'Default Service Charge Rate (%)',
                      hintText: '10.0',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _lowStockCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Low Stock Alert Threshold',
                            hintText: '10',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.done_all_rounded, size: 16),
                        label: const Text('Apply All'),
                        onPressed: () => MinStockSettingsDialog.show(context),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Builder(
              builder: (context) {
                final liveSettings = ref.watch(settingsProvider);
                final isSi = liveSettings.languageCode == 'si';
                return SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: liveSettings.allowNegativeStock,
                  onChanged: (v) async {
                    final messenger = ScaffoldMessenger.maybeOf(context);
                    await ref.read(settingsProvider.notifier).setAllowNegativeStock(v);
                    if (mounted && messenger != null) {
                      messenger.showSnackBar(
                        SnackBar(
                          content: Text(
                            v
                                ? (isSi
                                    ? 'Stock 0 වුණත් විකුණන්න අවසර දුන්නා (Negative stock enabled).'
                                    : 'Selling out-of-stock items enabled (stock can go negative).')
                                : (isSi
                                    ? 'Stock නැති භාණ්ඩ බිල් කිරීම නැවැත්තුවා (Strict stock check ON).'
                                    : 'Strict stock check enabled (out-of-stock sales blocked).'),
                          ),
                          duration: const Duration(seconds: 2),
                        ),
                      );
                    }
                  },
                  title: Text(
                    isSi
                        ? 'Stock 0 වුණත් විකුණන්න දෙන්න (Allow Negative Stock)'
                        : 'Allow Selling When Out of Stock (Negative Stock)',
                    style: GoogleFonts.notoSansSinhala(fontSize: 13.5, fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    isSi
                        ? 'සීනි, හාල් වගේ loose භාණ්ඩ වලට ON කරන්න — බිල නවතින්නේ නැහැ, stock එක negative වී GRN දාද්දී හරි ගණන හැදෙනවා.'
                        : 'Useful for loose items like sugar or rice — sales complete without blocking, and stock auto-adjusts when restocked.',
                    style: GoogleFonts.notoSansSinhala(fontSize: 12, color: Colors.grey),
                  ),
                );
              },
            ),
            const SizedBox(height: 16),
            ElevatedButton.icon(
              onPressed: () async {
                final notifier = ref.read(settingsProvider.notifier);
                final defaultVat = double.tryParse(_defaultVatRateCtrl.text.trim()) ?? 18.0;
                final sc = double.tryParse(_serviceChargeCtrl.text.trim()) ?? 0.0;
                final threshold = int.tryParse(_lowStockCtrl.text.trim()) ?? 10;

                await notifier.updateVatSettings(
                  isVatEnabled: _isVatEnabled,
                  isVatRegistered: _isVatRegistered,
                  taxIdentificationNumber: _tinCtrl.text.trim(),
                  vatRegistrationNumber: _vatNumberCtrl.text.trim(),
                  defaultVatRate: defaultVat,
                  vatPricingType: _vatPricingType,
                  vatInvoiceMode: _vatInvoiceMode,
                );
                await notifier.updateTaxRate(defaultVat);
                await notifier.updateServiceChargeRate(sc);
                await notifier.updateLowStockThreshold(threshold);

                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Tax and VAT configuration updated successfully!')),
                  );
                }
              },
              icon: const Icon(Icons.check_rounded, color: Colors.white),
              label: const Text('Save Tax / VAT Settings', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryGreen,
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 15),
              ),
            ),
          ]),
        ],
      ),
    );
  }

  // ==========================================
  // TAB 3: BUSINESS MODULES
  // ==========================================
  Widget _buildModulesTab(Color cardBg, Color borderColor, bool isDark) {
    final modules = ref.watch(businessModulesProvider);
    final notifier = ref.read(businessModulesProvider.notifier);

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildTabHeader('Business Modules & Custom Workflows', 'Activate specialized capabilities to tailor QuickBill to your business type'),
          const SizedBox(height: 24),
          _buildCard(cardBg, borderColor, [
            SwitchListTile(
              title: const Text('Product Inventory & Barcode POS', style: TextStyle(fontWeight: FontWeight.bold)),
              subtitle: const Text('Standard retail selling with stock counts, cost prices & barcode scanning'),
              value: modules.enableProducts,
              onChanged: (val) => notifier.toggleModule('module_products', val),
            ),
            const Divider(),
            SwitchListTile(
              title: const Text('Services Mode (Salon, Repair & Professional)', style: TextStyle(fontWeight: FontWeight.bold)),
              subtitle: const Text('Enables billing for time and service tasks without decrementing physical inventory'),
              value: modules.enableServices,
              onChanged: (val) => notifier.toggleModule('module_services', val),
            ),
            const Divider(),
            SwitchListTile(
              title: const Text('Appointment Scheduling Calendar', style: TextStyle(fontWeight: FontWeight.bold)),
              subtitle: const Text('Client booking calendar and direct conversion of appointments into POS invoices'),
              value: modules.enableAppointments,
              onChanged: modules.enableServices ? (val) => notifier.toggleModule('module_appointments', val) : null,
            ),
            const Divider(),
            SwitchListTile(
              title: const Text('Custom Tailoring / Job Orders', style: TextStyle(fontWeight: FontWeight.bold)),
              subtitle: const Text('Track custom tailoring measurements, repair job orders, deposits & delivery dates'),
              value: modules.enableCustomOrders,
              onChanged: (val) => notifier.toggleModule('module_custom_orders', val),
            ),
          ]),
        ],
      ),
    );
  }

  // ==========================================
  // TAB 4: CLOUD SYNC & DATA MANAGEMENT
  // ==========================================
  Widget _buildSyncTab(Color cardBg, Color borderColor, bool isDark) {
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildTabHeader('Cloud Sync & Data Exports', 'Real-time synchronization across devices and offline database backups'),
          const SizedBox(height: 24),
          _buildCard(cardBg, borderColor, [
            const FirebaseCloudConnectPanel(),
            const SizedBox(height: 16),
            // Link Mobile Number (SMS OTP) right inside Cloud Sync & Account
            if (DesktopAuthService.instance.isConnected)
              Builder(
                builder: (context) {
                  final liveSettings = ref.watch(settingsProvider);
                  final isSi = liveSettings.languageCode == 'si';
                  return Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppTheme.primaryGreen.withValues(alpha: 0.4)),
                    ),
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: AppTheme.primaryGreen.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(Icons.phone_android_rounded, color: AppTheme.primaryGreen, size: 21),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                isSi
                                    ? 'දුරකථන අංකය සම්බන්ධ කරන්න (SMS OTP Login)'
                                    : 'Link Mobile Number (SMS OTP Login)',
                                style: GoogleFonts.notoSansSinhala(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 14,
                                  color: isDark ? Colors.white : const Color(0xFF0F172A),
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                isSi
                                    ? 'Google / Email වෙනුවට ඉදිරියට Phone SMS OTP එකෙන්ම පිවිසීමට මෙම අංකය සම්බන්ධ කරන්න (දත්ත කිසිවක් නැති නොවේ).'
                                    : 'Make your Sri Lankan mobile number your primary SMS OTP login for this shop (0 data loss).',
                                style: const TextStyle(fontSize: 12, color: Colors.grey),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        ElevatedButton.icon(
                          onPressed: () async {
                            final messenger = ScaffoldMessenger.maybeOf(context);
                            final linked = await PhoneOtpDialog.showLink(
                              context,
                              isSi: isSi,
                              initialPhone: liveSettings.shopPhone,
                            );
                            if (linked != null && mounted) {
                              await ref.read(settingsProvider.notifier).updateShopPhone(linked);
                              messenger?.showSnackBar(
                                SnackBar(
                                  content: Text(
                                    isSi
                                        ? '✅ $linked සාර්ථකව ඔබේ ගිණුමට සම්බන්ධ කරන ලදී!'
                                        : '✅ $linked linked to your account!',
                                  ),
                                  backgroundColor: AppTheme.primaryGreen,
                                ),
                              );
                            }
                          },
                          icon: const Icon(Icons.sms_outlined, size: 17, color: Colors.white),
                          label: Text(
                            isSi ? 'Phone සම්බන්ධ කරන්න' : 'Link Phone',
                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.primaryGreen,
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            const SizedBox(height: 24),
            const Divider(),
            const SizedBox(height: 16),

            Text('Data Exports & Reports', style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.bold, fontSize: 15)),
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                OutlinedButton.icon(
                  onPressed: () async {
                    final branchId = ref.read(branchProvider).selectedBranch?.id ?? 1;
                    await ExportService.instance.exportSales(branchId);
                  },
                  icon: const Icon(Icons.table_chart_rounded),
                  label: const Text('Export Invoices (CSV)'),
                ),
                OutlinedButton.icon(
                  onPressed: () async {
                    final branchId = ref.read(branchProvider).selectedBranch?.id ?? 1;
                    await ExportService.instance.exportProducts(branchId);
                  },
                  icon: const Icon(Icons.inventory_rounded),
                  label: const Text('Export Inventory (CSV)'),
                ),
                OutlinedButton.icon(
                  onPressed: () async {
                    final branchId = ref.read(branchProvider).selectedBranch?.id ?? 1;
                    await ExportService.instance.exportCustomers(branchId);
                  },
                  icon: const Icon(Icons.people_alt_rounded),
                  label: const Text('Export Customers (CSV)'),
                ),
                OutlinedButton.icon(
                  onPressed: () async {
                    await BackupService.instance.createBackup(context);
                  },
                  icon: const Icon(Icons.save_rounded),
                  label: Text(
                    ref.watch(settingsProvider).languageCode == 'si'
                        ? 'SQLite Database Backup ගන්න (.db)'
                        : 'Backup SQLite Database (.db)',
                  ),
                ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.orange.shade700,
                    side: BorderSide(color: Colors.orange.withValues(alpha: 0.6)),
                  ),
                  onPressed: () async {
                    await BackupService.instance.restoreBackup(context);
                  },
                  icon: const Icon(Icons.restore_rounded),
                  label: Text(
                    ref.watch(settingsProvider).languageCode == 'si'
                        ? 'පරණ SQLite Database (.db) දාගන්න'
                        : 'Restore SQLite Database (.db)',
                  ),
                ),
              ],
            ),
          ]),
        ],
      ),
    );
  }

  // ==========================================
  // TAB 5: STAFF & PERMISSIONS
  // ==========================================
  Widget _buildStaffTab(Color cardBg, Color borderColor, bool isDark) {
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: _buildTabHeader('Staff & PIN Security', 'Select a staff member to configure their access, role presets, and PIN'),
              ),
              const SizedBox(width: 12),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  OutlinedButton.icon(
                    onPressed: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const AddEmployeeScreen()),
                      );
                    },
                    icon: const Icon(Icons.admin_panel_settings_outlined, size: 16),
                    label: const Text('Add with Permissions'),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton.icon(
                    onPressed: () => _openAddEmployeeDialog(context),
                    icon: const Icon(Icons.person_add_rounded, size: 16, color: Colors.white),
                    label: const Text('Add Staff Member', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                    style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryGreen),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 20),
          const DesktopStaffAccessView(embedded: true),
          const SizedBox(height: 24),
          _buildCashierSecurityCard(cardBg, borderColor, isDark),
        ],
      ),
    );
  }

  Widget _buildCashierSecurityCard(Color cardBg, Color borderColor, bool isDark) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final isSi = settings.languageCode == 'si';
    final capOptions = <double>[0, 5, 10, 15, 20, 50, 100];

    return _buildCard(cardBg, borderColor, [
      Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: Colors.amber.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(Icons.shield_rounded, color: Colors.amber, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isSi ? 'කැෂියර් ආරක්ෂාව සහ Owner PIN පාලනය' : 'Cashier Security & Owner PIN Controls',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                ),
                Text(
                  isSi
                      ? 'කැෂියර් වට්ටම් සීමා, ගත් මිල සැඟවීම සහ බිල් ඉවත් කිරීමේ Owner PIN අවසර පාලනය කරන්න'
                      : 'Limit cashier discounts, hide cost/profit margins, and protect bill voids with Owner PIN',
                  style: TextStyle(fontSize: 12, color: isDark ? Colors.white60 : Colors.black54),
                ),
              ],
            ),
          ),
          OutlinedButton.icon(
            icon: const Icon(Icons.vpn_key_rounded, size: 15),
            label: Text(isSi ? 'Owner PIN වෙනස් කරන්න' : 'Change Owner PIN'),
            onPressed: () {
              final ctrl = TextEditingController();
              showDialog(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: Text(isSi ? 'Owner PIN වෙනස් කරන්න' : 'Change Owner PIN'),
                  content: TextField(
                    controller: ctrl,
                    obscureText: true,
                    autofocus: true,
                    maxLength: 6,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      counterText: '',
                      labelText: isSi ? 'අලුත් PIN අංකය (ඉලක්කම් 4-6)' : 'New PIN (4-6 digits)',
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
                    ElevatedButton(
                      onPressed: () async {
                        final newPin = ctrl.text.trim();
                        if (RegExp(r'^\d{4,6}$').hasMatch(newPin)) {
                          await notifier.setCashierSecurity(ownerSecurityPin: newPin);
                          // Also keep the Shop Owner employee record PIN in sync
                          final employees = ref.read(employeeListProvider).valueOrNull ?? const <Employee>[];
                          for (final emp in employees) {
                            if (emp.isAdmin) {
                              await ref.read(employeeListProvider.notifier).updateEmployee(
                                emp.copyWith(
                                  pin: Employee.hashPin(newPin),
                                  updatedAt: DateTime.now(),
                                ),
                              );
                            }
                          }
                          if (ctx.mounted) Navigator.pop(ctx);
                          if (mounted) {
                            ScaffoldMessenger.of(this.context).showSnackBar(
                              SnackBar(
                                content: Text(isSi ? 'Owner PIN සාර්ථකව යාවත්කාලීන විය.' : 'Owner PIN updated.'),
                                backgroundColor: AppTheme.primaryGreen,
                              ),
                            );
                          }
                        }
                      },
                      child: const Text('Save PIN'),
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
      const SizedBox(height: 16),
      const Divider(),
      const SizedBox(height: 12),
      Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isSi ? 'කැෂියර්ට දිය හැකි උපරිම වට්ටම (%)' : 'Max Cashier Discount Limit (%)',
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                ),
                Text(
                  isSi
                      ? 'මෙම සීමාව ඉක්මවා වට්ටම් දෙන විට Owner PIN ඉල්ලයි (100% = සීමාවක් නැත)'
                      : 'Discounts above this percentage require Owner PIN approval (100% = unlimited)',
                  style: TextStyle(fontSize: 12, color: isDark ? Colors.white60 : Colors.black54),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Wrap(
            spacing: 6,
            children: capOptions.map((pct) {
              final selected = (settings.maxCashierDiscountPercent - pct).abs() < 0.1;
              return ChoiceChip(
                label: Text(pct == 100 ? (isSi ? 'සීමා නැත' : 'Unlimited') : '${pct.toInt()}%'),
                selected: selected,
                selectedColor: AppTheme.primaryGreen.withValues(alpha: 0.2),
                onSelected: (_) => notifier.setCashierSecurity(maxCashierDiscountPercent: pct),
              );
            }).toList(),
          ),
        ],
      ),
      const SizedBox(height: 10),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(
          isSi ? 'කැෂියර්ට ගත් මිල (Cost Price) සහ ලාභය හංගන්න' : 'Hide Cost Price & Stock Valuation from Cashiers',
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          isSi
              ? 'Staff / Cashier ගිණුමෙන් ලොග් වූ විට තොග වටිනාකම සහ ගත් මිල ••• ලෙස සඟවයි'
              : 'Masks cost prices and inventory cost valuation when logged in as Staff/Cashier',
        ),
        value: settings.hideCostPriceFromCashier,
        onChanged: (v) => notifier.setCashierSecurity(hideCostPriceFromCashier: v),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(
          isSi ? 'බිල සම්පූර්ණයෙන් ඉවත් කිරීමට Owner PIN අනිවාර්ය කරන්න' : 'Require Owner PIN to Clear / Void Bill',
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          isSi
              ? 'කැෂියර් කෙනෙක් Clear All ඔබා බිල ඉවත් කිරීමට පෙර Owner PIN අනුමැතිය ඉල්ලයි'
              : 'Requires Owner PIN before a cashier can clear or void an active cart',
        ),
        value: settings.requireOwnerPinForVoid,
        onChanged: (v) => notifier.setCashierSecurity(requireOwnerPinForVoid: v),
      ),
    ]);
  }

  void _openAddEmployeeDialog(BuildContext context) {
    final nameCtrl = TextEditingController();
    final pinCtrl = TextEditingController();
    EmployeeRole role = EmployeeRole.staff;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setSt) => AlertDialog(
          title: const Text('Add Staff Member'),
          content: SizedBox(
            width: 400,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SinglishTextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Staff Name', border: OutlineInputBorder())),
                const SizedBox(height: 14),
                TextField(
                  controller: pinCtrl,
                  keyboardType: TextInputType.number,
                  obscureText: true,
                  maxLength: 4,
                  decoration: const InputDecoration(labelText: '4-Digit Login PIN', border: OutlineInputBorder()),
                ),
                const SizedBox(height: 14),
                DropdownButtonFormField<EmployeeRole>(
                  value: role,
                  decoration: const InputDecoration(labelText: 'Role', border: OutlineInputBorder()),
                  items: const [
                    DropdownMenuItem(value: EmployeeRole.staff, child: Text('Cashier / Staff (POS Sales & Receipts)')),
                    DropdownMenuItem(value: EmployeeRole.owner, child: Text('Store Owner / Administrator (Full Access)')),
                  ],
                  onChanged: (val) {
                    if (val != null) setSt(() => role = val);
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                final name = nameCtrl.text.trim();
                final pin = pinCtrl.text.trim();
                if (name.isEmpty || pin.length != 4) return;

                final branchId = ref.read(branchProvider).selectedBranch?.id ?? 1;
                final newEmp = Employee(
                  branchId: branchId,
                  name: name,
                  pin: Employee.hashPin(pin),
                  role: role,
                  status: EmployeeStatus.active,
                  createdAt: DateTime.now(),
                  updatedAt: DateTime.now(),
                );

                await ref.read(employeeListProvider.notifier).addEmployee(newEmp);
                if (ctx.mounted) Navigator.pop(ctx);
              },
              style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryGreen),
              child: const Text('Create Staff', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      ),
    );
  }

  void _confirmDeleteEmployee(BuildContext context, int id) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Staff Member'),
        content: const Text('Are you sure you want to remove this staff member?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(
            onPressed: () async {
              await ref.read(employeeListProvider.notifier).deleteEmployee(id);
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Delete', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
  }

  Widget _buildTabHeader(String title, String subtitle) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: GoogleFonts.plusJakartaSans(
            fontSize: 22,
            fontWeight: FontWeight.bold,
            color: isDark ? Colors.white : const Color(0xFF0F172A),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          subtitle,
          style: GoogleFonts.plusJakartaSans(
            fontSize: 14,
            color: isDark ? Colors.white60 : const Color(0xFF64748B),
          ),
        ),
      ],
    );
  }

  Widget _buildCard(Color cardBg, Color borderColor, List<Widget> children) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    );
  }

  Future<void> _previewReceipt(AppSettings settings) async {
    final sampleSale = Sale(
      billNumber: 'INV000001',
      total: 1450.0,
      discount: 50.0,
      itemsCount: 4,
      paymentMethod: 'cash',
      cashierName: 'Harshana',
      customerName: 'Kusal Mendis',
      customerPhone: '077 123 4567',
      createdAt: DateTime.now(),
      notes: 'Cash: 1500.00\nChange: 50.00',
    );

    final sampleItems = [
      SaleItem(
        saleId: 0,
        productId: 1,
        productName: 'ප්රීමා වෙජිටබල් ඔයිල් මිලි ලීටර් 100',
        quantity: 1,
        unitPrice: 420.0,
        costPrice: 380.0,
        discount: 20.0,
        total: 400.0,
      ),
      SaleItem(
        saleId: 0,
        productId: 2,
        productName: 'Egg Yellow food colour 28ml',
        quantity: 2,
        unitPrice: 125.0,
        costPrice: 90.0,
        discount: 0.0,
        total: 250.0,
      ),
      SaleItem(
        saleId: 0,
        productId: 3,
        productName: 'කිරිපිටි',
        quantity: 1,
        unitPrice: 480.0,
        costPrice: 420.0,
        discount: 30.0,
        total: 450.0,
      ),
      SaleItem(
        saleId: 0,
        productId: 4,
        productName: 'Rice 5kg',
        quantity: 1,
        unitPrice: 350.0,
        costPrice: 300.0,
        discount: 0.0,
        total: 350.0,
      ),
    ];

    await ReceiptPreviewDialog.show(
      context,
      sale: sampleSale,
      items: sampleItems,
      settings: settings,
      cashReceived: 1500.0,
      change: 50.0,
    );
  }

  Widget _buildDesktopTemplateCard({
    required String title,
    required String subtitle,
    required String badgeText,
    required Color badgeColor,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: isSelected ? AppTheme.primaryGreen.withValues(alpha: 0.08) : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isSelected ? AppTheme.primaryGreen : Colors.grey.shade300,
            width: isSelected ? 2 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  isSelected ? Icons.radio_button_checked : Icons.radio_button_off,
                  color: isSelected ? AppTheme.primaryGreen : Colors.grey,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                      color: isSelected ? AppTheme.primaryGreen : null,
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: badgeColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    badgeText,
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      color: badgeColor,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.only(left: 28),
              child: Text(
                subtitle,
                style: const TextStyle(fontSize: 12, color: Colors.grey),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ==========================================
  // TAB 6: SYSTEM & AUTOMATIC UPDATES
  // ==========================================
  Widget _buildDeveloperSeasonCard(Color cardBg, Color borderColor, bool isDark) {
    final override = ref.watch(seasonalThemeOverrideProvider);
    final active = SeasonalThemeService.resolve(override: override);

    Widget seasonChip(String label, String? emoji, RetailSeasonId? value, Color accent) {
      final isSelected = override == value;
      return ChoiceChip(
        selected: isSelected,
        selectedColor: accent.withValues(alpha: 0.25),
        side: BorderSide(color: isSelected ? accent : borderColor),
        label: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (emoji != null) ...[
              Text(emoji, style: const TextStyle(fontSize: 14)),
              const SizedBox(width: 6),
            ],
            Text(
              label,
              style: GoogleFonts.notoSansSinhala(
                fontSize: 12.5,
                fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                color: isSelected ? (isDark ? Colors.white : const Color(0xFF0F172A)) : null,
              ),
            ),
          ],
        ),
        onSelected: (_) {
          ref.read(seasonalThemeOverrideProvider.notifier).state = value;
        },
      );
    }

    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: active.primaryAccent.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: active.primaryAccent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(Icons.developer_mode_rounded, color: active.primaryAccent, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Developer Options — Seasonal Effects Preview',
                      style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.bold, fontSize: 16),
                    ),
                    Text(
                      'Debug builds only (hidden in customer releases). Tap any season to preview live ambient effects across the entire POS.',
                      style: GoogleFonts.inter(fontSize: 12, color: Colors.grey),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              seasonChip('Auto (Today)', '🗓️', null, AppTheme.primaryGreen),
              seasonChip('Christmas (Snow)', '🎄', RetailSeasonId.christmas, SeasonalThemeService.christmas.primaryAccent),
              seasonChip('New Year (Sparkles)', '✨', RetailSeasonId.newYear, SeasonalThemeService.newYear.primaryAccent),
              seasonChip('Avurudu (Petals)', '🌞', RetailSeasonId.avurudu, SeasonalThemeService.avurudu.primaryAccent),
              seasonChip('Vesak / Poson (Lanterns)', '🪔', RetailSeasonId.vesakPoson, SeasonalThemeService.vesakPoson.primaryAccent),
              seasonChip('Deepavali (Sparks)', '🪔', RetailSeasonId.deepavali, SeasonalThemeService.deepavali.primaryAccent),
              seasonChip('Off (Normal)', '🚫', RetailSeasonId.none, Colors.grey),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSystemUpdateTab(Color cardBg, Color borderColor, bool isDark) {
    return FutureBuilder<PackageInfo>(
      future: PackageInfo.fromPlatform(),
      builder: (context, snapshot) {
        final version = snapshot.data?.version ?? '1.0.7';
        final buildNumber = snapshot.data?.buildNumber ?? '11';
        final updateLogPath = WindowsUpdateService.instance.getUpdateLogPath();

        return ListView(
          children: [
            Text(
              'System & Automatic Updates',
              style: GoogleFonts.plusJakartaSans(
                fontSize: 22,
                fontWeight: FontWeight.bold,
                color: isDark ? Colors.white : const Color(0xFF0F172A),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Manage application versioning, check for Windows updates, and view system logs.',
              style: GoogleFonts.inter(fontSize: 13, color: Colors.grey),
            ),
            const SizedBox(height: 24),

            // Developer Options Card (Debug builds ONLY — hidden in customer release builds)
            if (kDebugMode) ...[
              _buildDeveloperSeasonCard(cardBg, borderColor, isDark),
              const SizedBox(height: 20),
            ],

            // Card 1: Application Version & Updates
            Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: cardBg,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: borderColor),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: AppTheme.primaryGreen.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(Icons.system_update_rounded, color: AppTheme.primaryGreen, size: 24),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'QuickBill POS — Windows Edition',
                              style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.bold, fontSize: 16),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Installed Version: v$version (Build $buildNumber)',
                              style: GoogleFonts.inter(fontSize: 13, color: Colors.grey),
                            ),
                          ],
                        ),
                      ),
                      ElevatedButton.icon(
                        onPressed: _isCheckingUpdate
                            ? null
                            : () async {
                                setState(() => _isCheckingUpdate = true);
                                try {
                                  final info = await WindowsUpdateService.instance.checkForUpdate();
                                  if (!context.mounted) return;
                                  setState(() => _isCheckingUpdate = false);
                                  if (info.hasUpdate) {
                                    UpdateDialog.show(context, info);
                                  } else {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text('QuickBill is up to date! (v${info.currentVersion})'),
                                        backgroundColor: AppTheme.primaryGreen,
                                      ),
                                    );
                                  }
                                } catch (e) {
                                  if (!context.mounted) return;
                                  setState(() => _isCheckingUpdate = false);
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text('Update check failed: $e'),
                                      backgroundColor: Colors.red,
                                    ),
                                  );
                                }
                              },
                        icon: _isCheckingUpdate
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                                ),
                              )
                            : const Icon(Icons.refresh_rounded, size: 16),
                        label: Text(_isCheckingUpdate ? 'Checking...' : 'Check for Updates'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.primaryGreen,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  const Divider(),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      const Icon(Icons.shield_outlined, size: 18, color: Color(0xFF10B981)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Zero-Data-Loss Guarantee: Updates only overwrite application binaries in C:\\Program Files\\QuickBill POS. Your SQLite database, invoices, products, and user settings stored in %APPDATA% are strictly preserved.',
                          style: GoogleFonts.inter(fontSize: 12, color: const Color(0xFF10B981)),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),

            // Card 2: System Directories & Diagnostics
            Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: cardBg,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: borderColor),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('System Paths & Diagnostics', style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.bold, fontSize: 16)),
                  const SizedBox(height: 16),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.description_outlined, color: Colors.blueAccent),
                    title: const Text('Update Log File', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                    subtitle: SelectableText(updateLogPath, style: const TextStyle(fontSize: 12, color: Colors.grey)),
                  ),
                  const Divider(),
                  const ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.storage_rounded, color: Colors.amber),
                    title: Text('Local SQLite Database Directory', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                    subtitle: SelectableText('%APPDATA%\\quickbill\\databases\\quickbill.db', style: TextStyle(fontSize: 12, color: Colors.grey)),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),

            // Card 3: Account & Terminal Sign Out (Protected by typed confirmation)
            Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: cardBg,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.redAccent.withValues(alpha: 0.35)),
              ),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.redAccent.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.logout_rounded, color: Colors.redAccent, size: 22),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Sign Out / Disconnect Shop Account',
                          style: GoogleFonts.plusJakartaSans(
                            fontWeight: FontWeight.bold,
                            fontSize: 15,
                            color: Colors.redAccent,
                          ),
                        ),
                        const SizedBox(height: 2),
                        const Text(
                          'Unlinks this PC from the current shop account. Requires typing SIGN OUT to confirm.',
                          style: TextStyle(fontSize: 12, color: Colors.grey),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  OutlinedButton.icon(
                    onPressed: () => _confirmTypedSignOut(context),
                    icon: const Icon(Icons.logout_rounded, size: 17, color: Colors.redAccent),
                    label: const Text(
                      'Sign Out',
                      style: TextStyle(color: Colors.redAccent, fontWeight: FontWeight.bold),
                    ),
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: Colors.redAccent),
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _confirmTypedSignOut(BuildContext context) async {
    final confirmCtrl = TextEditingController();
    bool canSignOut = false;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Confirm Sign Out'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Are you sure you want to disconnect this PC from the shop account?\n\nType SIGN OUT below to confirm:',
                style: TextStyle(fontSize: 13),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: confirmCtrl,
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: 'SIGN OUT',
                  border: OutlineInputBorder(),
                ),
                onChanged: (val) {
                  setDialogState(() {
                    canSignOut = val.trim().toUpperCase() == 'SIGN OUT';
                  });
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
              onPressed: canSignOut ? () => Navigator.pop(ctx, true) : null,
              child: const Text('Sign Out', style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      ),
    );

    Future.delayed(const Duration(milliseconds: 450), confirmCtrl.dispose);

    if (confirmed != true || !mounted) return;

    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('desktop_shop_uid');
    await prefs.remove('active_shop_uid');
    await prefs.remove('current_employee_id');
    await ref.read(currentEmployeeProvider.notifier).logout();
    await DesktopAuthService.instance.signOut();
    try {
      await AuthService.instance.signOut();
    } catch (_) {}

    if (context.mounted) {
      RestartWidget.restartApp(context);
    }
  }

  Future<void> _showQuickProductsManagerDialog(BuildContext context, bool isSi) async {
    final searchCtrl = TextEditingController();
    String query = '';

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => Consumer(
          builder: (ctx, dialogRef, _) {
            final products = dialogRef.watch(productsProvider).valueOrNull ?? const [];
            final pinnedIds = dialogRef.watch(pinnedProductsProvider);
            final highlights = dialogRef.watch(pinnedHighlightsProvider);
            final filtered = products.where((p) {
              if (query.isEmpty) return true;
              final q = query.toLowerCase();
              return p.name.toLowerCase().contains(q) ||
                  (p.nameSinhala?.toLowerCase().contains(q) ?? false) ||
                  (p.baseBarcode?.toLowerCase().contains(q) ?? false);
            }).toList();

            return AlertDialog(
              title: Text(isSi ? 'POS ඉක්මන් භාණ්ඩ (Quick Products)' : 'Manage POS Quick Products'),
              content: SizedBox(
                width: 480,
                height: 440,
                child: Column(
                  children: [
                    TextField(
                      controller: searchCtrl,
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search_rounded),
                        hintText: isSi ? 'භාණ්ඩය සොයන්න...' : 'Search product...',
                        border: const OutlineInputBorder(),
                        isDense: true,
                      ),
                      onChanged: (v) => setDialogState(() => query = v.trim()),
                    ),
                    const SizedBox(height: 10),
                    Expanded(
                      child: filtered.isEmpty
                          ? Center(
                              child: Text(
                                isSi ? 'භාණ්ඩ හමු නොවීය' : 'No products found',
                                style: const TextStyle(color: Colors.grey),
                              ),
                            )
                          : ListView.builder(
                              itemCount: filtered.length,
                              itemBuilder: (_, idx) {
                                final p = filtered[idx];
                                final pid = p.id;
                                final isPinned = pid != null && pinnedIds.contains(pid);
                                final highlightHex = pid != null ? highlights[pid] : null;
                                return ListTile(
                                  dense: true,
                                  leading: Checkbox(
                                    value: isPinned,
                                    activeColor: AppTheme.primaryGreen,
                                    onChanged: pid == null
                                        ? null
                                        : (_) => dialogRef
                                            .read(pinnedProductsProvider.notifier)
                                            .togglePin(pid),
                                  ),
                                  title: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                                  subtitle: Text('Rs. ${p.price.toStringAsFixed(2)}'),
                                  trailing: isPinned
                                      ? PopupMenuButton<int>(
                                          tooltip: isSi
                                              ? 'Highlight වර්ණය තෝරන්න'
                                              : 'Pick highlight color',
                                          onSelected: (val) {
                                            dialogRef
                                                .read(pinnedHighlightsProvider.notifier)
                                                .setHighlight(pid, val == -1 ? null : val);
                                          },
                                          itemBuilder: (_) => [
                                            PopupMenuItem<int>(
                                              enabled: false,
                                              height: 44,
                                              child: Builder(
                                                builder: (itemCtx) => Row(
                                                  mainAxisSize: MainAxisSize.min,
                                                  children: [
                                                    for (final hex in kQuickPinHighlightPalette)
                                                      Padding(
                                                        padding: const EdgeInsets.only(right: 6),
                                                        child: InkWell(
                                                          onTap: () {
                                                            dialogRef
                                                                .read(pinnedHighlightsProvider.notifier)
                                                                .setHighlight(pid, hex);
                                                            Navigator.pop(itemCtx);
                                                          },
                                                          borderRadius: BorderRadius.circular(14),
                                                          child: Container(
                                                            width: 22,
                                                            height: 22,
                                                            decoration: BoxDecoration(
                                                              color: Color(hex),
                                                              shape: BoxShape.circle,
                                                              border: Border.all(
                                                                color: highlightHex == hex
                                                                    ? Colors.black87
                                                                    : Colors.black26,
                                                                width: highlightHex == hex ? 2.2 : 1,
                                                              ),
                                                            ),
                                                            child: highlightHex == hex
                                                                ? const Icon(Icons.check, size: 12, color: Colors.white)
                                                                : null,
                                                          ),
                                                        ),
                                                      ),
                                                  ],
                                                ),
                                              ),
                                            ),
                                            if (highlightHex != null)
                                              PopupMenuItem<int>(
                                                value: -1,
                                                height: 36,
                                                child: Text(
                                                  isSi ? 'Highlight ඉවත් කරන්න' : 'Clear Highlight',
                                                  style: const TextStyle(fontSize: 12.5),
                                                ),
                                              ),
                                          ],
                                          icon: highlightHex != null
                                              ? Container(
                                                  width: 18,
                                                  height: 18,
                                                  decoration: BoxDecoration(
                                                    color: Color(highlightHex),
                                                    shape: BoxShape.circle,
                                                    border: Border.all(color: Colors.black26),
                                                  ),
                                                )
                                              : const Icon(Icons.palette_outlined, size: 20),
                                        )
                                      : null,
                                  onTap: pid == null
                                      ? null
                                      : () => dialogRef
                                          .read(pinnedProductsProvider.notifier)
                                          .togglePin(pid),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text(isSi ? 'වසන්න' : 'Done'),
                ),
              ],
            );
          },
        ),
      ),
    );
    Future.delayed(const Duration(milliseconds: 450), searchCtrl.dispose);
  }
}

class _LaunchAtStartupTile extends StatefulWidget {
  final bool isSi;
  const _LaunchAtStartupTile({required this.isSi});

  @override
  State<_LaunchAtStartupTile> createState() => _LaunchAtStartupTileState();
}

class _LaunchAtStartupTileState extends State<_LaunchAtStartupTile> {
  bool _enabled = false;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final enabled = await LaunchAtStartupService.instance.isEnabled();
    if (!mounted) return;
    setState(() {
      _enabled = enabled;
      _loading = false;
    });
  }

  Future<void> _toggle(bool value) async {
    setState(() => _loading = true);
    final ok = await LaunchAtStartupService.instance.setEnabled(value);
    if (!mounted) return;
    setState(() {
      if (ok) _enabled = value;
      _loading = false;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? (value
                  ? (widget.isSi
                      ? 'පරිගණකය Start වෙද්දී QuickBill auto-open වෙන්න සැකසුවා'
                      : 'QuickBill will now launch automatically at startup')
                  : (widget.isSi
                      ? 'Auto-launch අක්‍රීය කළා'
                      : 'Launch at startup disabled'))
              : (widget.isSi
                  ? 'සැකසුම වෙනස් කිරීම අසාර්ථකයි'
                  : 'Failed to update startup setting'),
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SwitchListTile(
      title: Text(
        widget.isSi
            ? 'පරිගණකය Start වෙද්දී Auto Open වෙන්න (Launch at Startup)'
            : 'Launch at Startup (Auto-Open on Boot)',
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        widget.isSi
            ? 'Windows / macOS PC එක ON කරද්දීම QuickBill POS ඉබේම විවෘත වේ'
            : 'Automatically start QuickBill POS when your computer boots',
      ),
      value: _enabled,
      onChanged: _loading ? null : _toggle,
    );
  }
}
