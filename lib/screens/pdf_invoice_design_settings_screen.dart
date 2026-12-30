import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/firestore_sync_service.dart';
import '../services/invoice_pdf_service.dart';
import '../widgets/app_lock_gate.dart';
import '../widgets/mnc_toggle_switch.dart';

class PdfInvoiceDesignSettingsScreen extends StatefulWidget {
  const PdfInvoiceDesignSettingsScreen({
    super.key,
  });

  @override
  State<PdfInvoiceDesignSettingsScreen> createState() =>
      _PdfInvoiceDesignSettingsScreenState();
}

class _PdfInvoiceDesignSettingsScreenState
    extends State<PdfInvoiceDesignSettingsScreen> {
  static const Color primaryRed = Color(0xFF0F172A);
  static const Color darkBlack = Color(0xFF0F172A);
  static const Color background = Color(0xFFF8FAFC);

  bool showLogo = true;
  bool showBusinessDetails = true;
  bool showGstDetails = true;
  bool showBankDetails = true;
  bool showSignature = true;
  bool showSeal = true;
  bool showFooter = true;
  String? _logoB64;
  String? _signatureB64;
  String? _sealB64;

  InvoicePdfTheme selectedTheme = InvoicePdfTheme.classic;
  int selectedAccentArgb = 0xFFB91C1C;
  bool defaultThermal58mm = false;
  bool isPreviewing = false;

  String footerText =
      'Thank you for your business.';

  bool isLoading = true;
  bool isSaving = false;

  final TextEditingController footerController =
      TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadSettings();
    FirestoreSyncService.instance.syncEventNotifier.addListener(_onRemoteSync);
  }

  void _onRemoteSync() {
    if (mounted && !isSaving) {
      _loadSettings();
    }
  }

  @override
  void dispose() {
    FirestoreSyncService.instance.syncEventNotifier
        .removeListener(_onRemoteSync);
    footerController.dispose();
    super.dispose();
  }

  Future<void> _loadSettings() async {
    try {
      final preferences =
          await SharedPreferences.getInstance();

      if (!mounted) return;

      final savedFooter =
          preferences.getString(
        'invoice_pdf_footer_text',
      );

      setState(() {
        selectedTheme = InvoicePdfTheme.fromId(
          preferences.getString(InvoicePdfService.prefThemeKey),
        );
        selectedAccentArgb =
            preferences.getInt(InvoicePdfService.prefAccentKey) ?? 0xFFB91C1C;
        defaultThermal58mm =
            preferences.getBool(InvoicePdfService.prefThermal58Key) ?? false;

        showLogo =
            preferences.getBool(
                  'invoice_pdf_show_logo',
                ) ??
                true;

        showBusinessDetails =
            preferences.getBool(
                  'invoice_pdf_show_business_details',
                ) ??
                true;

        showGstDetails =
            preferences.getBool(
                  'invoice_pdf_show_gst_details',
                ) ??
                true;

        showBankDetails =
            preferences.getBool(
                  'invoice_pdf_show_bank_details',
                ) ??
                true;

        showSignature =
            preferences.getBool(
                  'invoice_pdf_show_signature',
                ) ??
                true;

        showSeal =
            preferences.getBool(
                  InvoicePdfService.prefShowSealKey,
                ) ??
                true;

        _logoB64 = preferences.getString(InvoicePdfService.prefCustomLogoB64Key);
        _signatureB64 =
            preferences.getString(InvoicePdfService.prefCustomSignatureB64Key);
        _sealB64 = preferences.getString(InvoicePdfService.prefCustomSealB64Key);

        showFooter =
            preferences.getBool(
                  'invoice_pdf_show_footer',
                ) ??
                true;

        footerText =
            savedFooter ??
            'Thank you for your business.';

        footerController.text = footerText;

        isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        isLoading = false;
      });

      _showMessage(
        'Unable to load invoice design settings.',
      );
    }
  }

  Future<void> _saveSettings() async {
    setState(() {
      isSaving = true;
    });

    try {
      final preferences =
          await SharedPreferences.getInstance();

      await preferences.setString(
        InvoicePdfService.prefThemeKey,
        selectedTheme.id,
      );
      await preferences.setInt(
        InvoicePdfService.prefAccentKey,
        selectedAccentArgb,
      );
      await preferences.setBool(
        InvoicePdfService.prefThermal58Key,
        defaultThermal58mm,
      );

      await preferences.setBool(
        'invoice_pdf_show_logo',
        showLogo,
      );

      await preferences.setBool(
        'invoice_pdf_show_business_details',
        showBusinessDetails,
      );

      await preferences.setBool(
        'invoice_pdf_show_gst_details',
        showGstDetails,
      );

      await preferences.setBool(
        'invoice_pdf_show_bank_details',
        showBankDetails,
      );

      await preferences.setBool(
        'invoice_pdf_show_signature',
        showSignature,
      );

      await preferences.setBool(
        InvoicePdfService.prefShowSealKey,
        showSeal,
      );

      await preferences.setBool(
        'invoice_pdf_show_footer',
        showFooter,
      );

      await preferences.setString(
        'invoice_pdf_footer_text',
        footerController.text.trim(),
      );
      FirestoreSyncService.markAppSettingsDirtyAndSync();

      if (!mounted) return;

      setState(() {
        isSaving = false;
      });

      _showMessage(
        'PDF / Invoice Design settings saved successfully.',
      );
    } catch (e) {
      if (!mounted) return;

      setState(() {
        isSaving = false;
      });

      _showMessage(
        'Unable to save invoice design settings.',
      );
    }
  }

  Future<void> _resetSettings() async {
    if (isSaving) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          title: const Text(
            'Reset Invoice Design',
            style: TextStyle(
              fontWeight: FontWeight.bold,
            ),
          ),
          content: const Text(
            'Reset PDF / Invoice Design settings to the default values?',
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(
                  dialogContext,
                  false,
                );
              },
              child: const Text('CANCEL'),
            ),
            ElevatedButton(
              onPressed: () {
                Navigator.pop(
                  dialogContext,
                  true,
                );
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: primaryRed,
                foregroundColor: Colors.white,
              ),
              child: const Text('RESET'),
            ),
          ],
        );
      },
    );

    if (confirmed != true || !mounted) return;
    setState(() => isSaving = true);

    try {
      final preferences =
          await SharedPreferences.getInstance();

      await preferences.setString(
        InvoicePdfService.prefThemeKey,
        InvoicePdfTheme.classic.id,
      );
      await preferences.setInt(
        InvoicePdfService.prefAccentKey,
        0xFFB91C1C,
      );
      await preferences.setBool(
        InvoicePdfService.prefThermal58Key,
        false,
      );

      await preferences.setBool(
        'invoice_pdf_show_logo',
        true,
      );

      await preferences.setBool(
        'invoice_pdf_show_business_details',
        true,
      );

      await preferences.setBool(
        'invoice_pdf_show_gst_details',
        true,
      );

      await preferences.setBool(
        'invoice_pdf_show_bank_details',
        true,
      );

      await preferences.setBool(
        'invoice_pdf_show_signature',
        true,
      );

      await preferences.setBool(
        InvoicePdfService.prefShowSealKey,
        true,
      );

      await preferences.setBool(
        'invoice_pdf_show_footer',
        true,
      );

      await preferences.setString(
        'invoice_pdf_footer_text',
        'Thank you for your business.',
      );
      FirestoreSyncService.markAppSettingsDirtyAndSync();

      if (!mounted) return;

      setState(() {
        selectedTheme = InvoicePdfTheme.classic;
        selectedAccentArgb = 0xFFB91C1C;
        defaultThermal58mm = false;
        showLogo = true;
        showBusinessDetails = true;
        showGstDetails = true;
        showBankDetails = true;
        showSignature = true;
        showSeal = true;
        showFooter = true;
        footerText =
            'Thank you for your business.';
        footerController.text =
            footerText;
      });

      _showMessage(
        'Invoice design settings reset successfully.',
      );
    } catch (e) {
      if (!mounted) return;

      _showMessage(
        'Unable to reset invoice design settings.',
      );
    } finally {
      if (mounted) {
        setState(() => isSaving = false);
      }
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _previewSamplePdf({bool thermal = false}) async {
    if (isPreviewing) return;
    setState(() => isPreviewing = true);
    try {
      final footerText = footerController.text.trim();

      final sampleInvoice = <String, dynamic>{
        'invoice_number': 'PST-2026-0042',
        'invoice_date': DateTime.now().toIso8601String().split('T').first,
        'due_date': DateTime.now()
            .add(const Duration(days: 15))
            .toIso8601String()
            .split('T')
            .first,
        'doc_type': 'INVOICE',
        'gst_type': 'LOCAL',
        'gst_percent': 18.0,
        'subtotal': 10000.0,
        'cgst': 900.0,
        'sgst': 900.0,
        'igst': 0.0,
        'total': 11800.0,
        'paid_amount': 0.0,
        'payment_status': 'PENDING',
        'items': [
          {
            'service': 'GST Monthly Return Filing (GSTR-1 & 3B)',
            'description': 'Monthly reconciliation, ITC match & return filing',
            'sac_code': '998233',
            'quantity': 1.0,
            'unit': '1 Month',
            'rate': 4500.0,
            'subtotal': 4500.0,
          },
          {
            'service': 'Accounting & TDS Advisory Retainer',
            'description': 'Tally bookkeeping, 26AS review & quarterly 24Q/26Q',
            'sac_code': '998222',
            'quantity': 1.0,
            'unit': '1 Service',
            'rate': 5500.0,
            'subtotal': 5500.0,
          },
        ],
      };

      final sampleCustomer = <String, dynamic>{
        'business_name': 'Sri Murugan Agro Traders Pvt Ltd',
        'name': 'Karthikeyan S',
        'address': '42 Anna Salai, Ariyalur, Tamil Nadu - 621704',
        'mobile': '9876543210',
        'email': 'accounts@muruganagro.in',
        'gstin': '33AABCU9603R1ZM',
      };

      final bytes = thermal
          ? await InvoicePdfService.createThermalReceiptPdf(
              sampleInvoice,
              sampleCustomer,
              width58mm: defaultThermal58mm,
              showGstDetailsOverride: showGstDetails,
              showFooterOverride: showFooter,
              customFooterOverride: footerText,
            )
          : await InvoicePdfService.createPdf(
              sampleInvoice,
              sampleCustomer,
              themeOverride: selectedTheme,
              accentColorOverride: selectedAccentArgb,
              showLogoOverride: showLogo,
              showBusinessDetailsOverride: showBusinessDetails,
              showGstDetailsOverride: showGstDetails,
              showBankDetailsOverride: showBankDetails,
              showSignatureOverride: showSignature,
              showFooterOverride: showFooter,
              customFooterOverride: footerText,
            );

      await AppLockGate.runWithoutLock(
        () => Printing.layoutPdf(
          onLayout: (_) async => bytes,
          name: thermal
              ? 'Sample_POS_${defaultThermal58mm ? '58mm' : '80mm'}'
              : 'Sample_${selectedTheme.id}_Invoice',
        ),
      );
    } catch (e) {
      _showMessage('Preview failed: $e');
    } finally {
      if (mounted) setState(() => isPreviewing = false);
    }
  }

  Widget _themeSelectorSection() {
    final accent = Color(selectedAccentArgb);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.grey.shade200),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.035),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'INVOICE PDF THEMES (4 STYLES)',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: Colors.black54,
                  letterSpacing: 0.5,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  selectedTheme.label,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: accent,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: InvoicePdfTheme.values.length,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              crossAxisSpacing: 10,
              mainAxisSpacing: 10,
              mainAxisExtent: 162,
            ),
            itemBuilder: (_, idx) {
              final theme = InvoicePdfTheme.values[idx];
              final isSelected = theme == selectedTheme;
              return InkWell(
                onTap: () => setState(() => selectedTheme = theme),
                borderRadius: BorderRadius.circular(14),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? accent.withValues(alpha: 0.06)
                        : const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: isSelected ? accent : Colors.grey.shade300,
                      width: isSelected ? 1.8 : 1.0,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: _themeWireframe(theme, accent),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              theme.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: isSelected ? accent : darkBlack,
                              ),
                            ),
                          ),
                          if (isSelected)
                            Icon(Icons.check_circle_rounded,
                                size: 16, color: accent),
                        ],
                      ),
                      Text(
                        theme.subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10,
                          color: Colors.grey.shade600,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 16),
          const Text(
            'ACCENT COLOR PICKER',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.bold,
              color: Colors.black54,
              letterSpacing: 0.5,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: InvoicePdfService.accentPresets.map((preset) {
              final color = Color(preset.argb);
              final isSel = selectedAccentArgb == preset.argb;
              return Tooltip(
                message: preset.name,
                child: InkWell(
                  onTap: () => setState(() => selectedAccentArgb = preset.argb),
                  borderRadius: BorderRadius.circular(999),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 140),
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: isSel ? darkBlack : Colors.white,
                        width: isSel ? 2.5 : 1.5,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: color.withValues(alpha: 0.35),
                          blurRadius: isSel ? 8 : 3,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    child: isSel
                        ? const Icon(Icons.check_rounded,
                            color: Colors.white, size: 18)
                        : null,
                  ),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 16),
          const Text(
            'DEFAULT THERMAL POS RECEIPT WIDTH',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.bold,
              color: Colors.black54,
              letterSpacing: 0.5,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: ChoiceChip(
                  label: const SizedBox(
                    width: double.infinity,
                    child: Text('80mm Standard POS', textAlign: TextAlign.center),
                  ),
                  selected: !defaultThermal58mm,
                  selectedColor: accent.withValues(alpha: 0.14),
                  labelStyle: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: !defaultThermal58mm ? accent : darkBlack,
                  ),
                  onSelected: (_) => setState(() => defaultThermal58mm = false),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ChoiceChip(
                  label: const SizedBox(
                    width: double.infinity,
                    child: Text('58mm Mini POS', textAlign: TextAlign.center),
                  ),
                  selected: defaultThermal58mm,
                  selectedColor: accent.withValues(alpha: 0.14),
                  labelStyle: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: defaultThermal58mm ? accent : darkBlack,
                  ),
                  onSelected: (_) => setState(() => defaultThermal58mm = true),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: isPreviewing
                      ? null
                      : () => _previewSamplePdf(thermal: false),
                  icon: const Icon(Icons.visibility_rounded, size: 17),
                  label: const Text(
                    'Preview A4',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: accent,
                    side: BorderSide(color: accent),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: isPreviewing
                      ? null
                      : () => _previewSamplePdf(thermal: true),
                  icon: const Icon(Icons.receipt_long_rounded, size: 17),
                  label: Text(
                    'Preview ${defaultThermal58mm ? '58mm' : '80mm'}',
                    style: const TextStyle(
                        fontWeight: FontWeight.w700, fontSize: 12.5),
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: darkBlack,
                    side: BorderSide(color: Colors.grey.shade400),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _themeWireframe(InvoicePdfTheme theme, Color accent) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: theme == InvoicePdfTheme.gstCompact
              ? accent.withValues(alpha: 0.7)
              : Colors.grey.shade300,
          width: theme == InvoicePdfTheme.gstCompact ? 1.3 : 0.8,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (theme == InvoicePdfTheme.classic) ...[
            Row(
              children: [
                Expanded(child: Container(height: 4, color: darkBlack)),
                Container(width: 24, height: 4, color: accent),
              ],
            ),
            const SizedBox(height: 5),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Container(width: 42, height: 6, color: darkBlack),
                Container(width: 26, height: 6, color: accent),
              ],
            ),
          ] else if (theme == InvoicePdfTheme.modern) ...[
            Container(
              height: 16,
              padding: const EdgeInsets.symmetric(horizontal: 4),
              decoration: BoxDecoration(
                color: accent,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Container(width: 38, height: 5, color: Colors.white),
                  Container(
                    width: 20,
                    height: 8,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ],
              ),
            ),
          ] else if (theme == InvoicePdfTheme.minimal) ...[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Container(width: 40, height: 5, color: darkBlack),
                Container(width: 26, height: 5, color: accent),
              ],
            ),
            const SizedBox(height: 3),
            Container(height: 1.5, color: accent),
          ] else ...[
            Container(
              height: 10,
              color: accent.withValues(alpha: 0.18),
              alignment: Alignment.centerLeft,
              padding: const EdgeInsets.only(left: 4),
              child: Container(width: 34, height: 4, color: accent),
            ),
            const SizedBox(height: 3),
            Row(
              children: [
                Expanded(
                  child: Container(height: 8, color: Colors.grey.shade200),
                ),
                const SizedBox(width: 3),
                Expanded(
                  child: Container(height: 8, color: Colors.grey.shade200),
                ),
              ],
            ),
          ],
          const Spacer(),
          Container(
            height: 8,
            color: theme == InvoicePdfTheme.minimal
                ? accent.withValues(alpha: 0.14)
                : (theme == InvoicePdfTheme.classic ? darkBlack : accent),
          ),
          const SizedBox(height: 3),
          Container(height: 4, color: Colors.grey.shade200),
          const SizedBox(height: 2),
          Container(height: 4, color: Colors.grey.shade100),
          const Spacer(),
          Align(
            alignment: Alignment.centerRight,
            child: Container(
              width: 34,
              height: 6,
              decoration: BoxDecoration(
                color: theme == InvoicePdfTheme.classic ? darkBlack : accent,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _switchTile({
    required IconData icon,
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return MncSwitchTile(
      icon: icon,
      title: title,
      subtitle: subtitle,
      value: value,
      onChanged: onChanged,
      iconColor: primaryRed,
      badgeText: value ? 'SHOWN' : 'HIDDEN',
    );
  }

  Widget _footerCard() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: Colors.grey.shade200,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(
              alpha: 0.035,
            ),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment:
            CrossAxisAlignment.start,
        children: [
          const Text(
            'INVOICE FOOTER',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: Colors.black54,
              letterSpacing: 0.5,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: footerController,
            maxLines: 2,
            decoration: InputDecoration(
              hintText:
                  'Enter invoice footer text',
              prefixIcon: const Padding(
                padding: EdgeInsets.only(
                  bottom: 18,
                ),
                child: Icon(
                  Icons.notes_rounded,
                  color: primaryRed,
                ),
              ),
              border: OutlineInputBorder(
                borderRadius:
                    BorderRadius.circular(14),
              ),
              enabledBorder:
                  OutlineInputBorder(
                borderRadius:
                    BorderRadius.circular(14),
                borderSide: BorderSide(
                  color: Colors.grey.shade300,
                ),
              ),
              focusedBorder:
                  const OutlineInputBorder(
                borderRadius:
                    BorderRadius.all(
                  Radius.circular(14),
                ),
                borderSide: BorderSide(
                  color: primaryRed,
                  width: 1.5,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _pickBrandingImage({
    required String prefKey,
    required String label,
    required void Function(String? val) onUpdated,
  }) async {
    try {
      final picked = await AppLockGate.runWithoutLock(
        () => FilePicker.pickFile(
          dialogTitle: 'Select $label Image (PNG / JPG)',
          type: FileType.image,
        ),
      );
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      if (bytes.isEmpty) {
        _showMessage('Unable to read image bytes. Choose a PNG or JPG under 180 KB.');
        return;
      }
      if (bytes.length > 180 * 1024) {
        _showMessage('Image is too large (${(bytes.length / 1024).toStringAsFixed(0)} KB). Keep under 180 KB so Cloud Sync preserves it.');
        return;
      }
      final b64 = base64Encode(bytes);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefKey, b64);
      FirestoreSyncService.markBrandingAssetsDirtyAndSync();
      if (!mounted) return;
      setState(() => onUpdated(b64));
      _showMessage('Custom $label updated!');
    } catch (e) {
      _showMessage('Image upload failed: $e');
    }
  }

  Future<void> _clearBrandingImage({
    required String prefKey,
    required String label,
    required void Function(String? val) onUpdated,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(prefKey);
    FirestoreSyncService.markBrandingAssetsDirtyAndSync();
    if (!mounted) return;
    setState(() => onUpdated(null));
    _showMessage('$label reset to default.');
  }

  Widget _brandingAssetTile({
    required String title,
    required String subtitle,
    required String? b64Value,
    required IconData fallbackIcon,
    required VoidCallback onUpload,
    required VoidCallback onClear,
  }) {
    final hasCustom = b64Value != null && b64Value.trim().isNotEmpty;
    return Row(
      children: [
        Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            color: const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: Colors.grey.shade300),
          ),
          clipBehavior: Clip.antiAlias,
          child: hasCustom
              ? Image.memory(
                  base64Decode(b64Value),
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) => Icon(fallbackIcon, color: primaryRed),
                )
              : Icon(fallbackIcon, color: primaryRed),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
              Text(
                hasCustom ? 'Custom uploaded image active' : subtitle,
                style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
              ),
            ],
          ),
        ),
        TextButton(onPressed: onUpload, child: const Text('Upload')),
        if (hasCustom)
          IconButton(
            tooltip: 'Reset to default',
            icon: const Icon(Icons.close_rounded, size: 18),
            onPressed: onClear,
          ),
      ],
    );
  }

  Widget _brandingUploadCard() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'CUSTOM LOGO, SIGNATURE & OFFICE SEAL',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: Colors.black54,
              letterSpacing: 0.5,
            ),
          ),
          const SizedBox(height: 12),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.verified_rounded, color: primaryRed),
            title: const Text(
              'Show Office Rubber Seal on PDFs',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
            ),
            subtitle: const Text(
              'Place uploaded stamp/seal beside signatory',
              style: TextStyle(fontSize: 11.5),
            ),
            value: showSeal,
            activeThumbColor: primaryRed,
            onChanged: (v) => setState(() => showSeal = v),
          ),
          const Divider(height: 18),
          _brandingAssetTile(
            title: 'Company Logo',
            subtitle: 'Using built-in office logo',
            b64Value: _logoB64,
            fallbackIcon: Icons.image_outlined,
            onUpload: () => _pickBrandingImage(
              prefKey: InvoicePdfService.prefCustomLogoB64Key,
              label: 'Company Logo',
              onUpdated: (v) => _logoB64 = v,
            ),
            onClear: () => _clearBrandingImage(
              prefKey: InvoicePdfService.prefCustomLogoB64Key,
              label: 'Company Logo',
              onUpdated: (v) => _logoB64 = v,
            ),
          ),
          const SizedBox(height: 10),
          _brandingAssetTile(
            title: 'Authorized Signature',
            subtitle: 'Using default signature graphic',
            b64Value: _signatureB64,
            fallbackIcon: Icons.draw_outlined,
            onUpload: () => _pickBrandingImage(
              prefKey: InvoicePdfService.prefCustomSignatureB64Key,
              label: 'Authorized Signature',
              onUpdated: (v) => _signatureB64 = v,
            ),
            onClear: () => _clearBrandingImage(
              prefKey: InvoicePdfService.prefCustomSignatureB64Key,
              label: 'Authorized Signature',
              onUpdated: (v) => _signatureB64 = v,
            ),
          ),
          const SizedBox(height: 10),
          _brandingAssetTile(
            title: 'Office Rubber Seal / Stamp',
            subtitle: 'Optional transparent PNG stamp',
            b64Value: _sealB64,
            fallbackIcon: Icons.approval_outlined,
            onUpload: () => _pickBrandingImage(
              prefKey: InvoicePdfService.prefCustomSealB64Key,
              label: 'Office Seal',
              onUpdated: (v) => _sealB64 = v,
            ),
            onClear: () => _clearBrandingImage(
              prefKey: InvoicePdfService.prefCustomSealB64Key,
              label: 'Office Seal',
              onUpdated: (v) => _sealB64 = v,
            ),
          ),
        ],
      ),
    );
  }

  Widget _infoCard() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: const Color(0xFFE2E8F0),
        ),
      ),
      child: const Row(
        crossAxisAlignment:
            CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.info_outline_rounded,
            color: Color(0xFF0F172A),
          ),
          SizedBox(width: 12),
          Expanded(
            child: Text(
              'These settings are saved for the invoice PDF design. '
              'The existing invoice layout and business data are not changed automatically.',
              style: TextStyle(
                fontSize: 12,
                color: Colors.black87,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: background,
      appBar: AppBar(
        title: const Text(
          'PDF / Invoice Design',
          style: TextStyle(
            fontWeight: FontWeight.bold,
          ),
        ),
        backgroundColor: Colors.white,
        foregroundColor: darkBlack,
        elevation: 0,
      ),
      body: SafeArea(
        child: isLoading
            ? const Center(
                child: CircularProgressIndicator(
                  color: primaryRed,
                ),
              )
            : SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    Container(
                      width: double.infinity,
                      padding:
                          const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius:
                            BorderRadius.circular(22),
                        border: Border.all(
                          color:
                              Colors.grey.shade300,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color:
                                Colors.black.withValues(
                              alpha: 0.05,
                            ),
                            blurRadius: 15,
                            offset:
                                const Offset(0, 6),
                          ),
                        ],
                      ),
                      child: Column(
                        children: [
                          Container(
                            width: 72,
                            height: 72,
                            decoration:
                                BoxDecoration(
                              color: primaryRed
                                  .withValues(
                                alpha: 0.10,
                              ),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons
                                  .picture_as_pdf_rounded,
                              size: 38,
                              color: primaryRed,
                            ),
                          ),
                          const SizedBox(height: 14),
                          const Text(
                            'PDF / Invoice Design',
                            style: TextStyle(
                              fontSize: 21,
                              fontWeight:
                                  FontWeight.bold,
                              color: darkBlack,
                            ),
                          ),
                          const SizedBox(height: 6),
                          const Text(
                            'Manage invoice PDF display preferences',
                            textAlign:
                                TextAlign.center,
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.black54,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),
                    _themeSelectorSection(),
                    const SizedBox(height: 20),
                    const Align(
                      alignment:
                          Alignment.centerLeft,
                      child: Text(
                        'PDF DISPLAY OPTIONS',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: Colors.black54,
                          letterSpacing: 0.5,
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    _switchTile(
                      icon:
                          Icons.image_outlined,
                      title: 'Show Logo',
                      subtitle:
                          'Display business logo on the invoice PDF',
                      value: showLogo,
                      onChanged: (value) {
                        setState(() {
                          showLogo = value;
                        });
                      },
                    ),
                    _switchTile(
                      icon:
                          Icons.business_outlined,
                      title:
                          'Show Business Details',
                      subtitle:
                          'Display business name, address and contact details',
                      value:
                          showBusinessDetails,
                      onChanged: (value) {
                        setState(() {
                          showBusinessDetails =
                              value;
                        });
                      },
                    ),
                    _switchTile(
                      icon:
                          Icons.receipt_long_outlined,
                      title: 'Show GST Details',
                      subtitle:
                          'Display GSTIN and GST-related invoice information',
                      value: showGstDetails,
                      onChanged: (value) {
                        setState(() {
                          showGstDetails = value;
                        });
                      },
                    ),
                    _switchTile(
                      icon:
                          Icons.account_balance_outlined,
                      title: 'Show Bank Details',
                      subtitle:
                          'Display bank details on the invoice PDF',
                      value: showBankDetails,
                      onChanged: (value) {
                        setState(() {
                          showBankDetails =
                              value;
                        });
                      },
                    ),
                    _switchTile(
                      icon:
                          Icons.draw_outlined,
                      title: 'Show Signature',
                      subtitle:
                          'Display authorised signature area',
                      value: showSignature,
                      onChanged: (value) {
                        setState(() {
                          showSignature =
                              value;
                        });
                      },
                    ),
                    _switchTile(
                      icon:
                          Icons.notes_outlined,
                      title: 'Show Footer',
                      subtitle:
                          'Display custom footer text on invoice PDF',
                      value: showFooter,
                      onChanged: (value) {
                        setState(() {
                          showFooter = value;
                        });
                      },
                    ),
                    const SizedBox(height: 4),
                    _footerCard(),
                    const SizedBox(height: 16),
                    _brandingUploadCard(),
                    const SizedBox(height: 16),
                    _infoCard(),
                    const SizedBox(height: 20),
                    SizedBox(
                      width: double.infinity,
                      height: 52,
                      child: ElevatedButton.icon(
                        onPressed:
                            isSaving
                                ? null
                                : _saveSettings,
                        icon: isSaving
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child:
                                    CircularProgressIndicator(
                                  strokeWidth: 2.3,
                                  color:
                                      Colors.white,
                                ),
                              )
                            : const Icon(
                                Icons.save_rounded,
                              ),
                        label: Text(
                          isSaving
                              ? 'SAVING...'
                              : 'SAVE PDF SETTINGS',
                          style:
                              const TextStyle(
                            fontWeight:
                                FontWeight.bold,
                          ),
                        ),
                        style:
                            ElevatedButton.styleFrom(
                          backgroundColor:
                              primaryRed,
                          foregroundColor:
                              Colors.white,
                          elevation: 0,
                          shape:
                              RoundedRectangleBorder(
                            borderRadius:
                                BorderRadius.circular(
                              15,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: OutlinedButton.icon(
                        onPressed:
                            isSaving ? null : _resetSettings,
                        icon: const Icon(
                          Icons.restart_alt_rounded,
                        ),
                        label: const Text(
                          'RESET PDF SETTINGS',
                          style: TextStyle(
                            fontWeight:
                                FontWeight.bold,
                          ),
                        ),
                        style:
                            OutlinedButton.styleFrom(
                          foregroundColor:
                              primaryRed,
                          side: const BorderSide(
                            color: primaryRed,
                          ),
                          shape:
                              RoundedRectangleBorder(
                            borderRadius:
                                BorderRadius.circular(
                              14,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                  ],
                ),
              ),
      ),
    );
  }
}
