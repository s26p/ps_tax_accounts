import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../database/database_helper.dart';
import '../services/firestore_sync_service.dart';
import '../services/gst_lookup_service.dart';
import '../theme/app_theme.dart';
import '../utils/financial_year.dart';
import 'invoice_details_screen.dart';
import 'item_catalog_screen.dart';

class CreateInvoiceScreen extends StatefulWidget {
  final Map<String, dynamic> customer;

  // If invoice is null -> CREATE mode
  // If invoice is not null -> EDIT mode
  final Map<String, dynamic>? invoice;
  final String initialDocType;

  const CreateInvoiceScreen({
    super.key,
    required this.customer,
    this.invoice,
    this.initialDocType = 'INVOICE',
  });

  @override
  State<CreateInvoiceScreen> createState() =>
      _CreateInvoiceScreenState();
}

class _CreateInvoiceScreenState
    extends State<CreateInvoiceScreen> {
  // =====================================================
  // COLORS
  // =====================================================

  static const Color primaryRed = Color(0xFF0F172A);
  static const Color darkBlack = Color(0xFF0F172A);

  // =====================================================
  // SERVICE ITEMS
  // =====================================================

  final List<Map<String, TextEditingController>> serviceItems = [];

  final TextEditingController gstController =
      TextEditingController(text: '18');

  // LOCAL / INTERSTATE / WITHOUT_GST
  String gstType = 'LOCAL';

  // Default GST loaded from Invoice Settings
  double defaultGst = 18;

  List<Map<String, String>> availableServices = [];
  final preparedByController = TextEditingController();
  final TextEditingController invoiceNumberController = TextEditingController();
  final TextEditingController discountController = TextEditingController(text: '0');
  final TextEditingController govtFeeController = TextEditingController(text: '0');
  final TextEditingController instantPaidController = TextEditingController();
  final TextEditingController notesController = TextEditingController();
  DateTime selectedInvoiceDate = DateTime.now();
  DateTime selectedDueDate = DateTime.now().add(const Duration(days: 15));
  String docType = 'INVOICE'; // INVOICE | QUOTATION | PROFORMA
  bool discountIsPercent = true;
  bool autoRoundOff = false;
  bool taxInclusive = false;
  bool markPaidFull = false;
  String instantPaymentMode = 'UPI';
  List<String> availablePaymentModes = ['UPI', 'Cash', 'Bank Transfer', 'Card'];
  bool isLoadingNextNumber = false;
  bool _hasLoadedInitialContext = false;
  double _customerAdvanceCredit = 0.0;
  double _customerGovtFeeRecoverable = 0.0;
  bool _applyAdvanceOnSave = false;
  List<Map<String, dynamic>> _firmProfiles = [];
  int? _selectedFirmId;

  double subtotal = 0;
  double discountAmount = 0;
  double discountPercent = 0;
  double govtFeeAmount = 0;
  double roundOffAmount = 0;
  double cgst = 0;
  double sgst = 0;
  double igst = 0;
  double gstAmount = 0;
  double total = 0;

  bool isSaving = false;
  bool isLoadingEdit = false;

  // =====================================================
  // EDIT MODE
  // =====================================================

  bool get isEditMode => widget.invoice != null;

  String get existingInvoiceNumber {
    return (widget.invoice?['invoice_number'] ?? '')
        .toString();
  }

  // =====================================================
  // FORMAT GST
  // =====================================================

  String formatGst(double value) {
    return value == value.roundToDouble()
        ? value.toStringAsFixed(0)
        : value.toStringAsFixed(2);
  }

  double _round2(double value) => (value * 100).roundToDouble() / 100.0;

  DateTime _clampPickerDate(DateTime d, DateTime min, DateTime max) {
    if (d.isBefore(min)) return min;
    if (d.isAfter(max)) return max;
    return d;
  }

  // =====================================================
  // INIT
  // =====================================================

  @override
  void initState() {
    super.initState();

    final currentUser =
        Firebase.apps.isNotEmpty ? FirebaseAuth.instance.currentUser : null;
    final staffName = widget.invoice?['prepared_by']?.toString() ??
        (currentUser?.displayName != null &&
                currentUser!.displayName!.isNotEmpty
            ? currentUser.displayName!
            : (currentUser?.email != null && currentUser!.email!.isNotEmpty
                ? currentUser.email!.split('@').first
                : 'Office Staff'));
    preparedByController.text = staffName;

    if (isEditMode) {
      // EDIT MODE:
      // Always use GST values and invoice number saved in this invoice.
      docType = (widget.invoice?['doc_type'] ?? 'INVOICE').toString().toUpperCase();
      if (docType.isEmpty) docType = 'INVOICE';
      invoiceNumberController.text = existingInvoiceNumber;
      final rawDate = widget.invoice?['invoice_date']?.toString();
      if (rawDate != null && rawDate.isNotEmpty) {
        selectedInvoiceDate =
            FinancialYear.parseDate(rawDate) ?? DateTime.now();
      }
      final rawDue = widget.invoice?['due_date']?.toString();
      if (rawDue != null && rawDue.isNotEmpty) {
        selectedDueDate = FinancialYear.parseDate(rawDue) ??
            selectedInvoiceDate.add(const Duration(days: 15));
      }
      final savedDiscPct = (widget.invoice?['discount_percent'] as num?)?.toDouble() ?? 0.0;
      final savedDiscAmt = (widget.invoice?['discount_amount'] as num?)?.toDouble() ?? 0.0;
      if (savedDiscPct > 0) {
        discountIsPercent = true;
        discountController.text = formatGst(savedDiscPct);
      } else if (savedDiscAmt > 0) {
        discountIsPercent = false;
        discountController.text = formatGst(savedDiscAmt);
      }
      autoRoundOff = ((widget.invoice?['round_off'] as num?)?.toDouble() ?? 0.0).abs() > 0.001;
      final savedGovtFee =
          (widget.invoice?['govt_fee_reimbursement'] as num?)?.toDouble() ?? 0.0;
      if (savedGovtFee > 0.001) {
        govtFeeController.text = formatGst(savedGovtFee);
      }
      taxInclusive = ((widget.invoice?['tax_inclusive'] as num?)?.toInt() ?? 0) == 1;
      notesController.text = (widget.invoice?['notes'] ?? '').toString();
      _loadPaymentModePreferences();
      loadExistingInvoice();
    } else {
      // CREATE MODE:
      // Add one service item, load Invoice Settings and pre-fill auto invoice number.
      docType = widget.initialDocType.toUpperCase();
      _initAutoInvoiceNumber();
      addServiceItem();
      _loadPaymentModePreferences();
      loadDefaultInvoiceSettings();
    }
    _loadContextMetadata();
    FirestoreSyncService.instance.syncEventNotifier.addListener(_onRemoteSync);
  }

  void _onRemoteSync() {
    if (mounted && !isSaving) {
      _loadContextMetadata();
      _loadPaymentModePreferences();
    }
  }

  Future<void> _loadContextMetadata() async {
    try {
      final db = DatabaseHelper.instance;
      final cid = int.tryParse(
            widget.customer['id']?.toString() ??
                widget.customer['customer_id']?.toString() ??
                '',
          ) ??
          0;
      double adv = 0.0;
      double govtFeeBal = 0.0;
      if (cid > 0) {
        final net = await db.getCustomerNetBalance(cid);
        if (net < -0.005) adv = -net;
        final gfSum = await db.getGovtFeeBalanceSummary(customerId: cid);
        final netGf = (gfSum['netRecoverable'] as num?)?.toDouble() ?? 0.0;
        if (netGf > 0.01) govtFeeBal = netGf;
      }
      final firms = await db.getFirmProfiles();
      final editFirmId = (widget.invoice?['firm_id'] as num?)?.toInt();
      int? defFirmId;
      for (final f in firms) {
        final fid = (f['id'] as num?)?.toInt();
        if (editFirmId != null && fid == editFirmId) {
          defFirmId = fid;
          break;
        }
        if ((f['is_default'] as num?)?.toInt() == 1) {
          defFirmId = fid;
        }
      }
      defFirmId ??=
          firms.isNotEmpty ? (firms.first['id'] as num?)?.toInt() : null;

      if (!_hasLoadedInitialContext && !isEditMode && widget.invoice == null) {
        final activeStaff = await db.getActiveStaffName();
        if (activeStaff.isNotEmpty && mounted) {
          preparedByController.text = activeStaff;
        }
      }
      if (!mounted) return;
      setState(() {
        _customerAdvanceCredit = adv;
        _customerGovtFeeRecoverable = govtFeeBal;
        if (!_hasLoadedInitialContext) {
          _applyAdvanceOnSave =
              !isEditMode && docType == 'INVOICE' && adv > 0.01;
        }
        _hasLoadedInitialContext = true;
        _firmProfiles = firms;
        _selectedFirmId = defFirmId;
      });
    } catch (_) {}
  }

  Future<void> _loadPaymentModePreferences() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      final defaultMode = prefs.getString('default_payment_method') ?? 'UPI';
      final upiOn = prefs.getBool('payment_upi_enabled') ?? true;
      final cashOn = prefs.getBool('payment_cash_enabled') ?? true;
      final bankOn = prefs.getBool('payment_bank_enabled') ?? true;
      final cardOn = prefs.getBool('payment_card_enabled') ?? true;
      final modes = <String>[
        if (upiOn) 'UPI',
        if (cashOn) 'Cash',
        if (bankOn) 'Bank Transfer',
        if (cardOn) 'Card',
      ];
      if (modes.isEmpty) modes.add('Cash');
      setState(() {
        availablePaymentModes = modes;
        if (!modes.contains(instantPaymentMode)) {
          instantPaymentMode =
              modes.contains(defaultMode) ? defaultMode : modes.first;
        } else if (!isEditMode && modes.contains(defaultMode)) {
          instantPaymentMode = defaultMode;
        }
      });
    } catch (_) {}
  }

  Future<void> _initAutoInvoiceNumber({bool force = false}) async {
    if (invoiceNumberController.text.trim().isNotEmpty && !force) return;
    final requestedDocType = docType;
    setState(() => isLoadingNextNumber = true);
    try {
      final autoNum =
          await DatabaseHelper.instance.peekNextVoucherNumber(requestedDocType);
      if (mounted) {
        setState(() {
          if (requestedDocType == docType) {
            invoiceNumberController.text = autoNum;
          }
          isLoadingNextNumber = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => isLoadingNextNumber = false);
    }
  }

  Future<void> _pickDueDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _clampPickerDate(
        selectedDueDate,
        DateTime(2020),
        DateTime(2035),
      ),
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
      helpText: 'Select Payment Due Date',
    );
    if (picked != null && mounted) {
      setState(() => selectedDueDate = picked);
    }
  }

  Future<void> _pickFromCatalog() async {
    final selected = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(
        builder: (_) => const ItemCatalogScreen(selectionMode: true),
      ),
    );
    if (selected == null || !mounted) return;
    final name = (selected['name'] ?? '').toString();
    final sac = (selected['hsn_sac'] ?? '998233').toString();
    final rateVal = (selected['rate'] as num?)?.toDouble() ?? 0.0;
    final gstVal = (selected['gst_percent'] as num?)?.toDouble() ?? defaultGst;

    // Fill the first empty row if only 1 empty row exists; else add new row
    final wasSingleEmptyRow = serviceItems.length == 1 &&
        (serviceItems.first['service']?.text.trim().isEmpty ?? true);
    if (wasSingleEmptyRow) {
      serviceItems.first['service']!.text = name;
      serviceItems.first['sac_code']!.text = sac;
      if (rateVal > 0) serviceItems.first['rate']!.text = formatGst(rateVal);
    } else {
      addServiceItem(
        service: name,
        sacCode: sac,
        quantity: '1',
        rate: rateVal > 0 ? formatGst(rateVal) : '',
      );
    }
    if (gstType != 'WITHOUT_GST' && gstVal >= 0) {
      final currentGstText = gstController.text.trim();
      final defaultGstText = formatGst(defaultGst);
      if (wasSingleEmptyRow ||
          currentGstText.isEmpty ||
          currentGstText == defaultGstText) {
        gstController.text = formatGst(gstVal);
      } else if ((double.tryParse(currentGstText) ?? 0) != gstVal) {
        showMessage(
          'Item added. Header GST rate remains $currentGstText% for this invoice.',
          const Color(0xFF0F172A),
        );
      }
    }
    calculateTotal();
  }

  Future<void> _pickInvoiceDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _clampPickerDate(
        selectedInvoiceDate,
        DateTime(2020),
        DateTime(2035),
      ),
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
      helpText: 'Select Invoice Issue Date',
    );
    if (picked != null && mounted) {
      setState(() {
        selectedInvoiceDate = picked;
      });
    }
  }

  // =====================================================
  // LOAD DEFAULT INVOICE SETTINGS
  // =====================================================

  Future<void> loadDefaultInvoiceSettings() async {
    try {
      final prefs =
          await SharedPreferences.getInstance();
      if (!mounted) return;

      // -------------------------------------------------
      // READ DEFAULT GST %
      // -------------------------------------------------

      final double? savedGst =
          prefs.getDouble('invoice_default_gst');

      // -------------------------------------------------
      // READ DEFAULT GST TYPE
      // -------------------------------------------------

      final String? savedGstType =
          prefs.getString('invoice_default_gst_type');

      // -------------------------------------------------
      // DEFAULT GST %
      // -------------------------------------------------

      if (savedGst != null &&
          savedGst >= 0 &&
          savedGst <= 100) {
        defaultGst = savedGst;
      } else {
        defaultGst = 18;
      }

      // -------------------------------------------------
      // DEFAULT GST TYPE & SMART INTERSTATE DETECTION
      // -------------------------------------------------

      final String homeGstin =
          ((prefs.getString('business_gstin') ?? prefs.getString('gstin')) ??
                  '')
              .trim()
              .toUpperCase();
      final String homePrefix =
          homeGstin.length >= 2 ? homeGstin.substring(0, 2) : '';
      final String homeStateCode =
          GstLookupService.stateMap.containsKey(homePrefix)
              ? homePrefix
              : '33';

      final String custGstin =
          (widget.customer['gstin'] ?? '').toString().trim().toUpperCase();

      if (savedGstType == 'WITHOUT_GST') {
        gstType = 'WITHOUT_GST';
      } else if (custGstin.length >= 2 &&
          GstLookupService.stateMap.containsKey(custGstin.substring(0, 2))) {
        final custStateCode = custGstin.substring(0, 2);
        // Compare against business home state code (defaults to Tamil Nadu 33)
        if (custStateCode != homeStateCode && custStateCode != '00') {
          gstType = 'INTERSTATE';
        } else {
          gstType = 'LOCAL';
        }
      } else if (savedGstType == 'LOCAL' ||
          savedGstType == 'INTERSTATE' ||
          savedGstType == 'WITHOUT_GST') {
        gstType = savedGstType!;
      } else {
        gstType = 'LOCAL';
      }

      // -------------------------------------------------
      // SET GST FIELD
      // -------------------------------------------------

      if (gstType == 'WITHOUT_GST') {
        gstController.text = '0';
      } else {
        gstController.text =
            formatGst(defaultGst);
      }

      try {
        await DatabaseHelper.instance.syncConsultancyServicesWithCatalog();
      } catch (_) {}

      final savedServices = prefs.getStringList('consultancy_services');
      if (savedServices != null && savedServices.isNotEmpty) {
        availableServices = savedServices.map((str) {
          final sepIdx = str.lastIndexOf('|');
          if (sepIdx > 0) {
            final sName = str.substring(0, sepIdx).trim();
            final sac = str.substring(sepIdx + 1).trim();
            return {
              'name': sName,
              'sac': sac.isNotEmpty ? sac : _defaultSac(sName),
            };
          }
          return {
            'name': str.trim(),
            'sac': _defaultSac(str.trim()),
          };
        }).toList();
      } else {
        availableServices = [
          {'name': 'GST Monthly Filing (GSTR-1 & 3B)', 'sac': '998233'},
          {'name': 'GST Registration', 'sac': '998233'},
          {'name': 'GST Annual Return (GSTR-9 & 9C)', 'sac': '998233'},
          {'name': 'Income Tax Return (ITR) Filing', 'sac': '998233'},
          {'name': 'Accounting & Bookkeeping Services', 'sac': '998231'},
          {'name': 'Tax Audit & Certification', 'sac': '998232'},
          {'name': 'TDS / TCS Return Filing', 'sac': '998233'},
          {'name': 'PAN & TAN Card Services', 'sac': '998239'},
          {'name': 'EPF & ESI Monthly Compliance', 'sac': '998311'},
          {'name': 'MSME / Udyam Registration', 'sac': '998319'},
          {'name': 'Trademark & IP Registration', 'sac': '998399'},
          {'name': 'Import Export Code (IEC)', 'sac': '998319'},
          {'name': 'Company / LLP Incorporation & ROC', 'sac': '998211'},
          {'name': 'Business & Financial Consultancy', 'sac': '998311'},
        ];
      }

      if (!mounted) return;

      // Recalculate invoice using the newly loaded settings.
      calculateTotal();
    } catch (e) {
      // -------------------------------------------------
      // SAFE FALLBACK
      // -------------------------------------------------

      if (!mounted) return;
      defaultGst = 18;
      gstType = 'LOCAL';
      gstController.text = '18';

      calculateTotal();
    }
  }

  String _defaultSac(String serviceName) {
    final lower = serviceName.toLowerCase();
    if (lower.contains('accounting') || lower.contains('bookkeeping')) {
      return '998231';
    } else if (lower.contains('audit')) {
      return '998232';
    } else if (lower.contains('gst') ||
        lower.contains('income tax') ||
        lower.contains('itr') ||
        lower.contains('tds') ||
        lower.contains('tcs') ||
        lower.contains('tax')) {
      return '998233';
    } else if (lower.contains('pan') || lower.contains('tan')) {
      return '998239';
    } else if (lower.contains('epf') ||
        lower.contains('esi') ||
        lower.contains('consultancy') ||
        lower.contains('advisory')) {
      return '998311';
    } else if (lower.contains('msme') ||
        lower.contains('udyam') ||
        lower.contains('iec') ||
        lower.contains('import') ||
        lower.contains('export')) {
      return '998319';
    } else if (lower.contains('trademark') || lower.contains('patent')) {
      return '998399';
    } else if (lower.contains('company') ||
        lower.contains('llp') ||
        lower.contains('roc')) {
      return '998211';
    }
    return '998233';
  }

  // =====================================================
  // DISPOSE
  // =====================================================

  @override
  void dispose() {
    FirestoreSyncService.instance.syncEventNotifier
        .removeListener(_onRemoteSync);
    invoiceNumberController.dispose();
    preparedByController.dispose();
    discountController.dispose();
    govtFeeController.dispose();
    instantPaidController.dispose();
    notesController.dispose();
    for (final item in serviceItems) {
      item['service']?.dispose();
      item['quantity']?.dispose();
      item['rate']?.dispose();
      item['sac_code']?.dispose();
    }

    gstController.dispose();

    super.dispose();
  }

  // =====================================================
  // ADD SERVICE ITEM
  // =====================================================

  void addServiceItem({
    String service = '',
    String quantity = '1',
    String rate = '',
    String sacCode = '',
  }) {
    final effectiveSac = sacCode.isNotEmpty ? sacCode : _defaultSac(service);
    serviceItems.add({
      'service':
          TextEditingController(text: service),
      'quantity':
          TextEditingController(text: quantity),
      'rate':
          TextEditingController(text: rate),
      'sac_code':
          TextEditingController(text: effectiveSac),
    });

    if (mounted) {
      setState(() {});
    }
  }

  // =====================================================
  // REMOVE SERVICE ITEM
  // =====================================================

  void removeServiceItem(int index) {
    if (serviceItems.length == 1) {
      showMessage(
        'At least one service is required.',
        Colors.red,
      );
      return;
    }

    final item = serviceItems[index];

    item['service']?.dispose();
    item['sac_code']?.dispose();
    item['quantity']?.dispose();
    item['rate']?.dispose();

    setState(() {
      serviceItems.removeAt(index);
    });

    calculateTotal();
  }

  // =====================================================
  // LOAD EXISTING INVOICE
  // =====================================================

  Future<void> loadExistingInvoice() async {
    setState(() {
      isLoadingEdit = true;
    });

    try {
      final invoice = widget.invoice!;

      // -------------------------------------------------
      // GST TYPE
      // -------------------------------------------------

      final String savedGstType =
          (invoice['gst_type'] ?? 'LOCAL')
              .toString()
              .trim()
              .toUpperCase();

      if (savedGstType == 'INTERSTATE' ||
          savedGstType == 'INTER-STATE' ||
          savedGstType == 'INTER_STATE' ||
          savedGstType == 'IGST') {
        gstType = 'INTERSTATE';
      } else if (savedGstType == 'WITHOUT_GST' ||
          savedGstType == 'WITHOUT GST' ||
          savedGstType == 'NO_GST' ||
          savedGstType == 'NO GST') {
        gstType = 'WITHOUT_GST';
      } else {
        gstType = 'LOCAL';
      }

      // -------------------------------------------------
      // GST %
      // -------------------------------------------------

      final double savedGst =
          (invoice['gst_percent'] as num?)
                  ?.toDouble() ??
              0;

      // Keep edit invoice GST as its own saved value.
      defaultGst = savedGst;

      gstController.text =
          formatGst(savedGst);

      if (gstType == 'WITHOUT_GST') {
        gstController.text = '0';
      }

      // Restore tax-inclusive flat discount in edit mode (saved DB discount_amount is tax-exclusive).
      final savedDiscPct =
          (invoice['discount_percent'] as num?)?.toDouble() ?? 0.0;
      final savedDiscAmt =
          (invoice['discount_amount'] as num?)?.toDouble() ?? 0.0;
      if (taxInclusive &&
          savedDiscPct <= 0 &&
          savedDiscAmt > 0 &&
          gstType != 'WITHOUT_GST' &&
          savedGst > 0) {
        discountIsPercent = false;
        discountController.text =
            formatGst(_round2(savedDiscAmt * (1.0 + savedGst / 100.0)));
      }

      // -------------------------------------------------
      // LOAD ITEMS FROM DATABASE
      // -------------------------------------------------

      final invoiceId =
          (invoice['id'] as num?)?.toInt();

      List<Map<String, dynamic>> items = [];

      if (invoiceId != null) {
        items = await DatabaseHelper.instance
            .getInvoiceItems(invoiceId);
      }
      if (!mounted) return;

      // -------------------------------------------------
      // CLEAR CURRENT ITEMS
      // -------------------------------------------------

      for (final item in serviceItems) {
        item['service']?.dispose();
        item['quantity']?.dispose();
        item['rate']?.dispose();
      item['sac_code']?.dispose();
      }

      serviceItems.clear();

      // -------------------------------------------------
      // LOAD MULTIPLE SERVICE ITEMS
      // -------------------------------------------------

      if (items.isNotEmpty) {
        for (final item in items) {
          final service =
              (item['service'] ?? '')
                  .toString();

          final double quantity =
              (item['quantity'] as num?)
                      ?.toDouble() ??
                  1;

          final double rawLoadedRate =
              (item['rate'] as num?)
                      ?.toDouble() ??
                  0;
          final double itemTotalVal =
              (item['total'] as num?)?.toDouble() ?? 0.0;
          final double savedDiscPct =
              (widget.invoice?['discount_percent'] as num?)?.toDouble() ?? 0.0;
          final double savedDiscAmt =
              (widget.invoice?['discount_amount'] as num?)?.toDouble() ?? 0.0;
          double rate = rawLoadedRate;
          if (taxInclusive && gstType != 'WITHOUT_GST' && savedGst > 0) {
            final multiplied = _round2(rawLoadedRate * (1.0 + savedGst / 100.0));
            if (savedDiscPct <= 0 &&
                savedDiscAmt <= 0 &&
                quantity > 0 &&
                itemTotalVal > 0 &&
                ((itemTotalVal / quantity) - multiplied).abs() <= 0.02) {
              rate = _round2(itemTotalVal / quantity);
            } else {
              rate = multiplied;
            }
          }

          addServiceItem(
            service: service,
            sacCode: (item['sac_code'] ?? '').toString(),
            quantity: quantity.toString(),
            rate: rate == 0
                ? ''
                : formatGst(rate),
          );
        }
      } else {
        // ------------------------------------------------
        // OLD INVOICE COMPATIBILITY
        // ------------------------------------------------

        final service =
            (invoice['service'] ?? '')
                .toString();

        final double quantity =
            (invoice['quantity'] as num?)
                    ?.toDouble() ??
                1;

        final double rawLoadedRate =
            (invoice['rate'] as num?)
                    ?.toDouble() ??
                0;
        final double invTotalVal =
            (invoice['total'] as num?)?.toDouble() ?? 0.0;
        final double savedDiscPct =
            (invoice['discount_percent'] as num?)?.toDouble() ?? 0.0;
        final double savedDiscAmt =
            (invoice['discount_amount'] as num?)?.toDouble() ?? 0.0;
        double rate = rawLoadedRate;
        if (taxInclusive && gstType != 'WITHOUT_GST' && savedGst > 0) {
          final multiplied = _round2(rawLoadedRate * (1.0 + savedGst / 100.0));
          if (savedDiscPct <= 0 &&
              savedDiscAmt <= 0 &&
              quantity > 0 &&
              invTotalVal > 0 &&
              ((invTotalVal / quantity) - multiplied).abs() <= 0.02) {
            rate = _round2(invTotalVal / quantity);
          } else {
            rate = multiplied;
          }
        }

        addServiceItem(
          service: service,
          quantity: quantity.toString(),
          rate: rate == 0
              ? ''
              : formatGst(rate),
        );
      }

      if (mounted) {
        setState(() {
          isLoadingEdit = false;
        });

        calculateTotal();
      }
    } catch (e) {
      if (!mounted) return;

      if (serviceItems.isEmpty) {
        addServiceItem();
      }
      setState(() {
        isLoadingEdit = false;
      });

      showMessage(
        'Unable to load invoice: $e',
        Colors.red,
      );
    }
  }

  // =====================================================
  // SELECT FROM MASTER SERVICES
  // =====================================================

  void showServicePicker() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        final pTheme = Theme.of(ctx);
        return Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(ctx).size.height * 0.75,
          ),
          padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Select Service & SAC Code',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: pTheme.colorScheme.onSurface,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: availableServices.length,
                  separatorBuilder: (context, index) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final item = availableServices[index];
                    final sName = item['name'] ?? '';
                    final sac = item['sac'] ?? '998233';
                    return ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      leading: CircleAvatar(
                        backgroundColor: pTheme.colorScheme.primary.withValues(alpha: 0.12),
                        child: Icon(
                          Icons.business_center_rounded,
                          color: pTheme.colorScheme.primary,
                          size: 20,
                        ),
                      ),
                      title: Text(
                        sName,
                        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                      ),
                      subtitle: Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: Text(
                          'SAC Code: $sac',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: pTheme.colorScheme.primary,
                          ),
                        ),
                      ),
                      trailing: Icon(
                        Icons.add_circle_outline_rounded,
                        color: pTheme.colorScheme.primary,
                      ),
                      onTap: () {
                        Navigator.pop(ctx);
                        addServiceItem(
                          service: sName,
                          quantity: '1',
                          sacCode: sac,
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  // =====================================================
  // SERVICE AMOUNT
  // =====================================================

  double getServiceAmount(
    Map<String, TextEditingController> item,
  ) {
    final quantity =
        double.tryParse(
              item['quantity']?.text.trim() ?? '',
            ) ??
            0;

    final rate =
        double.tryParse(
              item['rate']?.text.trim() ?? '',
            ) ??
            0;

    return quantity * rate;
  }

  // =====================================================
  // GST CALCULATION
  // =====================================================

  void calculateTotal() {
    double rawGrossSum = 0;

    for (final item in serviceItems) {
      rawGrossSum += getServiceAmount(item);
    }
    rawGrossSum = _round2(rawGrossSum);

    final gstPercent =
        double.tryParse(gstController.text.trim()) ?? 0;

    final rawDisc = double.tryParse(discountController.text.trim()) ?? 0.0;
    final calcGovtFee = _round2(
      (double.tryParse(govtFeeController.text.trim()) ?? 0.0)
          .clamp(0.0, double.infinity),
    );

    if (gstType == 'WITHOUT_GST' || gstPercent <= 0) {
      double calcDiscAmt = 0.0;
      double calcDiscPct = 0.0;
      if (rawDisc > 0 && rawGrossSum > 0) {
        if (discountIsPercent) {
          calcDiscPct = rawDisc.clamp(0.0, 100.0);
          calcDiscAmt = _round2(rawGrossSum * calcDiscPct / 100.0);
        } else {
          calcDiscAmt = _round2(rawDisc.clamp(0.0, rawGrossSum));
          calcDiscPct = 0.0;
        }
      }
      final rawTotal = _round2(
        (rawGrossSum - calcDiscAmt).clamp(0.0, double.infinity) + calcGovtFee,
      );
      final finalTotal =
          autoRoundOff ? rawTotal.roundToDouble() : _round2(rawTotal);
      final rOff = _round2(finalTotal - rawTotal);
      if (!mounted) return;

      setState(() {
        subtotal = rawGrossSum;
        discountAmount = calcDiscAmt;
        discountPercent = calcDiscPct;
        govtFeeAmount = calcGovtFee;
        roundOffAmount = rOff;
        cgst = 0;
        sgst = 0;
        igst = 0;
        gstAmount = 0;
        total = finalTotal;
        if (markPaidFull) {
          instantPaidController.text = finalTotal.toStringAsFixed(2);
        }
      });
      return;
    }

    double calculatedSubtotal;
    double calcDiscAmt = 0.0;
    double calcDiscPct = 0.0;
    double taxableBase;
    double calculatedGst;
    double rawTotal;

    if (taxInclusive) {
      double netInclusive = rawGrossSum;
      if (rawDisc > 0 && rawGrossSum > 0) {
        if (discountIsPercent) {
          calcDiscPct = rawDisc.clamp(0.0, 100.0);
          netInclusive = _round2(rawGrossSum * (1.0 - calcDiscPct / 100.0));
        } else {
          final clampedDisc = _round2(rawDisc.clamp(0.0, rawGrossSum));
          netInclusive = _round2(rawGrossSum - clampedDisc);
          calcDiscPct = 0.0;
        }
      }
      final divisor = 1.0 + (gstPercent / 100.0);
      calculatedSubtotal = _round2(rawGrossSum / divisor);
      taxableBase = _round2(netInclusive / divisor);
      calcDiscAmt = _round2(
        (calculatedSubtotal - taxableBase).clamp(0.0, double.infinity),
      );
      calculatedGst = _round2(
        (netInclusive - taxableBase).clamp(0.0, double.infinity),
      );
      rawTotal = _round2(netInclusive + calcGovtFee);
    } else {
      calculatedSubtotal = rawGrossSum;
      if (rawDisc > 0 && calculatedSubtotal > 0) {
        if (discountIsPercent) {
          calcDiscPct = rawDisc.clamp(0.0, 100.0);
          calcDiscAmt = _round2(calculatedSubtotal * calcDiscPct / 100.0);
        } else {
          calcDiscAmt = _round2(rawDisc.clamp(0.0, calculatedSubtotal));
          calcDiscPct = 0.0;
        }
      }
      taxableBase = _round2(
        (calculatedSubtotal - calcDiscAmt).clamp(0.0, double.infinity),
      );
      calculatedGst = _round2(taxableBase * gstPercent / 100.0);
      rawTotal = _round2(taxableBase + calculatedGst + calcGovtFee);
    }

    double calculatedCgst = 0;
    double calculatedSgst = 0;
    double calculatedIgst = 0;

    if (gstType == 'LOCAL') {
      calculatedCgst = _round2(calculatedGst / 2);
      calculatedSgst = _round2(calculatedGst - calculatedCgst);
    } else if (gstType == 'INTERSTATE') {
      calculatedIgst = calculatedGst;
    }

    final finalTotal =
        autoRoundOff ? rawTotal.roundToDouble() : _round2(rawTotal);
    final rOff = _round2(finalTotal - rawTotal);

    if (!mounted) return;

    setState(() {
      subtotal = calculatedSubtotal;
      discountAmount = calcDiscAmt;
      discountPercent = calcDiscPct;
      govtFeeAmount = calcGovtFee;
      roundOffAmount = rOff;
      gstAmount = calculatedGst;
      cgst = calculatedCgst;
      sgst = calculatedSgst;
      igst = calculatedIgst;
      total = finalTotal;
      if (markPaidFull) {
        instantPaidController.text = finalTotal.toStringAsFixed(2);
      }
    });
  }

  // =====================================================
  // GST TYPE CHANGE
  // =====================================================

  void changeGstType(String type) {
    setState(() {
      gstType = type;

      if (type == 'WITHOUT_GST') {
        gstController.text = '0';
      } else {
        final current =
            double.tryParse(
                  gstController.text.trim(),
                ) ??
                0;

        if (current == 0) {
          final double restoreGst =
              defaultGst > 0
                  ? defaultGst
                  : 18.0;

          gstController.text =
              formatGst(restoreGst);
        }
      }
    });

    calculateTotal();
  }

  // =====================================================
  // SAVE / UPDATE INVOICE
  // =====================================================

  Future<void> saveInvoice({bool openDetailsAfterSave = false}) async {
    if (isSaving) return;
    FocusScope.of(context).unfocus();

    if (serviceItems.isEmpty) {
      showMessage(
        'Please add at least one service item.',
        Colors.red,
      );
      return;
    }

    // -----------------------------------------------------
    // VALIDATE SERVICE ITEMS
    // -----------------------------------------------------

    for (int i = 0;
        i < serviceItems.length;
        i++) {
      final item = serviceItems[i];

      final service =
          item['service']?.text.trim() ?? '';

      final quantity =
          double.tryParse(
                item['quantity']?.text.trim() ?? '',
              ) ??
              0;

      final rate =
          double.tryParse(
                item['rate']?.text.trim() ?? '',
              ) ??
              0;

      if (service.isEmpty) {
        showMessage(
          'Please enter Service ${i + 1} description.',
          Colors.red,
        );
        return;
      }

      if (quantity <= 0) {
        showMessage(
          'Quantity must be greater than 0 for Service ${i + 1}.',
          Colors.red,
        );
        return;
      }

      if (rate <= 0) {
        showMessage(
          'Rate must be greater than 0 for Service ${i + 1}.',
          Colors.red,
        );
        return;
      }
    }

    // -----------------------------------------------------
    // GST
    // -----------------------------------------------------

    double gstPercent =
        double.tryParse(
              gstController.text.trim(),
            ) ??
            0;

    if (gstType == 'WITHOUT_GST') {
      gstPercent = 0;
      gstController.text = '0';
    }

    if (gstPercent < 0 ||
        gstPercent > 100) {
      showMessage(
        'GST percentage must be between 0 and 100.',
        Colors.red,
      );
      return;
    }

    // Calculate once before saving
    calculateTotal();

    if (!isEditMode &&
        docType == 'INVOICE' &&
        instantPaidController.text.trim().isNotEmpty) {
      final parsedInstant = double.tryParse(instantPaidController.text.trim());
      if (parsedInstant == null || parsedInstant < 0) {
        showMessage(
          'Received counter-bill amount must be 0 or greater.',
          Colors.red,
        );
        return;
      }
      if (parsedInstant > total + 0.01) {
        showMessage(
          'Received amount cannot exceed invoice total (₹${total.toStringAsFixed(2)}). Record advance receipts under Payments.',
          Colors.red,
        );
        return;
      }
    }

    if (!mounted) return;

    setState(() {
      isSaving = true;
    });

    try {
      final int customerId = int.tryParse(
            widget.customer['id']?.toString() ??
                widget.customer['customer_id']?.toString() ??
                '',
          ) ??
          0;
      if (customerId <= 0) {
        showMessage(
          'Customer record ID is missing. Please re-select the customer.',
          Colors.red,
        );
        if (mounted) setState(() => isSaving = false);
        return;
      }

      // ---------------------------------------------------
      // INVOICE NUMBER
      // ---------------------------------------------------

      String invoiceNumber = invoiceNumberController.text.trim();
      String? autoSeqNumber;
      if (invoiceNumber.isEmpty) {
        if (isEditMode) {
          showMessage(
            'Document number cannot be empty while editing.',
            Colors.red,
          );
          if (mounted) setState(() => isSaving = false);
          return;
        }
        invoiceNumber =
            await DatabaseHelper.instance.peekNextVoucherNumber(docType);
        if (docType == 'INVOICE') {
          autoSeqNumber = invoiceNumber;
        }
      } else {
        final isDuplicate = await DatabaseHelper.instance.isInvoiceNumberExists(
          invoiceNumber,
          excludeInvoiceId:
              isEditMode ? (widget.invoice!['id'] as num).toInt() : null,
        );
        if (!mounted) return;
        if (isDuplicate) {
          showMessage(
            'Document number "$invoiceNumber" already exists! Please use a unique number.',
            Colors.red,
          );
          setState(() => isSaving = false);
          return;
        }
        if (docType == 'INVOICE') {
          autoSeqNumber = invoiceNumber;
        }
      }

      // ---------------------------------------------------
      // INVOICE DATE
      // ---------------------------------------------------

      final invoiceDate = selectedInvoiceDate.toIso8601String();
      final dueDate = selectedDueDate.toIso8601String().split('T').first;

      // ---------------------------------------------------
      // PREPARE DATABASE ITEMS
      // ---------------------------------------------------

      final bool useInclusiveSplit =
          taxInclusive && gstType != 'WITHOUT_GST' && gstPercent > 0;
      final double divisor = useInclusiveSplit ? (1.0 + gstPercent / 100.0) : 1.0;

      final List<Map<String, dynamic>> rawItems = [];
      double rawTaxableTotal = 0.0;
      double rawGrossInclusiveTotal = 0.0;
      for (final item in serviceItems) {
        final service = item['service']!.text.trim();
        final quantity =
            double.tryParse(item['quantity']!.text.trim()) ?? 1.0;
        final rawRate = double.tryParse(item['rate']!.text.trim()) ?? 0.0;
        final double unitExclRate = useInclusiveSplit
            ? ((rawRate / divisor) * 10000.0).roundToDouble() / 10000.0
            : _round2(rawRate);
        final double rawItemSub = _round2(quantity * (rawRate / divisor));
        final double rawInclGross = _round2(quantity * rawRate);
        rawTaxableTotal += rawItemSub;
        rawGrossInclusiveTotal += rawInclGross;
        rawItems.add({
          'service': service,
          'sac_code': item['sac_code']!.text.trim(),
          'quantity': quantity,
          'rate': unitExclRate,
          'raw_sub': rawItemSub,
          'raw_incl': rawInclGross,
        });
      }

      final double headerTaxableBase = _round2(
        (subtotal - discountAmount).clamp(0.0, double.infinity),
      );
      final double headerNetInclusive = _round2(headerTaxableBase + gstAmount);
      final double totalInclDiscount = _round2(
        (rawGrossInclusiveTotal - headerNetInclusive).clamp(0.0, rawGrossInclusiveTotal),
      );

      final List<Map<String, dynamic>> items = [];
      double allocatedDisc = 0.0;
      double allocatedInclDisc = 0.0;
      double sumItemSubtotals = 0.0;
      double sumItemGsts = 0.0;
      for (int i = 0; i < rawItems.length; i++) {
        final rawItem = rawItems[i];
        final rawSub = rawItem['raw_sub'] as double;
        final rawIncl = rawItem['raw_incl'] as double;

        late double itemSubtotal;
        late double itemGstAmount;
        late double itemTotal;

        if (useInclusiveSplit) {
          double itemInclDisc = 0.0;
          if (totalInclDiscount > 0 && rawGrossInclusiveTotal > 0) {
            if (i == rawItems.length - 1) {
              itemInclDisc = _round2(
                (totalInclDiscount - allocatedInclDisc).clamp(0.0, rawIncl),
              );
            } else {
              itemInclDisc = _round2(
                (totalInclDiscount * (rawIncl / rawGrossInclusiveTotal))
                    .clamp(0.0, rawIncl),
              );
              allocatedInclDisc += itemInclDisc;
            }
          }
          final itemNetIncl = _round2((rawIncl - itemInclDisc).clamp(0.0, rawIncl));
          itemSubtotal = _round2(itemNetIncl / divisor);
          itemGstAmount = _round2((itemNetIncl - itemSubtotal).clamp(0.0, itemNetIncl));
          itemTotal = itemNetIncl;

          if (i == rawItems.length - 1 && itemNetIncl > 0) {
            final targetSub = _round2(headerTaxableBase - sumItemSubtotals);
            final targetGst = _round2(gstAmount - sumItemGsts);
            if ((targetSub + targetGst - itemNetIncl).abs() <= 0.02 &&
                targetSub >= 0 &&
                targetGst >= 0) {
              itemSubtotal = targetSub;
              itemGstAmount = targetGst;
            }
          }
          sumItemSubtotals += itemSubtotal;
          sumItemGsts += itemGstAmount;
        } else {
          double itemDisc = 0.0;
          if (discountAmount > 0 && rawTaxableTotal > 0) {
            if (i == rawItems.length - 1) {
              itemDisc = _round2(
                (discountAmount - allocatedDisc).clamp(0.0, rawSub),
              );
            } else {
              itemDisc = _round2(
                (discountAmount * (rawSub / rawTaxableTotal)).clamp(0.0, rawSub),
              );
              allocatedDisc += itemDisc;
            }
          }
          itemSubtotal = _round2((rawSub - itemDisc).clamp(0.0, rawSub));
          itemGstAmount = gstType != 'WITHOUT_GST'
              ? _round2(itemSubtotal * gstPercent / 100)
              : 0.0;
          itemTotal = _round2(itemSubtotal + itemGstAmount);
        }

        double itemCgst = 0;
        double itemSgst = 0;
        double itemIgst = 0;
        if (gstType == 'LOCAL') {
          itemCgst = _round2(itemGstAmount / 2);
          itemSgst = _round2(itemGstAmount - itemCgst);
        } else if (gstType == 'INTERSTATE') {
          itemIgst = itemGstAmount;
        }

        items.add({
          'service': rawItem['service'],
          'description': rawItem['service'],
          'sac_code': rawItem['sac_code'],
          'quantity': rawItem['quantity'],
          'rate': rawItem['rate'],
          'gst_percent': gstType == 'WITHOUT_GST' ? 0 : gstPercent,
          'gst_type': gstType,
          'subtotal': itemSubtotal,
          'cgst': itemCgst,
          'sgst': itemSgst,
          'igst': itemIgst,
          'gst_amount': itemGstAmount,
          'total': itemTotal,
        });
      }

      // ---------------------------------------------------
      // FIRST SERVICE FOR OLD INVOICE FIELD
      // ---------------------------------------------------

      final firstService =
          serviceItems.first['service']!
              .text
              .trim();

      final firstQuantity =
          double.tryParse(
        serviceItems.first['quantity']!
            .text
            .trim(),
      ) ?? 1.0;

      final firstRate = (items.first['rate'] as num?)?.toDouble() ??
          (double.tryParse(serviceItems.first['rate']!.text.trim()) ?? 0.0);

      // ---------------------------------------------------
      // INVOICE DATA
      // ---------------------------------------------------

      final invoiceData =
          <String, dynamic>{
        'invoice_number':
            invoiceNumber,

        'invoice_date':
            invoiceDate,

        'customer_id': customerId,

        // Backward compatibility
        'service':
            firstService,

        'quantity':
            firstQuantity,

        'rate':
            firstRate,

        'gst_percent':
            gstType == 'WITHOUT_GST'
                ? 0
                : gstPercent,

        'gst_type':
            gstType,

        'subtotal':
            _round2(subtotal),

        'cgst':
            _round2(cgst),

        'sgst':
            _round2(sgst),

        'igst':
            _round2(igst),

        'gst_amount':
            _round2(gstAmount),

        'total':
            _round2(total),

        'doc_type': docType,
        'discount_amount': _round2(discountAmount),
        'discount_percent': _round2(discountPercent),
        'round_off': _round2(roundOffAmount),
        'govt_fee_reimbursement': _round2(govtFeeAmount),
        'tax_inclusive': taxInclusive ? 1 : 0,
        'due_date': dueDate,
        'notes': notesController.text.trim(),

        // Dynamic payment status check
        'payment_status': isEditMode
            ? (() {
                final existingPaid =
                    (widget.invoice?['paid_amount'] as num?)?.toDouble() ?? 0.0;
                if (existingPaid >= total - 0.01) {
                  return 'PAID';
                } else if (existingPaid > 0.005) {
                  return 'PARTIAL';
                }
                return 'PENDING';
              })()
            : (total <= 0.005
                ? 'PAID'
                : (widget.invoice?['payment_status'] ?? 'PENDING')),

        'paid_amount':
            widget.invoice?['paid_amount'] ??
                0,

        'payment_date':
            widget.invoice?['payment_date'],

        'payment_mode':
            widget.invoice?['payment_mode'],

        'prepared_by': preparedByController.text.trim().isNotEmpty
            ? preparedByController.text.trim()
            : 'Office Staff',
        if (_selectedFirmId != null) 'firm_id': _selectedFirmId,
      };

      // ===================================================
      // EDIT
      // ===================================================

      if (isEditMode) {
        final invoiceId =
            (widget.invoice!['id'] as num?)
                ?.toInt();

        if (invoiceId == null) {
          throw Exception(
            'Invoice ID not found.',
          );
        }

        await DatabaseHelper.instance
            .updateInvoiceWithItems(
          invoiceId: invoiceId,
          invoice: invoiceData,
          items: items,
        );

        FirestoreSyncService.instance.triggerBackgroundSync();

        if (!mounted) return;

        ScaffoldMessenger.of(context)
            .showSnackBar(
          const SnackBar(
            content: Text(
              'Invoice updated successfully!',
            ),
            backgroundColor:
                Colors.green,
            duration:
                Duration(seconds: 2),
          ),
        );

        await Future.delayed(
          const Duration(
            milliseconds: 700,
          ),
        );

        if (!mounted) return;

        Navigator.pop(
          context,
          true,
        );

        return;
      }

      // ===================================================
      // CREATE NEW INVOICE (ATOMIC TRANSACTION)
      // ===================================================

      final instantPaidRaw = docType == 'INVOICE'
          ? (double.tryParse(instantPaidController.text.trim()) ?? 0.0)
          : 0.0;
      final effectiveInstantPaid =
          instantPaidRaw.clamp(0.0, total).toDouble();

      final invoiceId =
          await DatabaseHelper.instance.insertInvoiceWithItems(
        invoice: invoiceData,
        items: items,
        adjustStock: true,
        docTypeForStock: docType,
        syncSequenceNumber: autoSeqNumber,
        initialPaymentAmount: effectiveInstantPaid,
        initialPaymentMode: instantPaymentMode,
        initialPaymentNotes: 'Received at billing',
        initialPaymentDate: selectedInvoiceDate,
      );

      if (_applyAdvanceOnSave &&
          docType == 'INVOICE' &&
          _customerAdvanceCredit > 0.01) {
        await DatabaseHelper.instance.applyAvailableAdvanceToInvoice(
          invoiceId,
          customerId,
        );
      }

      FirestoreSyncService.instance.triggerBackgroundSync();

      if (!mounted) return;

      ScaffoldMessenger.of(context)
          .showSnackBar(
        SnackBar(
          content: Text(
            'Invoice successfully saved! ID: $invoiceId',
          ),
          backgroundColor:
              Colors.green,
          duration:
              const Duration(seconds: 2),
        ),
      );

      await Future.delayed(
        const Duration(
          milliseconds: 700,
        ),
      );

      if (!mounted) return;

      if (openDetailsAfterSave) {
        final savedInv = await DatabaseHelper.instance.getInvoiceById(invoiceId);
        if (!mounted) return;
        if (savedInv != null) {
          await Navigator.pushReplacement(
            context,
            MaterialPageRoute(
              builder: (_) => InvoiceDetailsScreen(invoice: savedInv),
            ),
          );
          return;
        }
      }

      Navigator.pop(
        context,
        true,
      );
    } catch (e) {
      if (!mounted) return;

      setState(() {
        isSaving = false;
      });

      showMessage(
        isEditMode
            ? 'Invoice update failed: $e'
            : 'Invoice save failed: $e',
        Colors.red,
      );
    }
  }

  // =====================================================
  // MESSAGE
  // =====================================================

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

  // =====================================================
  // TEXT FIELD
  // =====================================================

  Widget invoiceField({
    required String label,
    required IconData icon,
    required TextEditingController controller,
    TextInputType? keyboardType,
    String? prefixText,
    String? suffixText,
    Function(String)? onChanged,
    bool enabled = true,
  }) {
    return Padding(
      padding:
          const EdgeInsets.only(
        bottom: 15,
      ),
      child: TextField(
        controller: controller,
        enabled: enabled,
        keyboardType: keyboardType,
        onChanged: onChanged,
        decoration:
            InputDecoration(
          labelText: label,
          prefixIcon: Icon(
            icon,
            color: Theme.of(context)
                .colorScheme
                .onSurface
                .withValues(alpha: 0.72),
          ),
          prefixText: prefixText,
          suffixText: suffixText,
          filled: true,
          fillColor: enabled
              ? Theme.of(context).cardColor
              : Theme.of(context).scaffoldBackgroundColor,
          border:
              OutlineInputBorder(
            borderRadius:
                BorderRadius.circular(14),
            borderSide:
                BorderSide(
              color: Theme.of(context).dividerColor,
            ),
          ),
          enabledBorder:
              OutlineInputBorder(
            borderRadius:
                BorderRadius.circular(14),
            borderSide:
                BorderSide(
              color: Theme.of(context).dividerColor,
            ),
          ),
          focusedBorder:
              OutlineInputBorder(
            borderRadius:
                const BorderRadius.all(
              Radius.circular(14),
            ),
            borderSide:
                BorderSide(
              color: Theme.of(context).colorScheme.primary,
              width: 1.5,
            ),
          ),
          disabledBorder:
              OutlineInputBorder(
            borderRadius:
                BorderRadius.circular(14),
            borderSide:
                BorderSide(
              color: Theme.of(context).dividerColor,
            ),
          ),
        ),
      ),
    );
  }

  // =====================================================
  // INVOICE DETAILS CARD (CUSTOMIZABLE INVOICE NUMBER)
  // =====================================================

  Widget _buildInvoiceDetailsCard() {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final selectedBg =
        isDark ? AppColors.sapphireBright : darkBlack;
    final dateStr =
        '${selectedInvoiceDate.day.toString().padLeft(2, '0')}-${selectedInvoiceDate.month.toString().padLeft(2, '0')}-${selectedInvoiceDate.year}';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: theme.dividerColor),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.16 : 0.03),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: theme.scaffoldBackgroundColor,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(Icons.receipt_long_rounded,
                    color: theme.colorScheme.onSurface, size: 20),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Voucher Type, Number & Date',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: theme.colorScheme.onSurface,
                      ),
                    ),
                    Text(
                      'Tax Invoice, Quotation, Proforma or Credit Note',
                      style: TextStyle(
                        fontSize: 11,
                        color: theme.colorScheme.onSurface.withValues(alpha: 0.65),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (!isEditMode) ...[
            const SizedBox(height: 12),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final v in const [
                    ('INVOICE', 'Tax Invoice'),
                    ('QUOTATION', 'Quotation'),
                    ('PROFORMA', 'Proforma'),
                    ('CREDIT_NOTE', 'Credit Note'),
                  ])
                    Padding(
                      padding: EdgeInsets.only(
                          right: v.$1 == 'CREDIT_NOTE' ? 0 : 6),
                      child: ChoiceChip(
                        label: Text(
                          v.$2,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: docType == v.$1
                                ? Colors.white
                                : theme.colorScheme.onSurface,
                          ),
                        ),
                        selected: docType == v.$1,
                        selectedColor: selectedBg,
                        backgroundColor: theme.scaffoldBackgroundColor,
                        showCheckmark: false,
                        visualDensity: VisualDensity.compact,
                        onSelected: (_) {
                          setState(() => docType = v.$1);
                          _initAutoInvoiceNumber(force: true);
                        },
                      ),
                    ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 14),

          // INVOICE NUMBER INPUT
          TextFormField(
            controller: invoiceNumberController,
            decoration: InputDecoration(
              labelText: 'Invoice Number *',
              hintText: 'e.g. PSTC-INV-0001, PSTC/26-27/001',
              labelStyle: TextStyle(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.65),
                fontSize: 13,
              ),
              prefixIcon: Icon(Icons.tag_rounded, color: theme.colorScheme.onSurface),
              suffixIcon: IconButton(
                tooltip: 'Reset to Auto Sequential Number',
                icon: isLoadingNextNumber
                    ? SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: theme.colorScheme.primary),
                      )
                    : Icon(Icons.sync_rounded, color: theme.colorScheme.onSurface),
                onPressed:
                    isSaving ? null : () => _initAutoInvoiceNumber(force: true),
              ),
              filled: true,
              fillColor: theme.scaffoldBackgroundColor,
              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: theme.dividerColor),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: theme.dividerColor),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: theme.colorScheme.primary, width: 1.8),
              ),
            ),
            style: const TextStyle(
                fontWeight: FontWeight.w700, letterSpacing: 0.5, fontFamily: 'monospace'),
          ),

          const SizedBox(height: 12),

          // DATE & PREPARED BY ROW
          Row(
            children: [
              // INVOICE DATE PICKER
              Expanded(
                child: InkWell(
                  onTap: isSaving ? null : _pickInvoiceDate,
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 12),
                    decoration: BoxDecoration(
                      border: Border.all(color: theme.dividerColor),
                      borderRadius: BorderRadius.circular(12),
                      color: theme.scaffoldBackgroundColor,
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.calendar_month_rounded,
                            color: theme.colorScheme.onSurface, size: 20),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Invoice Date',
                                  style: TextStyle(
                                      fontSize: 10,
                                      color: theme.colorScheme.onSurface
                                          .withValues(alpha: 0.65),
                                      fontWeight: FontWeight.bold)),
                              const SizedBox(height: 2),
                              Text(dateStr,
                                  style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.bold,
                                      color: theme.colorScheme.onSurface)),
                            ],
                          ),
                        ),
                        Icon(
                          Icons.arrow_drop_down,
                          color: theme.colorScheme.onSurface.withValues(alpha: 0.65),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),

              // PREPARED BY INPUT
              Expanded(
                child: TextFormField(
                  controller: preparedByController,
                  decoration: InputDecoration(
                    labelText: 'Prepared by',
                    labelStyle: TextStyle(
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.65),
                      fontSize: 13,
                    ),
                    prefixIcon: Icon(
                      Icons.person_pin_rounded,
                      size: 20,
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
                    ),
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(color: theme.dividerColor)),
                    enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(color: theme.dividerColor)),
                    focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(color: theme.colorScheme.primary, width: 1.8)),
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 12),
                    filled: true,
                    fillColor: theme.scaffoldBackgroundColor,
                  ),
                  style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // =====================================================
  // CUSTOMER CARD
  // =====================================================

  Widget customerCard() {
    final name =
        (widget.customer['name'] ?? '')
            .toString();

    final business =
        (widget.customer['business_name'] ??
                '')
            .toString();

    final mobile =
        (widget.customer['mobile'] ?? '')
            .toString();

    final gstin =
        (widget.customer['gstin'] ?? '')
            .toString();

    final firstLetter =
        name.isNotEmpty
            ? name[0].toUpperCase()
            : 'C';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [
            Color(0xFF0F172A),
            Color(0xFF1E293B),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFF334155), width: 1.2),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.12),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFE2E8F0), width: 1.3),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.15),
                  blurRadius: 6,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Center(
              child: Text(
                firstLetter,
                style: const TextStyle(
                  color: Color(0xFF0F172A),
                  fontSize: 22,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        name.isEmpty ? 'Customer' : name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.2,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: Colors.white.withValues(alpha: 0.25), width: 0.8),
                      ),
                      child: const Text(
                        'CLIENT',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
                if (business.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    business,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Color(0xFFCBD5E1),
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                const SizedBox(height: 4),
                Wrap(
                  spacing: 10,
                  runSpacing: 2,
                  children: [
                    if (mobile.isNotEmpty)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.phone_rounded, color: Color(0xFF94A3B8), size: 11),
                          const SizedBox(width: 3),
                          Text(
                            mobile,
                            style: const TextStyle(
                              color: Color(0xFFCBD5E1),
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    if (gstin.isNotEmpty)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.verified_rounded, color: Color(0xFF4ADE80), size: 11),
                          const SizedBox(width: 3),
                          Text(
                            'GST: $gstin',
                            style: const TextStyle(
                              color: Color(0xFFCBD5E1),
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              fontFamily: 'monospace',
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // =====================================================
  // SERVICE ITEM CARD
  // =====================================================

  Widget serviceItemCard(int index) {
    final item =
        serviceItems[index];

    final service =
        item['service']!;

    final sacCode =
        item['sac_code']!;

    final quantity =
        item['quantity']!;

    final rate =
        item['rate']!;

    final amount =
        getServiceAmount(item);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: theme.dividerColor),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.16 : 0.04),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFF0F172A), Color(0xFF1E293B)],
                  ),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: const Color(0xFFFFD700).withValues(alpha: 0.4),
                  ),
                ),
                child: Center(
                  child: Text(
                    '#${index + 1}',
                    style: const TextStyle(
                      color: Color(0xFFFFD700),
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Service / Item Details',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: theme.colorScheme.onSurface,
                    letterSpacing: -0.2,
                  ),
                ),
              ),
              if (serviceItems.length > 1)
                IconButton(
                  onPressed:
                      isSaving
                          ? null
                          : () {
                              removeServiceItem(
                                index,
                              );
                            },
                  icon: Icon(
                    Icons.delete_outline_rounded,
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.72),
                    size: 20,
                  ),
                  tooltip: 'Remove Item',
                  visualDensity: VisualDensity.compact,
                ),
            ],
          ),
          const SizedBox(height: 12),

          // DESCRIPTION
          TextField(
            controller:
                service,
            enabled:
                !isSaving,
            textCapitalization:
                TextCapitalization.sentences,
            onChanged: (text) {
              if (sacCode.text.trim().isEmpty && text.trim().isNotEmpty) {
                sacCode.text = _defaultSac(text);
              }
              setState(() {});
              calculateTotal();
            },
            decoration:
                InputDecoration(
              labelText:
                  'Service / Description *',
              hintText:
                  'Eg: GST Registration Charges',
              prefixIcon:
                  const Icon(
                Icons
                    .description_outlined,
                color: Color(0xFF00897B),
              ),
              filled: true,
              fillColor:
                  const Color(0xFFF8FAFC),
              border:
                  OutlineInputBorder(
                borderRadius:
                    BorderRadius.circular(
                  12,
                ),
                borderSide:
                    const BorderSide(
                  color: Color(0xFFE2E8F0),
                ),
              ),
              enabledBorder:
                  OutlineInputBorder(
                borderRadius:
                    BorderRadius.circular(
                  12,
                ),
                borderSide:
                    const BorderSide(
                  color: Color(0xFFE2E8F0),
                ),
              ),
              focusedBorder:
                  const OutlineInputBorder(
                borderRadius:
                    BorderRadius.all(
                  Radius.circular(12),
                ),
                borderSide:
                    BorderSide(
                  color: Color(0xFF00897B),
                  width: 1.5,
                ),
              ),
            ),
          ),

          const SizedBox(height: 12),

          // SAC CODE
          TextField(
            controller: sacCode,
            enabled: !isSaving,
            textCapitalization: TextCapitalization.characters,
            decoration: InputDecoration(
              labelText: 'SAC Code',
              hintText: 'Enter service SAC code (e.g. 998233)',
              prefixIcon: const Icon(
                Icons.qr_code_2_rounded,
                color: Color(0xFF00897B),
              ),
              filled: true,
              fillColor: const Color(0xFFF8FAFC),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
              ),
              focusedBorder: const OutlineInputBorder(
                borderRadius: BorderRadius.all(Radius.circular(12)),
                borderSide: BorderSide(color: Color(0xFF00897B), width: 1.5),
              ),
            ),
          ),

          const SizedBox(height: 6),

          // Common SAC Quick Select Chips
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              _sacChip('998233 (Tax)', () {
                sacCode.text = '998233';
                setState(() {});
              }),
              _sacChip('998231 (Accounts)', () {
                sacCode.text = '998231';
                setState(() {});
              }),
              _sacChip('998232 (Audit)', () {
                sacCode.text = '998232';
                setState(() {});
              }),
              _sacChip('998311 (Consultancy)', () {
                sacCode.text = '998311';
                setState(() {});
              }),
              _sacChip('998319 (Business Support)', () {
                sacCode.text = '998319';
                setState(() {});
              }),
            ],
          ),

          const SizedBox(height: 12),

          Row(
            children: [
              // QUANTITY
              Expanded(
                child: TextField(
                  controller:
                      quantity,
                  enabled:
                      !isSaving,
                  keyboardType:
                      const TextInputType
                          .numberWithOptions(
                    decimal: true,
                  ),
                  onChanged: (_) {
                    setState(() {});
                    calculateTotal();
                  },
                  decoration:
                      InputDecoration(
                    labelText:
                        'Quantity',
                    prefixIcon:
                        const Icon(
                      Icons
                          .numbers_rounded,
                      color: Color(0xFF00897B),
                    ),
                    filled: true,
                    fillColor:
                        const Color(0xFFF8FAFC),
                    border:
                        OutlineInputBorder(
                      borderRadius:
                          BorderRadius
                              .circular(
                        12,
                      ),
                      borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                    ),
                    focusedBorder: const OutlineInputBorder(
                      borderRadius: BorderRadius.all(Radius.circular(12)),
                      borderSide: BorderSide(color: Color(0xFF00897B), width: 1.5),
                    ),
                  ),
                ),
              ),

              const SizedBox(width: 10),

              // RATE
              Expanded(
                child: TextField(
                  controller:
                      rate,
                  enabled:
                      !isSaving,
                  keyboardType:
                      const TextInputType
                          .numberWithOptions(
                    decimal: true,
                  ),
                  onChanged: (_) {
                    setState(() {});
                    calculateTotal();
                  },
                  decoration:
                      InputDecoration(
                    labelText:
                        'Rate',
                    prefixText:
                        '₹ ',
                    prefixIcon:
                        const Icon(
                      Icons
                          .currency_rupee_rounded,
                      color: Color(0xFF00897B),
                    ),
                    filled: true,
                    fillColor:
                        const Color(0xFFF8FAFC),
                    border:
                        OutlineInputBorder(
                      borderRadius:
                          BorderRadius
                              .circular(
                        12,
                      ),
                      borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                    ),
                    focusedBorder: const OutlineInputBorder(
                      borderRadius: BorderRadius.all(Radius.circular(12)),
                      borderSide: BorderSide(color: Color(0xFF00897B), width: 1.5),
                    ),
                  ),
                ),
              ),
            ],
          ),

          const SizedBox(height: 12),

          Container(
            width: double.infinity,
            padding:
                const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 10,
            ),
            decoration:
                BoxDecoration(
              color: theme.scaffoldBackgroundColor,
              borderRadius:
                  BorderRadius.circular(
                12,
              ),
              border: Border.all(color: theme.dividerColor),
            ),
            child: Row(
              mainAxisAlignment:
                  MainAxisAlignment
                      .spaceBetween,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.calculate_outlined,
                      size: 16,
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.65),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'Item Subtotal',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                        color: theme.colorScheme.onSurface.withValues(alpha: 0.78),
                      ),
                    ),
                  ],
                ),
                Text(
                  '₹ ${amount.toStringAsFixed(2)}',
                  style:
                      const TextStyle(
                    fontSize: 16,
                    fontWeight:
                        FontWeight.bold,
                    color: Color(0xFF00897B),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // =====================================================
  // GST TYPE SELECTOR
  // =====================================================

  Widget gstTypeSelector() {
    final theme = Theme.of(context);
    return Container(
      decoration:
          BoxDecoration(
        color: theme.cardColor,
        borderRadius:
            BorderRadius.circular(18),
        border: Border.all(
          color: theme.dividerColor,
        ),
      ),
      child: Column(
        children: [
          gstOption(
            value: 'LOCAL',
            title:
                'Local / Intra-State',
            subtitle:
                'CGST + SGST',
            icon:
                Icons.home_work_outlined,
          ),
          Divider(
            height: 1,
            color: theme.dividerColor,
          ),
          gstOption(
            value: 'INTERSTATE',
            title:
                'Inter-State',
            subtitle:
                'IGST',
            icon:
                Icons
                    .local_shipping_outlined,
          ),
          Divider(
            height: 1,
            color: theme.dividerColor,
          ),
          gstOption(
            value: 'WITHOUT_GST',
            title:
                'Without GST',
            subtitle:
                'No GST • GST 0%',
            icon:
                Icons
                    .money_off_csred_outlined,
          ),
        ],
      ),
    );
  }

  // =====================================================
  // GST OPTION
  // =====================================================

  Widget gstOption({
    required String value,
    required String title,
    required String subtitle,
    required IconData icon,
  }) {
    final selected =
        gstType == value;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final activeAccent =
        isDark ? AppColors.sapphireBright : primaryRed;

    return InkWell(
      onTap: isSaving
          ? null
          : () {
              changeGstType(value);
            },
      child: Container(
        width: double.infinity,
        padding:
            const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 14,
        ),
        decoration:
            BoxDecoration(
          color: selected
              ? activeAccent.withValues(alpha: isDark ? 0.14 : 0.06)
              : theme.cardColor,
          borderRadius:
              BorderRadius.circular(16),
        ),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration:
                  BoxDecoration(
                color: selected
                    ? activeAccent
                    : theme.scaffoldBackgroundColor,
                borderRadius:
                    BorderRadius.circular(
                  13,
                ),
              ),
              child: Icon(
                icon,
                color: selected
                    ? Colors.white
                    : theme.colorScheme.onSurface.withValues(alpha: 0.72),
                size: 22,
              ),
            ),

            const SizedBox(width: 13),

            Expanded(
              child: Column(
                crossAxisAlignment:
                    CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style:
                        TextStyle(
                      fontSize: 15,
                      fontWeight:
                          FontWeight.w700,
                      color: selected
                          ? activeAccent
                          : theme.colorScheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    style:
                        TextStyle(
                      fontSize: 12,
                      color: theme.colorScheme.onSurface
                          .withValues(alpha: 0.65),
                    ),
                  ),
                ],
              ),
            ),

            AnimatedContainer(
              duration:
                  const Duration(
                milliseconds: 180,
              ),
              width: 24,
              height: 24,
              decoration:
                  BoxDecoration(
                shape:
                    BoxShape.circle,
                color: selected
                    ? activeAccent
                    : Colors.transparent,
                border: Border.all(
                  color: selected
                      ? activeAccent
                      : theme.dividerColor,
                  width: 2,
                ),
              ),
              child: selected
                  ? const Icon(
                      Icons.check,
                      size: 15,
                      color:
                          Colors.white,
                    )
                  : null,
            ),
          ],
        ),
      ),
    );
  }

  // =====================================================
  // AMOUNT ROW
  // =====================================================

  Widget amountRow(
    String title,
    String amount, {
    bool bold = false,
  }) {
    final onSurface = Theme.of(context).colorScheme.onSurface;
    return Row(
      mainAxisAlignment:
          MainAxisAlignment.spaceBetween,
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize:
                bold ? 16 : 14,
            fontWeight:
                bold
                    ? FontWeight.bold
                    : FontWeight.w500,
            color: onSurface,
          ),
        ),
        Text(
          amount,
          style: TextStyle(
            fontSize:
                bold ? 17 : 14,
            fontWeight:
                bold
                    ? FontWeight.bold
                    : FontWeight.w600,
            color: onSurface,
          ),
        ),
      ],
    );
  }

  // =====================================================
  // BUILD
  // =====================================================

  @override
  Widget build(
    BuildContext context,
  ) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accentBtnBg =
        isDark ? AppColors.sapphireBright : const Color(0xFF0F172A);

    final gstPercent =
        double.tryParse(
              gstController.text.trim(),
            ) ??
            0;

    final halfGst =
        gstPercent / 2;

    final withoutGst =
        gstType == 'WITHOUT_GST';

    return Scaffold(
      backgroundColor:
          theme.scaffoldBackgroundColor,

      // =================================================
      // APP BAR
      // =================================================

      appBar: AppBar(
        backgroundColor:
            darkBlack,
        foregroundColor:
            Colors.white,
        elevation: 0,
        title: Column(
          crossAxisAlignment:
              CrossAxisAlignment.start,
          children: [
            Text(
              isEditMode
                  ? (docType == 'QUOTATION'
                      ? 'Edit Quotation'
                      : docType == 'PROFORMA'
                          ? 'Edit Proforma'
                          : docType == 'CREDIT_NOTE'
                              ? 'Edit Credit Note'
                              : 'Edit Invoice')
                  : (docType == 'QUOTATION'
                      ? 'New Quotation'
                      : docType == 'PROFORMA'
                          ? 'New Proforma'
                          : docType == 'CREDIT_NOTE'
                              ? 'New Credit Note'
                              : 'Create Tax Invoice'),
              style:
                  const TextStyle(
                fontSize: 20,
                fontWeight:
                    FontWeight.bold,
              ),
            ),
            Text(
              isEditMode
                  ? existingInvoiceNumber
                  : 'PS Tax Consultancy',
              style:
                  const TextStyle(
                fontSize: 10,
                color:
                    Colors.white60,
              ),
            ),
          ],
        ),
      ),

      // =================================================
      // BODY
      // =================================================

      body: isLoadingEdit
          ? Center(
              child: CircularProgressIndicator(
                color: theme.colorScheme.primary,
              ),
            )
          : SingleChildScrollView(
              padding:
                  const EdgeInsets.fromLTRB(
                16,
                18,
                16,
                30,
              ),
              child: Column(
                crossAxisAlignment:
                    CrossAxisAlignment.start,
                children: [
                  // =================================================
                  // INVOICE DETAILS & CUSTOM NUMBERING
                  // =================================================

                  _buildInvoiceDetailsCard(),

                  const SizedBox(height: 20),

                  // =================================================
                  // CUSTOMER
                  // =================================================

                  Text(
                    'Customer',
                    style: TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.bold,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),

                  const SizedBox(height: 10),

                  customerCard(),

                  const SizedBox(height: 24),

                  // =================================================
                  // SERVICES
                  // =================================================

                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      Text(
                        'Services',
                        style: TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.bold,
                          color: theme.colorScheme.onSurface,
                        ),
                      ),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          ElevatedButton.icon(
                            onPressed: isSaving ? null : _pickFromCatalog,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: accentBtnBg,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                              elevation: 1,
                            ),
                            icon: const Icon(Icons.inventory_2_outlined, size: 15, color: Colors.white),
                            label: const Text(
                              'Catalog',
                              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                            ),
                          ),
                          OutlinedButton.icon(
                            onPressed: isSaving ? null : showServicePicker,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: theme.colorScheme.onSurface,
                              side: BorderSide(color: theme.dividerColor),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                            ),
                            icon: const Icon(Icons.list_alt_rounded, size: 15),
                            label: const Text(
                              'Quick',
                              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11.5),
                            ),
                          ),
                          OutlinedButton.icon(
                            onPressed: isSaving ? null : addServiceItem,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: theme.colorScheme.onSurface,
                              side: BorderSide(
                                color: theme.dividerColor,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            ),
                            icon: const Icon(
                              Icons.add_rounded,
                              size: 16,
                            ),
                            label: const Text(
                              'Add Item',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),

                  const SizedBox(height: 12),

                  // =================================================
                  // SERVICE ITEMS
                  // =================================================

                  ...List.generate(
                    serviceItems.length,
                    (index) =>
                        serviceItemCard(index),
                  ),

                  const SizedBox(height: 5),

                  // =================================================
                  // GST INFORMATION
                  // =================================================

                  Text(
                    'GST Information',
                    style: TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.bold,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),

                  const SizedBox(height: 12),

                  invoiceField(
                    label:
                        'GST Rate',
                    icon:
                        Icons.percent_rounded,
                    controller:
                        gstController,
                    keyboardType:
                        const TextInputType
                            .numberWithOptions(
                      decimal: true,
                    ),
                    suffixText:
                        '%',
                    enabled:
                        !withoutGst &&
                            !isSaving,
                    onChanged: (_) {
                      calculateTotal();
                    },
                  ),

                  if (!withoutGst) ...[
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [0, 5, 12, 18, 28].map((slab) {
                            final currentSlab =
                                double.tryParse(gstController.text.trim()) ?? -1;
                            final isSel = (currentSlab - slab).abs() < 0.01;
                            return Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ChoiceChip(
                                label: Text('$slab% GST'),
                                selected: isSel,
                                selectedColor: accentBtnBg,
                                backgroundColor: theme.cardColor,
                                labelStyle: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: isSel
                                      ? Colors.white
                                      : theme.colorScheme.onSurface,
                                ),
                                showCheckmark: false,
                                visualDensity: VisualDensity.compact,
                                onSelected: isSaving
                                    ? null
                                    : (_) {
                                        gstController.text = slab.toString();
                                        calculateTotal();
                                      },
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                    ),
                    Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      decoration: BoxDecoration(
                        color: theme.cardColor,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: theme.dividerColor),
                      ),
                      child: SwitchListTile.adaptive(
                        dense: true,
                        title: Text(
                          'Rate Includes GST (Tax Inclusive)',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: theme.colorScheme.onSurface,
                          ),
                        ),
                        subtitle: const Text(
                          'Auto back-calculates Taxable Value & GST from entered rate',
                          style: TextStyle(fontSize: 11),
                        ),
                        value: taxInclusive,
                        activeTrackColor: accentBtnBg,
                        onChanged: isSaving
                            ? null
                            : (v) {
                                setState(() => taxInclusive = v);
                                calculateTotal();
                              },
                      ),
                    ),
                  ],

                  if (withoutGst)
                    Container(
                      width:
                          double.infinity,
                      margin:
                          const EdgeInsets.only(
                        bottom: 15,
                      ),
                      padding:
                          const EdgeInsets.all(
                        12,
                      ),
                      decoration:
                          BoxDecoration(
                        color: isDark
                            ? Colors.green.withValues(alpha: 0.14)
                            : const Color(0xFFE8F5E9),
                        borderRadius:
                            BorderRadius
                                .circular(
                          12,
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.check_circle_outline,
                            color: isDark ? Colors.green.shade300 : Colors.green,
                            size: 20,
                          ),
                          const SizedBox(
                            width: 8,
                          ),
                          Expanded(
                            child: Text(
                              'GST is not applicable. GST rate has been set to 0%.',
                              style: TextStyle(
                                color: isDark
                                    ? Colors.green.shade300
                                    : Colors.green,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                  // =================================================
                  // GST TYPE
                  // =================================================

                  Text(
                    'GST Type',
                    style: TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.bold,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),

                  const SizedBox(height: 10),

                  gstTypeSelector(),

                  const SizedBox(height: 24),

                  // =================================================
                  // AMOUNT DETAILS
                  // =================================================

                  Text(
                    'Amount Details',
                    style: TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.bold,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),

                  const SizedBox(height: 10),

                  Container(
                    width:
                        double.infinity,
                    padding:
                        const EdgeInsets.all(
                      18,
                    ),
                    decoration:
                        BoxDecoration(
                      color: theme.cardColor,
                      borderRadius:
                          BorderRadius.circular(
                        18,
                      ),
                      border:
                          Border.all(
                        color: theme.dividerColor,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black
                              .withValues(
                            alpha: isDark ? 0.16 : 0.04,
                          ),
                          blurRadius: 10,
                          offset:
                              const Offset(
                            0,
                            4,
                          ),
                        ),
                      ],
                    ),
                    child: Column(
                      children: [
                        amountRow(
                          'Taxable Amount',
                          '₹ ${subtotal.toStringAsFixed(2)}',
                        ),
                        const SizedBox(height: 10),
                        // Vyapar Discount + Auto Round-off Controls
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: discountController,
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                decoration: InputDecoration(
                                  labelText: discountIsPercent ? 'Discount (%)' : 'Discount (₹)',
                                  isDense: true,
                                  suffixIcon: TextButton(
                                    onPressed: () {
                                      setState(() => discountIsPercent = !discountIsPercent);
                                      calculateTotal();
                                    },
                                    child: Text(
                                      discountIsPercent ? '%' : '₹',
                                      style: const TextStyle(fontWeight: FontWeight.w900),
                                    ),
                                  ),
                                ),
                                onChanged: (_) => calculateTotal(),
                              ),
                            ),
                            const SizedBox(width: 10),
                            FilterChip(
                              label: const Text('Round Off', style: TextStyle(fontSize: 11.5)),
                              selected: autoRoundOff,
                              onSelected: (v) {
                                setState(() => autoRoundOff = v);
                                calculateTotal();
                              },
                            ),
                          ],
                        ),
                        if (discountAmount > 0.001) ...[
                          const SizedBox(height: 8),
                          amountRow(
                            discountPercent > 0
                                ? 'Discount (${discountPercent.toStringAsFixed(1)}%)'
                                : 'Discount (Flat)',
                            '- ₹ ${discountAmount.toStringAsFixed(2)}',
                          ),
                        ],
                        if (roundOffAmount.abs() > 0.001) ...[
                          const SizedBox(height: 6),
                          amountRow(
                            'Round Off',
                            '${roundOffAmount >= 0 ? '+' : ''}₹ ${roundOffAmount.toStringAsFixed(2)}',
                          ),
                        ],
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: govtFeeController,
                                keyboardType: const TextInputType.numberWithOptions(
                                  decimal: true,
                                ),
                                decoration: const InputDecoration(
                                  labelText: 'Govt Fee Reimb. (No GST u/r 33)',
                                  isDense: true,
                                ),
                                onChanged: (_) => calculateTotal(),
                              ),
                            ),
                            if (_customerGovtFeeRecoverable > 0.01) ...[
                              const SizedBox(width: 8),
                              ActionChip(
                                label: Text(
                                  'Add ₹${_customerGovtFeeRecoverable.toStringAsFixed(0)}',
                                  style: const TextStyle(fontSize: 11),
                                ),
                                onPressed: () {
                                  govtFeeController.text =
                                      _customerGovtFeeRecoverable.toStringAsFixed(2);
                                  calculateTotal();
                                },
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 12),

                        if (gstType ==
                            'LOCAL') ...[
                          amountRow(
                            'CGST (${halfGst.toStringAsFixed(2)}%)',
                            '₹ ${cgst.toStringAsFixed(2)}',
                          ),

                          const SizedBox(
                            height: 12,
                          ),

                          amountRow(
                            'SGST (${halfGst.toStringAsFixed(2)}%)',
                            '₹ ${sgst.toStringAsFixed(2)}',
                          ),
                        ],

                        if (gstType ==
                            'INTERSTATE')
                          amountRow(
                            'IGST (${gstPercent.toStringAsFixed(2)}%)',
                            '₹ ${igst.toStringAsFixed(2)}',
                          ),

                        if (gstType ==
                            'WITHOUT_GST')
                          amountRow(
                            'GST',
                            '₹ 0.00',
                          ),

                        const SizedBox(
                          height: 15,
                        ),

                        Divider(
                          color:
                              Colors.grey.shade300,
                        ),

                        const SizedBox(
                          height: 12,
                        ),

                        amountRow(
                          'Total GST',
                          '₹ ${gstAmount.toStringAsFixed(2)}',
                          bold: true,
                        ),

                        if (govtFeeAmount > 0.001) ...[
                          const SizedBox(height: 8),
                          amountRow(
                            'Govt Fee (Non-GST u/r 33)',
                            '₹ ${govtFeeAmount.toStringAsFixed(2)}',
                          ),
                        ],

                        const SizedBox(
                          height: 15,
                        ),

                        // =================================================
                        // GRAND TOTAL
                        // =================================================

                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 16,
                          ),
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              colors: [Color(0xFF0F172A), Color(0xFF1E293B)],
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            ),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: const Color(0xFF334155),
                              width: 1.2,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: const Color(0xFF0F172A).withValues(alpha: 0.25),
                                blurRadius: 16,
                                offset: const Offset(0, 6),
                              ),
                            ],
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Row(
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.all(5),
                                        decoration: BoxDecoration(
                                          color: Colors.white.withValues(alpha: 0.12),
                                          borderRadius: BorderRadius.circular(6),
                                        ),
                                        child: const Icon(
                                          Icons.receipt_long_rounded,
                                          size: 16,
                                          color: Colors.white,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      const Text(
                                        'GRAND TOTAL',
                                        style: TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w800,
                                          color: Color(0xFFE2E8F0),
                                          letterSpacing: 1.2,
                                        ),
                                      ),
                                    ],
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: Colors.white.withValues(alpha: 0.12),
                                      borderRadius: BorderRadius.circular(20),
                                      border: Border.all(
                                        color: Colors.white.withValues(alpha: 0.24),
                                      ),
                                    ),
                                    child: Text(
                                      withoutGst
                                          ? 'Non-GST'
                                          : gstType == 'INTERSTATE'
                                              ? 'IGST'
                                              : 'CGST+SGST',
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                crossAxisAlignment: CrossAxisAlignment.baseline,
                                textBaseline: TextBaseline.alphabetic,
                                children: [
                                  Text(
                                    'Net Payable',
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w500,
                                      color: Colors.white.withValues(alpha: 0.75),
                                    ),
                                  ),
                                  Text(
                                    '₹ ${total.toStringAsFixed(2)}',
                                    style: const TextStyle(
                                      fontSize: 24,
                                      fontWeight: FontWeight.w800,
                                      color: Colors.white,
                                      letterSpacing: -0.5,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Taxable: ₹${(subtotal - discountAmount).clamp(0.0, double.infinity).toStringAsFixed(2)}  •  Tax: ₹${gstAmount.toStringAsFixed(2)}',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: Colors.white.withValues(alpha: 0.5),
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 14),

                  // Due Date + Instant Settlement (Vyapar Counter Billing)
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: theme.cardColor,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: theme.dividerColor),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.event_available_rounded,
                                size: 18, color: theme.colorScheme.onSurface),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Due / Validity Date: ${selectedDueDate.day.toString().padLeft(2, '0')}-${selectedDueDate.month.toString().padLeft(2, '0')}-${selectedDueDate.year}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12.5,
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: isSaving ? null : _pickDueDate,
                              child: const Text('Change'),
                            ),
                          ],
                        ),
                        Wrap(
                          spacing: 6,
                          children: [
                            for (final d in const [
                              (0, 'Due Today'),
                              (7, 'Net 7d'),
                              (15, 'Net 15d'),
                              (30, 'Net 30d'),
                            ])
                              ActionChip(
                                visualDensity: VisualDensity.compact,
                                label: Text(d.$2, style: const TextStyle(fontSize: 10.5)),
                                onPressed: () => setState(() {
                                  selectedDueDate = selectedInvoiceDate.add(Duration(days: d.$1));
                                }),
                              ),
                          ],
                        ),
                        if (!isEditMode && docType == 'INVOICE') ...[
                          const Divider(height: 20),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Text(
                                  'Payment Received Now (Counter Bill)',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 12.5,
                                    color: theme.colorScheme.onSurface,
                                  ),
                                ),
                              ),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Text('Full Paid', style: TextStyle(fontSize: 11.5)),
                                  Checkbox(
                                    value: markPaidFull,
                                    onChanged: (v) {
                                      setState(() {
                                        markPaidFull = v ?? false;
                                        if (markPaidFull) {
                                          instantPaidController.text = total.toStringAsFixed(2);
                                        } else {
                                          instantPaidController.clear();
                                        }
                                      });
                                    },
                                  ),
                                ],
                              ),
                            ],
                          ),
                          Row(
                            children: [
                              Expanded(
                                flex: 3,
                                child: TextField(
                                  controller: instantPaidController,
                                  keyboardType:
                                      const TextInputType.numberWithOptions(decimal: true),
                                  decoration: const InputDecoration(
                                    labelText: 'Received Amount (₹)',
                                    prefixText: '₹ ',
                                    isDense: true,
                                  ),
                                  onChanged: (_) => setState(() => markPaidFull = false),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                flex: 2,
                                  child: DropdownButtonFormField<String>(
                                  key: ValueKey(availablePaymentModes.join('|')),
                                  initialValue: availablePaymentModes.contains(
                                          instantPaymentMode)
                                      ? instantPaymentMode
                                      : availablePaymentModes.first,
                                  isExpanded: true,
                                  decoration: const InputDecoration(
                                    labelText: 'Mode',
                                    isDense: true,
                                  ),
                                  items: availablePaymentModes
                                      .map((m) => DropdownMenuItem(value: m, child: Text(m, style: const TextStyle(fontSize: 12))))
                                      .toList(),
                                  onChanged: (v) {
                                    if (v != null) setState(() => instantPaymentMode = v);
                                  },
                                ),
                              ),
                            ],
                          ),
                          if (!isEditMode &&
                              docType == 'INVOICE' &&
                              _customerAdvanceCredit > 0.01) ...[
                            const Divider(height: 18),
                            Container(
                              decoration: BoxDecoration(
                                color: AppColors.emeraldSoft,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                    color: AppColors.emeraldBorder),
                              ),
                              child: SwitchListTile(
                                dense: true,
                                value: _applyAdvanceOnSave,
                                activeThumbColor: AppColors.emerald,
                                title: Text(
                                  'Auto-Adjust Advance Credit (₹${_customerAdvanceCredit.toStringAsFixed(2)})',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 12.5,
                                    color: AppColors.emerald,
                                  ),
                                ),
                                subtitle: const Text(
                                  'Automatically settles this invoice from client advance balance on save',
                                  style: TextStyle(fontSize: 11),
                                ),
                                onChanged: (val) =>
                                    setState(() => _applyAdvanceOnSave = val),
                              ),
                            ),
                          ],
                        ],
                        if (_firmProfiles.length > 1) ...[
                          const SizedBox(height: 10),
                          DropdownButtonFormField<int>(
                            initialValue: _selectedFirmId,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Billing Firm / Branch Profile',
                              isDense: true,
                              prefixIcon: Icon(Icons.domain_rounded, size: 18),
                            ),
                            items: _firmProfiles.map((f) {
                              final fid = (f['id'] as num?)?.toInt();
                              final fn = (f['firm_name'] ?? 'Firm').toString();
                              final gstin = (f['gstin'] ?? '').toString();
                              return DropdownMenuItem<int>(
                                value: fid,
                                child: Text(
                                  gstin.isNotEmpty ? '$fn ($gstin)' : fn,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 12.5),
                                ),
                              );
                            }).toList(),
                            onChanged: (v) =>
                                setState(() => _selectedFirmId = v),
                          ),
                        ],
                        const SizedBox(height: 10),
                        TextField(
                          controller: notesController,
                          maxLines: 2,
                          decoration: const InputDecoration(
                            labelText: 'Remarks / Delivery Note (Optional)',
                            isDense: true,
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 14),

                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      color: theme.cardColor,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: theme.dividerColor),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: isDark ? 0.14 : 0.03),
                          blurRadius: 8,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.verified_user_rounded,
                            color: theme.colorScheme.onSurface, size: 20),
                        const SizedBox(width: 10),
                        Text(
                          'Prepared by:',
                          style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                              color: theme.colorScheme.onSurface.withValues(alpha: 0.65)),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: preparedByController,
                            decoration: const InputDecoration(
                              hintText: 'Staff Name / Signature',
                              border: InputBorder.none,
                              isDense: true,
                            ),
                            style: const TextStyle(
                                fontWeight: FontWeight.w600, fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 25),

                  // =================================================
                  // SAVE / UPDATE
                  // =================================================

                  if (!isEditMode) ...[
                    Row(
                      children: [
                        Expanded(
                          child: SizedBox(
                            height: 52,
                            child: OutlinedButton.icon(
                              onPressed: isSaving || isLoadingEdit
                                  ? null
                                  : () => saveInvoice(openDetailsAfterSave: false),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: theme.colorScheme.onSurface,
                                side: BorderSide(
                                  color: theme.dividerColor,
                                  width: 1.4,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                ),
                              ),
                              icon: const Icon(Icons.save_rounded, size: 18),
                              label: Text(
                                isSaving ? 'Saving...' : 'Save Only',
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 2,
                          child: SizedBox(
                            height: 52,
                            child: ElevatedButton.icon(
                              onPressed: isSaving || isLoadingEdit
                                  ? null
                                  : () => saveInvoice(openDetailsAfterSave: true),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: accentBtnBg,
                                foregroundColor: Colors.white,
                                disabledBackgroundColor: Colors.grey.shade400,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                elevation: 4,
                              ),
                              icon: isSaving
                                  ? const SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2.2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : const Icon(
                                      Icons.picture_as_pdf_rounded,
                                      color: Colors.white,
                                      size: 19,
                                    ),
                              label: Text(
                                isSaving
                                    ? 'Saving...'
                                    : (withoutGst
                                        ? 'Save & Print PDF'
                                        : 'Save & Print GST Bill'),
                                style: const TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ] else
                    SizedBox(
                      width: double.infinity,
                      height: 54,
                      child: ElevatedButton.icon(
                        onPressed:
                            isSaving || isLoadingEdit ? null : saveInvoice,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: accentBtnBg,
                          foregroundColor: Colors.white,
                          disabledBackgroundColor: Colors.grey.shade400,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                            side: const BorderSide(
                              color: Color(0xFF334155),
                              width: 1,
                            ),
                          ),
                          elevation: 4,
                        ),
                        icon: isSaving
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(
                                Icons.update_rounded,
                                color: Colors.white,
                              ),
                        label: Text(
                          isSaving ? 'Updating Invoice...' : 'Update Invoice',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 0.3,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
    );
  }

  Widget _sacChip(String label, VoidCallback onTap) {
    return InkWell(
      onTap: isSaving ? null : onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: const Color(0xFFF1F5F9),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: const Color(0xFFCBD5E1)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.tag_rounded, size: 11, color: Color(0xFF00897B)),
            const SizedBox(width: 4),
            Text(
              label,
              style: const TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                color: Color(0xFF334155),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
