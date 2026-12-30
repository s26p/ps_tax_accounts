import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../database/database_helper.dart';
import '../services/firestore_sync_service.dart';
import '../theme/app_theme.dart';

class InvoiceSettingsScreen extends StatefulWidget {
  const InvoiceSettingsScreen({super.key});

  @override
  State<InvoiceSettingsScreen> createState() =>
      _InvoiceSettingsScreenState();
}

class _InvoiceSettingsScreenState
    extends State<InvoiceSettingsScreen> {
  static const Color primaryRed = Color(0xFF0F172A);
  static const Color darkBlack = Color(0xFF0F172A);

  final TextEditingController gstController =
      TextEditingController();

  String gstType = 'LOCAL';
  String dateFormat = 'DD-MM-YYYY';

  String nextInvoiceNumber = 'Loading...';
  String _invoicePrefixDisplay = 'PSTC-INV-';
  bool fySeriesEnabled = false;

  bool isLoading = true;
  bool isSaving = false;

  @override
  void initState() {
    super.initState();
    loadSettings();
    FirestoreSyncService.instance.syncEventNotifier.addListener(_onRemoteSync);
  }

  void _onRemoteSync() {
    if (mounted && !isSaving) {
      loadSettings();
    }
  }

  @override
  void dispose() {
    FirestoreSyncService.instance.syncEventNotifier
        .removeListener(_onRemoteSync);
    gstController.dispose();
    super.dispose();
  }

  // ============================================================
  // LOAD SETTINGS
  // ============================================================

  Future<void> loadSettings() async {
    try {
      final prefs =
          await SharedPreferences.getInstance();

      final savedGst =
          prefs.getDouble('invoice_default_gst');

      final savedGstType =
          prefs.getString('invoice_default_gst_type');

      final savedDateFormat =
          prefs.getString('invoice_date_format');

      final rawPrefix =
          (prefs.getString('invoice_prefix') ?? '').trim().toUpperCase();
      final cleanedPrefix = rawPrefix.replaceAll(RegExp(r'-+$'), '');
      _invoicePrefixDisplay = (rawPrefix.isEmpty ||
              rawPrefix == 'PSTC-INV' ||
              rawPrefix == 'PSTC-INV-' ||
              cleanedPrefix.isEmpty)
          ? 'PSTC-INV-'
          : '$cleanedPrefix-';

      gstController.text =
          (savedGst ?? 18).toStringAsFixed(
        (savedGst ?? 18) ==
                (savedGst ?? 18).roundToDouble()
            ? 0
            : 2,
      );

      if (savedGstType == 'LOCAL' ||
          savedGstType == 'INTERSTATE' ||
          savedGstType == 'WITHOUT_GST') {
        gstType = savedGstType!;
      } else {
        gstType = 'LOCAL';
      }

      if (savedDateFormat != null &&
          savedDateFormat.isNotEmpty) {
        dateFormat = savedDateFormat;
      }

      fySeriesEnabled = prefs.getBool('invoice_fy_series_enabled') ?? false;

      await loadNextInvoiceNumber();

      if (!mounted) return;

      setState(() {
        isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        isLoading = false;
      });

      showMessage(
        'Unable to load Invoice Settings: $e',
        Colors.red,
      );
    }
  }

  // ============================================================
  // NEXT INVOICE NUMBER
  // ============================================================

  Future<void> loadNextInvoiceNumber() async {
    try {
      final number =
          await DatabaseHelper.instance
              .peekNextInvoiceNumber();

      if (!mounted) return;

      setState(() {
        nextInvoiceNumber = number;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        nextInvoiceNumber = 'Unable to load';
      });
    }
  }

  // ============================================================
  // SAVE SETTINGS
  // ============================================================

  Future<void> saveSettings() async {
    FocusScope.of(context).unfocus();

    double gst =
        double.tryParse(
              gstController.text.trim(),
            ) ??
            -1;

    if (gst < 0 || gst > 100) {
      showMessage(
        'GST percentage must be between 0 and 100.',
        Colors.red,
      );
      return;
    }

    if (gstType == 'WITHOUT_GST') {
      gst = 0;
    }

    setState(() {
      isSaving = true;
    });

    try {
      final prefs =
          await SharedPreferences.getInstance();

      await prefs.setDouble(
        'invoice_default_gst',
        gst,
      );

      await prefs.setString(
        'invoice_default_gst_type',
        gstType,
      );

      await prefs.setString(
        'invoice_date_format',
        dateFormat,
      );

      await prefs.setBool(
        'invoice_fy_series_enabled',
        fySeriesEnabled,
      );
      FirestoreSyncService.markAppSettingsDirtyAndSync();
      await loadNextInvoiceNumber();

      if (!mounted) return;

      ScaffoldMessenger.of(context)
          .showSnackBar(
        const SnackBar(
          content: Text(
            'Invoice Settings saved successfully!',
          ),
          backgroundColor: Colors.green,
          duration: Duration(seconds: 2),
        ),
      );

      await Future.delayed(
        const Duration(milliseconds: 500),
      );

      if (!mounted) return;

      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;

      setState(() {
        isSaving = false;
      });

      showMessage(
        'Failed to save Invoice Settings: $e',
        Colors.red,
      );
    }
  }

  // ============================================================
  // MESSAGE
  // ============================================================

  void showMessage(
    String message,
    Color color,
  ) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: color,
      ),
    );
  }

  // ============================================================
  // SETTING CARD
  // ============================================================

  Widget settingCard({
    required Widget child,
  }) {
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: theme.dividerColor),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: child,
    );
  }

  // ============================================================
  // LABEL
  // ============================================================

  Widget label(
    String text,
  ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w700,
          color: Theme.of(context).colorScheme.onSurface,
        ),
      ),
    );
  }

  // ============================================================
  // BUILD
  // ============================================================

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final onSurface = theme.colorScheme.onSurface;
    final muted = onSurface.withValues(alpha: 0.65);
    final accent = isDark ? AppColors.sapphireBright : primaryRed;
    final btnBg = isDark ? AppColors.sapphire : primaryRed;

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,

      appBar: AppBar(
        backgroundColor: darkBlack,
        foregroundColor: Colors.white,
        elevation: 0,
        title: const Text(
          'Invoice Settings',
          style: TextStyle(
            fontWeight: FontWeight.w700,
          ),
        ),
      ),

      body: isLoading
          ? Center(
              child: CircularProgressIndicator(
                color: accent,
              ),
            )
          : SafeArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment:
                      CrossAxisAlignment.start,
                  children: [
                    // ==================================================
                    // INVOICE NUMBER
                    // ==================================================

                    Text(
                      'INVOICE NUMBER',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: accent,
                        letterSpacing: 0.8,
                      ),
                    ),

                    const SizedBox(height: 10),

                    settingCard(
                      child: Column(
                        crossAxisAlignment:
                            CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: 46,
                                height: 46,
                                decoration: BoxDecoration(
                                  color: accent.withValues(alpha: 0.12),
                                  borderRadius:
                                      BorderRadius.circular(12),
                                ),
                                child: Icon(
                                  Icons.receipt_long,
                                  color: accent,
                                ),
                              ),

                              const SizedBox(width: 14),

                              Expanded(
                                child: Text(
                                  'Invoice Prefix',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight:
                                        FontWeight.w700,
                                    color: onSurface,
                                  ),
                                ),
                              ),

                              Text(
                                _invoicePrefixDisplay,
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight:
                                      FontWeight.w800,
                                  color: onSurface,
                                ),
                              ),
                            ],
                          ),

                          const SizedBox(height: 16),

                          const Divider(),

                          const SizedBox(height: 10),

                          Row(
                            children: [
                              Icon(
                                Icons.numbers,
                                color: accent,
                              ),

                              const SizedBox(width: 12),

                              Expanded(
                                child: Text(
                                  'Next Invoice Number',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight:
                                        FontWeight.w600,
                                    color: onSurface,
                                  ),
                                ),
                              ),

                              Text(
                                nextInvoiceNumber,
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight:
                                      FontWeight.w800,
                                  color: accent,
                                ),
                              ),
                            ],
                          ),

                          const SizedBox(height: 10),

                          Text(
                            'Active prefix is $_invoicePrefixDisplay (configured in Business Profile). You can edit, customize, or backdate invoice numbers on the Create Invoice screen.',
                            style: TextStyle(
                              fontSize: 12,
                              color: muted,
                            ),
                          ),
                          const Divider(height: 22),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            value: fySeriesEnabled,
                            activeThumbColor: accent,
                            title: Text(
                              'FY-Wise Invoice Number Series',
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w700,
                                color: onSurface,
                              ),
                            ),
                            subtitle: Text(
                              'Auto-reset 0001 per Financial Year (e.g. PSTC/${DatabaseHelper.currentShortFyTag()}/0001)',
                              style: TextStyle(fontSize: 11.5, color: muted),
                            ),
                            onChanged: (val) async {
                              final prefs = await SharedPreferences.getInstance();
                              await prefs.setBool('invoice_fy_series_enabled', val);
                              FirestoreSyncService.markAppSettingsDirtyAndSync();
                              if (!mounted) return;
                              setState(() => fySeriesEnabled = val);
                              await loadNextInvoiceNumber();
                            },
                          ),
                        ],
                      ),
                    ),

                    // ==================================================
                    // GST SETTINGS
                    // ==================================================

                    Text(
                      'GST SETTINGS',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: accent,
                        letterSpacing: 0.8,
                      ),
                    ),

                    const SizedBox(height: 10),

                    settingCard(
                      child: Column(
                        crossAxisAlignment:
                            CrossAxisAlignment.start,
                        children: [
                          label('Default GST Percentage'),

                          TextField(
                            controller: gstController,
                            keyboardType:
                                const TextInputType
                                    .numberWithOptions(
                              decimal: true,
                            ),
                            decoration:
                                InputDecoration(
                              hintText: '18',
                              suffixText: '%',
                              prefixIcon:
                                  Icon(
                                Icons.percent,
                                color: accent,
                              ),
                              filled: true,
                              fillColor:
                                  theme.scaffoldBackgroundColor,
                              border:
                                  OutlineInputBorder(
                                borderRadius:
                                    BorderRadius.circular(
                                  14,
                                ),
                                borderSide:
                                    BorderSide.none,
                              ),
                            ),
                            onChanged: (value) {
                              if (gstType ==
                                  'WITHOUT_GST') {
                                gstType = 'LOCAL';

                                setState(() {});
                              }
                            },
                          ),

                          const SizedBox(height: 20),

                          label('Default GST Type'),

                          DropdownButtonFormField<String>(
                            initialValue: gstType,
                            decoration:
                                InputDecoration(
                              prefixIcon:
                                  Icon(
                                Icons.account_balance,
                                color: accent,
                              ),
                              filled: true,
                              fillColor:
                                  theme.scaffoldBackgroundColor,
                              border:
                                  OutlineInputBorder(
                                borderRadius:
                                    BorderRadius.circular(
                                  14,
                                ),
                                borderSide:
                                    BorderSide.none,
                              ),
                            ),
                            items: const [
                              DropdownMenuItem(
                                value: 'LOCAL',
                                child: Text(
                                  'LOCAL - CGST + SGST',
                                ),
                              ),
                              DropdownMenuItem(
                                value: 'INTERSTATE',
                                child: Text(
                                  'INTERSTATE - IGST',
                                ),
                              ),
                              DropdownMenuItem(
                                value: 'WITHOUT_GST',
                                child: Text(
                                  'WITHOUT GST',
                                ),
                              ),
                            ],
                            onChanged: (value) {
                              if (value == null) return;

                              setState(() {
                                gstType = value;

                                if (value ==
                                    'WITHOUT_GST') {
                                  gstController.text =
                                      '0';
                                } else if (double.tryParse(
                                          gstController
                                              .text
                                              .trim(),
                                        ) ==
                                        0) {
                                  gstController.text =
                                      '18';
                                }
                              });
                            },
                          ),
                        ],
                      ),
                    ),

                    // ==================================================
                    // DATE FORMAT
                    // ==================================================

                    Text(
                      'DATE FORMAT',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: accent,
                        letterSpacing: 0.8,
                      ),
                    ),

                    const SizedBox(height: 10),

                    settingCard(
                      child: Column(
                        crossAxisAlignment:
                            CrossAxisAlignment.start,
                        children: [
                          label(
                            'Invoice Date Format',
                          ),

                          DropdownButtonFormField<String>(
                            initialValue: dateFormat,
                            decoration:
                                InputDecoration(
                              prefixIcon:
                                  Icon(
                                Icons.calendar_month,
                                color: accent,
                              ),
                              filled: true,
                              fillColor:
                                  theme.scaffoldBackgroundColor,
                              border:
                                  OutlineInputBorder(
                                borderRadius:
                                    BorderRadius.circular(
                                  14,
                                ),
                                borderSide:
                                    BorderSide.none,
                              ),
                            ),
                            items: const [
                              DropdownMenuItem(
                                value: 'DD-MM-YYYY',
                                child:
                                    Text('DD-MM-YYYY'),
                              ),
                              DropdownMenuItem(
                                value: 'DD/MM/YYYY',
                                child:
                                    Text('DD/MM/YYYY'),
                              ),
                              DropdownMenuItem(
                                value: 'YYYY-MM-DD',
                                child:
                                    Text('YYYY-MM-DD'),
                              ),
                            ],
                            onChanged: (value) {
                              if (value == null) return;

                              setState(() {
                                dateFormat = value;
                              });
                            },
                          ),
                        ],
                      ),
                    ),

                    // ==================================================
                    // SAVE
                    // ==================================================

                    const SizedBox(height: 8),

                    SizedBox(
                      width: double.infinity,
                      height: 54,
                      child: ElevatedButton.icon(
                        onPressed:
                            isSaving
                                ? null
                                : saveSettings,
                        style:
                            ElevatedButton.styleFrom(
                          backgroundColor: btnBg,
                          foregroundColor:
                              Colors.white,
                          shape:
                              RoundedRectangleBorder(
                            borderRadius:
                                BorderRadius.circular(
                              14,
                            ),
                          ),
                        ),
                        icon: isSaving
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child:
                                    CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(
                                Icons.save,
                              ),
                        label: Text(
                          isSaving
                              ? 'Saving...'
                              : 'Save Settings',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight:
                                FontWeight.w700,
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
