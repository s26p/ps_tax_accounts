import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../database/database_helper.dart';
import '../services/csv_export_service.dart';
import '../services/firestore_sync_service.dart';
import '../services/gst_lookup_service.dart';
import '../services/gst_tally_export_service.dart';
import '../services/payment_reminder_service.dart';
import '../services/tax_report_pdf_service.dart';
import '../theme/app_theme.dart';
import '../utils/financial_year.dart';
import '../widgets/app_lock_gate.dart';

const Color _primaryRed = Color(0xFF0F172A);
const Color _darkBlack = Color(0xFF0F172A);

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key});

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  final DatabaseHelper _database = DatabaseHelper.instance;

  bool _isLoading = true;
  bool _isExporting = false;

  String _selectedReport = 'Monthly Billing';
  String _selectedFy = FinancialYear.allTime;

  DateTime _selectedMonth = DateTime.now();

  DateTime _fromDate = DateTime(
    DateTime.now().year,
    DateTime.now().month,
    1,
  );

  DateTime _toDate = DateTime.now();

  double _totalBilling = 0;
  double _totalCollected = 0;
  List<Map<String, dynamic>> _gstr9Rows = [];

  List<Map<String, dynamic>> _customers = [];
  List<Map<String, dynamic>> _payments = [];
  List<Map<String, dynamic>> _invoices = [];
  List<Map<String, dynamic>> _expenses = [];
  List<Map<String, dynamic>> _hsnSummary = [];
  Map<String, dynamic> _tdsReport = {};
  String _homeStateCode = '33';
  String _supplierGstin = '';
  String _companyName = 'PS Tax Consultancy';
  double _overdueInterestRate = 18.0;

  @override
  void initState() {
    super.initState();
    _loadReports();
    FirestoreSyncService.instance.syncEventNotifier.addListener(_onRemoteSync);
  }

  void _onRemoteSync() {
    if (mounted) _loadReports();
  }

  @override
  void dispose() {
    FirestoreSyncService.instance.syncEventNotifier
        .removeListener(_onRemoteSync);
    super.dispose();
  }

  String _money(num value) => '₹${value.toStringAsFixed(2)}';

  String _pdfMoney(num value) => 'Rs. ${value.toStringAsFixed(2)}';

  double _number(dynamic value) {
    if (value is num) return value.toDouble();
    return double.tryParse(value?.toString() ?? '') ?? 0;
  }

  DateTime? _parseDate(dynamic value) => FinancialYear.parseDate(value);

  DateTime _dateOnly(DateTime date) =>
      DateTime(date.year, date.month, date.day);

  String _date(dynamic value) {
    final parsed = _parseDate(value);
    if (parsed == null) return value?.toString() ?? '-';

    return '${parsed.day.toString().padLeft(2, '0')}-'
        '${parsed.month.toString().padLeft(2, '0')}-'
        '${parsed.year}';
  }

  String _customerName(dynamic customerId) {
    for (final customer in _customers) {
      if (customer['id'].toString() == customerId.toString()) {
        final bName = customer['business_name']?.toString().trim() ?? '';
        final cName = (customer['name'] ??
                customer['customer_name'] ??
                'Customer ${customer['id']}')
            .toString()
            .trim();
        return bName.isNotEmpty ? bName : cName;
      }
    }

    return 'Customer $customerId';
  }

  String _customerDisplayName(Map<String, dynamic> customer) {
    final bName = customer['business_name']?.toString().trim() ?? '';
    final id = customer['id'];
    final cName = (customer['name'] ??
            customer['customer_name'] ??
            'Customer $id')
        .toString()
        .trim();

    return bName.isNotEmpty ? bName : cName;
  }

  String get _monthLabel {
    const months = [
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December',
    ];

    return '${months[_selectedMonth.month - 1]} ${_selectedMonth.year}';
  }

  String get _dateRangeLabel =>
      '${_date(_fromDate)}  to  ${_date(_toDate)}';

  Future<void> _loadReports() async {
    if (mounted) {
      setState(() => _isLoading = true);
    }

    try {
      final results = await Future.wait([
        _database.getTotalInvoiceAmount(),
        _database.getTotalPaidAmount(),
        _database.getCustomers(),
        _database.getAllPayments(),
        _database.getInvoices(),
        SharedPreferences.getInstance(),
        _database.getHsnSacSummaryReport(fyLabel: _selectedFy),
        _database.getTdsSummaryReport(fyLabel: _selectedFy),
        _database.getExpenses(fyLabel: _selectedFy),
        _database.getGstr9AnnualSummary(_selectedFy),
      ]);
      final billing = results[0] as double;
      final collected = results[1] as double;
      final customers = results[2] as List<Map<String, dynamic>>;
      final payments = results[3] as List<Map<String, dynamic>>;
      final invoices = results[4] as List<Map<String, dynamic>>;
      final prefs = results[5] as SharedPreferences;
      final hsnRows = results[6] as List<Map<String, dynamic>>;
      final tdsRep = results[7] as Map<String, dynamic>;
      final expenses = results[8] as List<Map<String, dynamic>>;
      final gstr9Rows = results[9] as List<Map<String, dynamic>>;
      final homeGstin =
          (prefs.getString('business_gstin') ?? '').trim().toUpperCase();
      final bizName =
          (prefs.getString('business_name') ?? '').trim();
      final homeState = homeGstin.length >= 2 &&
              GstLookupService.stateMap.containsKey(homeGstin.substring(0, 2))
          ? homeGstin.substring(0, 2)
          : '33';

      if (!mounted) return;

      setState(() {
        _totalBilling = billing;
        _totalCollected = collected;
        _customers = customers;
        _payments = payments;
        _invoices = invoices;
        _expenses = expenses;
        _gstr9Rows = gstr9Rows;
        _hsnSummary = hsnRows;
        _tdsReport = tdsRep;
        _homeStateCode = homeState;
        _supplierGstin = homeGstin;
        _companyName = bizName.isNotEmpty ? bizName : 'PS Tax Consultancy';
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() => _isLoading = false);

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Unable to load reports: $e')),
      );
    }
  }

  Map<String, dynamic>? _getCustomer(dynamic customerId) {
    for (final customer in _customers) {
      if (customer['id'].toString() == customerId.toString()) {
        return customer;
      }
    }
    return null;
  }

  double _netTaxable(Map<String, dynamic> inv) {
    final rawSub = _number(inv['subtotal']);
    final disc = _number(inv['discount_amount']);
    final tot = _number(inv['total']);
    final gst = _number(inv['gst_amount']);
    final base = rawSub > 0 ? rawSub : (tot - gst).clamp(0.0, double.infinity);
    return (base - disc).clamp(0.0, double.infinity);
  }

  List<Map<String, dynamic>> get _filteredInvoices {
    final realInvoices = _invoices.where((inv) {
      final dt = (inv['doc_type'] ?? 'INVOICE').toString().trim().toUpperCase();
      return dt.isEmpty || dt == 'INVOICE';
    }).toList();
    if (_selectedFy == FinancialYear.allTime) return realInvoices;
    return realInvoices
        .where((inv) => FinancialYear.matches(inv['invoice_date'], _selectedFy))
        .toList();
  }

  List<Map<String, dynamic>> get _filteredCreditNotes {
    final cns = _invoices.where((inv) {
      final dt = (inv['doc_type'] ?? '').toString().trim().toUpperCase();
      return dt == 'CREDIT_NOTE';
    }).toList();
    if (_selectedFy == FinancialYear.allTime) return cns;
    return cns
        .where((inv) => FinancialYear.matches(inv['invoice_date'], _selectedFy))
        .toList();
  }

  double get _displayBilling {
    if (_selectedFy == FinancialYear.allTime) return _totalBilling;
    final gross =
        _filteredInvoices.fold(0.0, (s, inv) => s + _number(inv['total']));
    final cn =
        _filteredCreditNotes.fold(0.0, (s, inv) => s + _number(inv['total']));
    return (gross - cn).clamp(0.0, double.infinity);
  }

  double get _displayCollected {
    if (_selectedFy == FinancialYear.allTime) return _totalCollected;
    return _filteredPayments.fold(0.0, (s, p) => s + _number(p['amount']));
  }

  double get _displayOutstanding {
    return _customers.fold(
      0.0,
      (s, c) => s + _customerOutstanding(c['id']),
    );
  }

  List<Map<String, dynamic>> get _filteredPayments {
    if (_selectedFy == FinancialYear.allTime) return _payments;
    return _payments
        .where((pay) => FinancialYear.matches(pay['payment_date'], _selectedFy))
        .toList();
  }

  List<Map<String, dynamic>> get _monthlyInvoices {
    return _filteredInvoices.where((invoice) {
      final date = _parseDate(invoice['invoice_date']);

      return date != null &&
          date.year == _selectedMonth.year &&
          date.month == _selectedMonth.month;
    }).toList();
  }

  List<Map<String, dynamic>> get _monthlyCreditNotes {
    return _filteredCreditNotes.where((invoice) {
      final date = _parseDate(invoice['invoice_date']);

      return date != null &&
          date.year == _selectedMonth.year &&
          date.month == _selectedMonth.month;
    }).toList();
  }

  DateTime _clampPickerDate(DateTime d, DateTime min, DateTime max) {
    if (d.isBefore(min)) return min;
    if (d.isAfter(max)) return max;
    return d;
  }

  List<Map<String, dynamic>> get _rangePayments {
    final from = _dateOnly(_fromDate);
    final to = _dateOnly(_toDate);

    return _filteredPayments.where((payment) {
      final date = _parseDate(payment['payment_date']);
      if (date == null) return false;

      final day = _dateOnly(date);
      return !day.isBefore(from) && !day.isAfter(to);
    }).toList();
  }

  Future<void> _chooseMonth() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _clampPickerDate(
        _selectedMonth,
        DateTime(2000),
        DateTime(2100),
      ),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      helpText: 'Select any date in the required month',
    );

    if (picked == null || !mounted) return;

    setState(() {
      _selectedMonth = DateTime(picked.year, picked.month);
    });
  }

  Future<void> _chooseFromDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _clampPickerDate(
        _fromDate,
        DateTime(2000),
        DateTime(2100),
      ),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      helpText: 'Select payment report start date',
    );

    if (picked == null || !mounted) return;

    setState(() {
      _fromDate = _dateOnly(picked);

      if (_fromDate.isAfter(_toDate)) {
        _toDate = _fromDate;
      }
    });
  }

  Future<void> _chooseToDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _clampPickerDate(
        _toDate.isBefore(_fromDate) ? _fromDate : _toDate,
        _fromDate,
        DateTime(2100),
      ),
      firstDate: _fromDate,
      lastDate: DateTime(2100),
      helpText: 'Select payment report end date',
    );

    if (picked == null || !mounted) return;

    setState(() {
      _toDate = _dateOnly(picked);
    });
  }

  // CUSTOMER TOTALS

  double _customerGrossInvoiced(dynamic customerId) {
    return _filteredInvoices.where((invoice) {
      return invoice['customer_id'].toString() == customerId.toString();
    }).fold<double>(
      0,
      (sum, invoice) => sum + _number(invoice['total']),
    );
  }

  double _customerBilling(dynamic customerId) {
    return (_customerGrossInvoiced(customerId) -
            _customerCreditNotes(customerId))
        .clamp(0.0, double.infinity);
  }

  double _customerPaid(dynamic customerId) {
    return _filteredPayments.where((payment) {
      return payment['customer_id'].toString() == customerId.toString();
    }).fold<double>(
      0,
      (sum, payment) => sum + _number(payment['amount']),
    );
  }

  double _customerTds(dynamic customerId) {
    return _filteredPayments.where((payment) {
      return payment['customer_id'].toString() == customerId.toString();
    }).fold<double>(
      0,
      (sum, payment) => sum + _number(payment['tds_amount']),
    );
  }

  double _customerCreditNotes(dynamic customerId) {
    return _filteredCreditNotes.where((inv) {
      return inv['customer_id'].toString() == customerId.toString();
    }).fold<double>(
      0,
      (sum, inv) => sum + _number(inv['total']),
    );
  }

  double _customerUnallocatedPaid(dynamic customerId) {
    return _filteredPayments.where((p) {
      final invId = (p['invoice_id'] as num?)?.toInt() ?? 0;
      return invId <= 0 &&
          p['customer_id'].toString() == customerId.toString();
    }).fold<double>(
      0.0,
      (sum, p) => sum + _number(p['amount']) + _number(p['tds_amount']),
    );
  }

  double _customerOutstanding(dynamic customerId) {
    if (_selectedFy == FinancialYear.allTime) {
      return (_customerGrossInvoiced(customerId) -
              _customerCreditNotes(customerId) -
              _customerPaid(customerId) -
              _customerTds(customerId))
          .clamp(0.0, double.infinity);
    }
    final perInvDue = _filteredInvoices.where((inv) {
      return inv['customer_id'].toString() == customerId.toString();
    }).fold<double>(0.0, (sum, inv) {
      final st = (inv['payment_status'] ?? 'PENDING').toString().toUpperCase();
      if (st == 'PAID') return sum;
      final due = _number(inv['total']) - _number(inv['paid_amount']);
      return sum + (due > 0.009 ? due : 0.0);
    });
    return (perInvDue -
            _customerCreditNotes(customerId) -
            _customerUnallocatedPaid(customerId))
        .clamp(0.0, double.infinity);
  }

  // ============================================================
  // GSTR-1 OUTWARD SUPPLIES CSV EXPORT
  // ============================================================

  Future<void> _exportGstr1Csv({bool share = false}) async {
    if (_isExporting) return;
    setState(() => _isExporting = true);

    try {
      final supplies = [
        ..._monthlyInvoices.map((e) => (inv: e, sign: 1.0, isCn: false)),
        ..._monthlyCreditNotes.map((e) => (inv: e, sign: -1.0, isCn: true)),
      ];
      final buffer = StringBuffer();

      // Official GSTR-1 CSV Header
      buffer.writeln(
        '"GSTIN/UIN of Recipient","Receiver Name","Invoice Number","Invoice Date","Invoice Value","Place Of Supply","Reverse Charge","Applicable % of Tax Rate","Invoice Type","E-Commerce GSTIN","Rate","Taxable Value","Cess Amount","SAC Code","CGST Amount","SGST Amount","IGST Amount"',
      );

      for (final row in supplies) {
        final inv = row.inv;
        final sign = row.sign;
        final isCn = row.isCn;
        final invId = (inv['id'] as num?)?.toInt() ?? 0;
        if (invId <= 0) continue;
        final cust = _getCustomer(inv['customer_id']);
        final gstin = (cust?['gstin'] ?? '').toString().trim().toUpperCase();
        final custNameRaw = (cust?['name'] ??
                cust?['customer_name'] ??
                _customerName(inv['customer_id']))
            .toString();
        final invNoRaw = (inv['invoice_number'] ?? 'INV').toString();
        final invDate = _date(inv['invoice_date']);
        final invTotal = (sign * _number(inv['total'])).toStringAsFixed(2);
        final gstType = (inv['gst_type'] ?? 'LOCAL')
            .toString()
            .trim()
            .toUpperCase()
            .replaceAll('-', '_')
            .replaceAll(' ', '_');
        final isWithoutGst = gstType == 'WITHOUT_GST' ||
            gstType == 'NO_GST' ||
            gstType == 'NONE';
        final isInterState = gstType == 'INTER_STATE' ||
            gstType == 'INTERSTATE' ||
            gstType == 'IGST';
        String placeOfSupply;
        if (gstin.length >= 2 && GstLookupService.stateMap.containsKey(gstin.substring(0, 2))) {
          final code = gstin.substring(0, 2);
          placeOfSupply = '$code-${GstLookupService.stateMap[code]}';
        } else if (isInterState) {
          placeOfSupply = '97-Other Territory';
        } else {
          final stateName =
              GstLookupService.stateMap[_homeStateCode] ?? 'Tamil Nadu';
          placeOfSupply = '$_homeStateCode-$stateName';
        }
        final invType = isCn
            ? (gstin.isNotEmpty ? 'Credit Note (9B B2B)' : 'Credit Note (9B B2C)')
            : (gstin.isNotEmpty ? 'Regular B2B' : 'B2C');
        final cGstin = CsvExportService.sanitizeCsvCell(gstin);
        final cName = CsvExportService.sanitizeCsvCell(custNameRaw);
        final cInvNo = CsvExportService.sanitizeCsvCell(invNoRaw);
        final cDate = CsvExportService.sanitizeCsvCell(invDate);
        final cTotal = CsvExportService.sanitizeCsvCell(invTotal);
        final cPos = CsvExportService.sanitizeCsvCell(placeOfSupply);
        final cType = CsvExportService.sanitizeCsvCell(invType);

        final items = await _database.getInvoiceItems(invId);
        final rawSub = _number(inv['subtotal']);
        final invDisc = _number(inv['discount_amount']);
        final itemSubSum = items.fold<double>(
          0.0,
          (sum, item) => sum + _number(item['subtotal']),
        );
        // Current builds persist invoice_items.subtotal net of discount; only scale
        // when loading legacy pre-discount items whose sum still equals gross subtotal.
        final hasPreDiscountItems = invDisc > 0 &&
            rawSub > 0 &&
            (itemSubSum - rawSub).abs() <= 0.05 &&
            rawSub > invDisc;
        final discScale = hasPreDiscountItems
            ? ((rawSub - invDisc) / rawSub).clamp(0.0, 1.0)
            : 1.0;

        if (items.isNotEmpty) {
          final byRate = <String, Map<String, dynamic>>{};
          for (final item in items) {
            final pct = isWithoutGst ? 0.0 : _number(item['gst_percent']);
            final rateKey = pct.toStringAsFixed(2);
            final rawItemSub = _number(item['subtotal']);
            final rawItemTot = _number(item['total']) > 0
                ? _number(item['total'])
                : _number(item['amount']);
            final itemTaxable = item.containsKey('subtotal')
                ? rawItemSub
                : (pct > 0 ? rawItemTot / (1 + pct / 100.0) : rawItemTot);
            final itemTax = itemTaxable * pct / 100.0;
            final itemCgst = _number(item['cgst']) > 0
                ? _number(item['cgst'])
                : (!isInterState && !isWithoutGst ? itemTax / 2.0 : 0.0);
            final itemSgst = _number(item['sgst']) > 0
                ? _number(item['sgst'])
                : (!isInterState && !isWithoutGst ? itemTax / 2.0 : 0.0);
            final itemIgst = _number(item['igst']) > 0
                ? _number(item['igst'])
                : (isInterState && !isWithoutGst ? itemTax : 0.0);
            final rawSac = (item['sac_code'] ?? '').toString().trim();
            final sac = rawSac.isEmpty ? '998233' : rawSac;

            final bucket = byRate.putIfAbsent(
                rateKey,
                () => {
                      'rate': rateKey,
                      'sac': sac,
                      'taxable': 0.0,
                      'cgst': 0.0,
                      'sgst': 0.0,
                      'igst': 0.0,
                    });
            bucket['taxable'] =
                (bucket['taxable'] as double) + sign * itemTaxable * discScale;
            bucket['cgst'] =
                (bucket['cgst'] as double) + sign * itemCgst * discScale;
            bucket['sgst'] =
                (bucket['sgst'] as double) + sign * itemSgst * discScale;
            bucket['igst'] =
                (bucket['igst'] as double) + sign * itemIgst * discScale;
          }

          for (final entry in byRate.values) {
            final cSac = CsvExportService.sanitizeCsvCell(entry['sac']);
            buffer.writeln(
              '$cGstin,$cName,$cInvNo,$cDate,$cTotal,$cPos,"N","",$cType,"","${entry['rate']}","${(entry['taxable'] as double).toStringAsFixed(2)}","0.00",$cSac,"${(entry['cgst'] as double).toStringAsFixed(2)}","${(entry['sgst'] as double).toStringAsFixed(2)}","${(entry['igst'] as double).toStringAsFixed(2)}"',
            );
          }
        } else {
          final rate = _number(inv['gst_percent']).toStringAsFixed(2);
          final taxable = (sign * _netTaxable(inv)).toStringAsFixed(2);
          const sac = '998233';
          final cgst = (sign * _number(inv['cgst'])).toStringAsFixed(2);
          final sgst = (sign * _number(inv['sgst'])).toStringAsFixed(2);
          final igst = (sign * _number(inv['igst'])).toStringAsFixed(2);

          buffer.writeln(
            '$cGstin,$cName,$cInvNo,$cDate,$cTotal,$cPos,"N","",$cType,"","$rate","$taxable","0.00","$sac","$cgst","$sgst","$igst"',
          );
        }
      }

      final csvString = buffer.toString();
      final bytes = CsvExportService.encodeCsvWithBom(csvString);
      final fileName =
          'GSTR1_${_selectedMonth.year}_${_selectedMonth.month.toString().padLeft(2, '0')}.csv';

      Future<void> saveViaPicker() async {
        final savedUri = await AppLockGate.runWithoutLock(
          () => FilePicker.saveFile(
            dialogTitle: 'Save GSTR-1 Outward Supplies CSV / Excel',
            fileName: fileName,
            type: FileType.custom,
            allowedExtensions: ['csv'],
            bytes: bytes,
          ),
        );
        if (savedUri != null) {
          if (!kIsWeb &&
              (savedUri.scheme == 'file' || savedUri.scheme.isEmpty)) {
            final file = File(savedUri.toFilePath());
            await file.writeAsBytes(bytes, flush: true);
          }
        } else if (!kIsWeb) {
          return;
        }
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('GSTR-1 CSV saved successfully: $fileName'),
            backgroundColor: _primaryRed,
          ),
        );
      }

      if (share) {
        try {
          late final ShareResult result;
          if (kIsWeb) {
            result = await AppLockGate.runWithoutLock(
              () => SharePlus.instance.share(
                ShareParams(
                  text: 'GSTR-1 Outward Supplies Report for $_monthLabel',
                  subject: 'GSTR-1 Outward Supplies - PS Tax Consultancy',
                  files: [
                    XFile.fromData(bytes, name: fileName, mimeType: 'text/csv'),
                  ],
                  fileNameOverrides: [fileName],
                ),
              ),
            );
          } else {
            final tempDir = await getTemporaryDirectory();
            final file =
                File('${tempDir.path}${Platform.pathSeparator}$fileName');
            await file.writeAsBytes(bytes, flush: true);
            result = await AppLockGate.runWithoutLock(
              () => SharePlus.instance.share(
                ShareParams(
                  text: 'GSTR-1 Outward Supplies Report for $_monthLabel',
                  subject: 'GSTR-1 Outward Supplies - PS Tax Consultancy',
                  files: [XFile(file.path, name: fileName, mimeType: 'text/csv')],
                  fileNameOverrides: [fileName],
                ),
              ),
            );
          }
          if (result.status == ShareResultStatus.unavailable) {
            await saveViaPicker();
          }
        } on UnimplementedError {
          await saveViaPicker();
        } on MissingPluginException {
          await saveViaPicker();
        } on PlatformException {
          await saveViaPicker();
        }
      } else {
        await saveViaPicker();
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Error exporting GSTR-1: $e'),
          backgroundColor: _primaryRed,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isExporting = false);
      }
    }
  }

  // REPORT DATA

  List<String> get _pdfHeaders {
    switch (_selectedReport) {
      case 'Monthly Billing':
        return ['Invoice No.', 'Customer', 'Date', 'Amount'];

      case 'GSTR-1 Outward Supplies':
        return [
          'GSTIN / UIN',
          'Customer',
          'Inv No.',
          'Date',
          'Taxable (Rs.)',
          'Tax (Rs.)',
          'Total (Rs.)'
        ];

      case 'Payment Collection':
        return [
          'Customer',
          'Date',
          'Payment Method',
          'Notes',
          'Amount',
        ];

      case 'Customer-wise':
        return ['Customer', 'Billing', 'Paid', 'Outstanding'];

      case 'Outstanding':
        return ['Customer', 'Outstanding'];

      case 'HSN/SAC Table 12':
        return [
          'HSN/SAC',
          'Description',
          'Rate%',
          'Taxable (Rs.)',
          'CGST',
          'SGST',
          'IGST',
          'Total',
        ];

      case 'TDS (26AS)':
        return [
          'Date',
          'Client Name',
          'PAN',
          'Invoice No.',
          'Cash (Rs.)',
          'TDS (Rs.)',
        ];

      case 'Aging Analysis':
        return [
          'Invoice No.',
          'Client',
          'Due Date',
          'Days Late',
          'Bucket',
          'Pending (Rs.)',
          'Interest (${_overdueInterestRate.toStringAsFixed(0)}%)',
        ];

      case 'GSTR-9 Annual Summary':
        return [
          'Month',
          'Out Taxable',
          'Output Tax',
          'Credit Notes',
          'ITC Claimed',
          'RCM Liab',
        ];

      default:
        return ['Details'];
    }
  }

  List<List<String>> _buildPdfRows() {
    switch (_selectedReport) {
      case 'Monthly Billing':
        return _monthlyInvoices.map((invoice) {
          return [
            (invoice['invoice_number'] ?? 'Invoice').toString(),
            _customerName(invoice['customer_id']),
            _date(invoice['invoice_date']),
            _pdfMoney(_number(invoice['total'])),
          ];
        }).toList();

      case 'GSTR-1 Outward Supplies':
        return [
          ..._monthlyInvoices.map((invoice) {
            final cust = _getCustomer(invoice['customer_id']);
            final gstin = (cust?['gstin'] ?? '').toString().trim();
            final taxable = _netTaxable(invoice);
            final tax = _number(invoice['gst_amount']);
            final total = _number(invoice['total']);
            return [
              gstin.isNotEmpty ? gstin : 'URP (B2C)',
              _customerName(invoice['customer_id']),
              (invoice['invoice_number'] ?? 'Invoice').toString(),
              _date(invoice['invoice_date']),
              _pdfMoney(taxable),
              _pdfMoney(tax),
              _pdfMoney(total),
            ];
          }),
          ..._monthlyCreditNotes.map((cn) {
            final cust = _getCustomer(cn['customer_id']);
            final gstin = (cust?['gstin'] ?? '').toString().trim();
            final taxable = _netTaxable(cn);
            final tax = _number(cn['gst_amount']);
            final total = _number(cn['total']);
            return [
              gstin.isNotEmpty ? gstin : 'URP (CN)',
              _customerName(cn['customer_id']),
              '${cn['invoice_number'] ?? 'CN'} (CN)',
              _date(cn['invoice_date']),
              '- ${_pdfMoney(taxable)}',
              '- ${_pdfMoney(tax)}',
              '- ${_pdfMoney(total)}',
            ];
          }),
        ];

      case 'Payment Collection':
        return _rangePayments.map((payment) {
          final notes = (payment['notes'] ?? '').toString().trim();

          return [
            _customerName(payment['customer_id']),
            _date(payment['payment_date']),
            (payment['payment_mode'] ?? '-').toString(),
            notes.isEmpty ? '-' : notes,
            _pdfMoney(_number(payment['amount'])),
          ];
        }).toList();

      case 'Customer-wise':
        return _customers.map((customer) {
          final id = customer['id'];

          return [
            _customerDisplayName(customer),
            _pdfMoney(_customerBilling(id)),
            _pdfMoney(_customerPaid(id)),
            _pdfMoney(_customerOutstanding(id)),
          ];
        }).toList();

      case 'Outstanding':
        final rows = <Map<String, dynamic>>[];

        for (final customer in _customers) {
          final outstanding = _customerOutstanding(customer['id']);

          if (outstanding > 0.009) {
            rows.add({
              'name': _customerDisplayName(customer),
              'outstanding': outstanding,
            });
          }
        }

        rows.sort(
          (a, b) => ((b['outstanding'] as num?)?.toDouble() ?? 0.0)
              .compareTo((a['outstanding'] as num?)?.toDouble() ?? 0.0),
        );

        return rows.map((row) {
          final outVal = (row['outstanding'] as num?)?.toDouble() ?? 0.0;
          return [
            row['name'].toString(),
            _pdfMoney(outVal),
          ];
        }).toList();

      case 'HSN/SAC Table 12':
        return _hsnSummary.map((r) {
          return [
            (r['hsn_sac'] ?? '998233').toString(),
            (r['description'] ?? '').toString(),
            '${((r['gst_rate'] as num?)?.toDouble() ?? 0).toStringAsFixed(0)}%',
            _pdfMoney((r['taxable_value'] as num?)?.toDouble() ?? 0),
            _pdfMoney((r['cgst'] as num?)?.toDouble() ?? 0),
            _pdfMoney((r['sgst'] as num?)?.toDouble() ?? 0),
            _pdfMoney((r['igst'] as num?)?.toDouble() ?? 0),
            _pdfMoney((r['total_value'] as num?)?.toDouble() ?? 0),
          ];
        }).toList();

      case 'TDS (26AS)':
        final tRows =
            (_tdsReport['rows'] as List?)?.cast<Map<String, dynamic>>() ??
                const [];
        return tRows.map((r) {
          return [
            _date(r['payment_date']),
            (r['customer_name'] ?? 'Client').toString(),
            (r['customer_pan'] ?? '-').toString(),
            (r['invoice_number'] ?? 'Advance').toString(),
            _pdfMoney((r['amount'] as num?)?.toDouble() ?? 0),
            _pdfMoney((r['tds_amount'] as num?)?.toDouble() ?? 0),
          ];
        }).toList();

      case 'Aging Analysis':
        return _agingSummary.rows.map((r) {
          return [
            r.invoiceNumber,
            r.customerName,
            _date(r.dueDate),
            '${r.daysPastDue}d',
            '${r.bucket}d',
            _pdfMoney(r.pendingAmount),
            _pdfMoney(r.interestAmount),
          ];
        }).toList();

      case 'GSTR-9 Annual Summary':
        return _gstr9Rows.map((r) {
          return [
            (r['label'] ?? '').toString(),
            _pdfMoney((r['outTaxable'] as num?)?.toDouble() ?? 0.0),
            _pdfMoney((r['outTax'] as num?)?.toDouble() ?? 0.0),
            _pdfMoney((r['creditNotes'] as num?)?.toDouble() ?? 0.0),
            _pdfMoney((r['itcClaimed'] as num?)?.toDouble() ?? 0.0),
            _pdfMoney((r['rcmLiability'] as num?)?.toDouble() ?? 0.0),
          ];
        }).toList();

      default:
        return [];
    }
  }

  double get _selectedReportTotal {
    switch (_selectedReport) {
      case 'Monthly Billing':
        return _monthlyInvoices.fold<double>(
          0,
          (sum, invoice) => sum + _number(invoice['total']),
        );

      case 'GSTR-1 Outward Supplies':
        final invTotal = _monthlyInvoices.fold<double>(
          0,
          (sum, invoice) => sum + _number(invoice['total']),
        );
        final cnTotal = _monthlyCreditNotes.fold<double>(
          0,
          (sum, cn) => sum + _number(cn['total']),
        );
        return (invTotal - cnTotal).clamp(0.0, double.infinity);

      case 'Payment Collection':
        return _rangePayments.fold<double>(
          0,
          (sum, payment) => sum + _number(payment['amount']),
        );

      case 'Customer-wise':
        return _customers.fold<double>(
          0,
          (sum, customer) => sum + _customerBilling(customer['id']),
        );

      case 'Outstanding':
        return _customers.fold<double>(
          0,
          (sum, customer) => sum + _customerOutstanding(customer['id']),
        );

      case 'HSN/SAC Table 12':
        return _hsnSummary.fold<double>(
          0,
          (sum, r) => sum + ((r['total_value'] as num?)?.toDouble() ?? 0.0),
        );

      case 'TDS (26AS)':
        return (_tdsReport['total_tds'] as num?)?.toDouble() ?? 0.0;

      case 'Aging Analysis':
        return _agingSummary.totalPending;

      case 'GSTR-9 Annual Summary':
        return _gstr9Rows.fold<double>(
          0,
          (sum, r) =>
              sum +
              ((r['outTax'] as num?)?.toDouble() ?? 0.0) +
              ((r['rcmLiability'] as num?)?.toDouble() ?? 0.0),
        );

      default:
        return 0;
    }
  }

  String get _pdfPeriod {
    switch (_selectedReport) {
      case 'Monthly Billing':
        return _monthLabel;

      case 'GSTR-1 Outward Supplies':
        return 'GSTR-1 Outward Supplies: $_monthLabel';

      case 'Payment Collection':
        return _dateRangeLabel;

      default:
        return _selectedFy == FinancialYear.allTime
            ? 'All available records'
            : _selectedFy;
    }
  }

  String _makeFileName() {
    final report = _selectedReport
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_');

    final timestamp = DateTime.now()
        .toIso8601String()
        .replaceAll(RegExp(r'[:.]'), '-');

    return 'PS_Tax_${report}_$timestamp.pdf';
  }

  // CREATE CORPORATE INVOICE-STYLE TAX REPORT PDF

  Future<Uint8List> _generatePdfBytes() async {
    final headers = _pdfHeaders;
    final rows = _buildPdfRows();
    final reportTotal = _selectedReportTotal;
    final now = DateTime.now();
    final refTag =
        'RPT-${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';

    final Set<int> rightCols = switch (_selectedReport) {
      'Monthly Billing' => {3},
      'GSTR-1 Outward Supplies' => {4, 5, 6},
      'Payment Collection' => {4},
      'Customer-wise' => {1, 2, 3},
      'Outstanding' => {1},
      'HSN/SAC Table 12' => {2, 3, 4, 5, 6, 7},
      'TDS (26AS)' => {4, 5},
      'Aging Analysis' => {3, 5, 6},
      'GSTR-9 Annual Summary' => {1, 2, 3, 4, 5},
      _ => {},
    };

    TaxBreakdownSummary? taxBreakdown;
    final List<TaxReportKpi> kpis;

    if (_selectedReport == 'Monthly Billing' ||
        _selectedReport == 'GSTR-1 Outward Supplies') {
      double taxable = 0;
      double cgst = 0;
      double sgst = 0;
      double igst = 0;
      int b2b = 0;
      int b2c = 0;
      for (final inv in _monthlyInvoices) {
        final t = _netTaxable(inv);
        final tot = _number(inv['total']);
        final gstAmt = _number(inv['gst_amount']);
        var invCgst = _number(inv['cgst']);
        var invSgst = _number(inv['sgst']);
        var invIgst = _number(inv['igst']);
        if (invCgst == 0 && invSgst == 0 && invIgst == 0 && gstAmt > 0) {
          final gt = (inv['gst_type'] ?? 'LOCAL').toString().toUpperCase();
          if (gt.contains('INTER')) {
            invIgst = gstAmt;
          } else {
            invCgst = gstAmt / 2;
            invSgst = gstAmt / 2;
          }
        }
        taxable += (_number(inv['subtotal']) > 0) ? t : (tot - gstAmt);
        cgst += invCgst;
        sgst += invSgst;
        igst += invIgst;
        final cust = _getCustomer(inv['customer_id']);
        final gstin = (cust?['gstin'] ?? '').toString().trim();
        if (gstin.isNotEmpty) {
          b2b++;
        } else {
          b2c++;
        }
      }
      if (_selectedReport == 'GSTR-1 Outward Supplies') {
        for (final cn in _monthlyCreditNotes) {
          final t = _netTaxable(cn);
          final tot = _number(cn['total']);
          final gstAmt = _number(cn['gst_amount']);
          var cnCgst = _number(cn['cgst']);
          var cnSgst = _number(cn['sgst']);
          var cnIgst = _number(cn['igst']);
          if (cnCgst == 0 && cnSgst == 0 && cnIgst == 0 && gstAmt > 0) {
            final gt = (cn['gst_type'] ?? 'LOCAL').toString().toUpperCase();
            if (gt.contains('INTER')) {
              cnIgst = gstAmt;
            } else {
              cnCgst = gstAmt / 2;
              cnSgst = gstAmt / 2;
            }
          }
          taxable =
              (taxable - ((_number(cn['subtotal']) > 0) ? t : (tot - gstAmt)))
                  .clamp(0.0, double.infinity);
          cgst = (cgst - cnCgst).clamp(0.0, double.infinity);
          sgst = (sgst - cnSgst).clamp(0.0, double.infinity);
          igst = (igst - cnIgst).clamp(0.0, double.infinity);
        }
      }
      taxBreakdown = TaxBreakdownSummary(
        taxableValue: taxable,
        cgst: cgst,
        sgst: sgst,
        igst: igst,
        b2bCount: b2b,
        b2cCount: b2c,
      );
      kpis = [
        TaxReportKpi(
          label: 'Total Invoices',
          value: '${_monthlyInvoices.length} Bills',
          sublabel: 'B2B: $b2b | B2C: $b2c',
          accentColor: TaxReportPdfService.sapphire,
        ),
        TaxReportKpi(
          label: 'Taxable Value',
          value: TaxReportPdfService.formatRs(taxable),
          sublabel: 'Pre-Tax Base',
        ),
        TaxReportKpi(
          label: 'Total GST',
          value: TaxReportPdfService.formatRs(taxBreakdown.totalTax),
          sublabel: 'CGST + SGST + IGST',
          accentColor: TaxReportPdfService.amber,
        ),
        TaxReportKpi(
          label: 'Gross Billing',
          value: TaxReportPdfService.formatRs(reportTotal),
          sublabel: _monthLabel,
          accentColor: TaxReportPdfService.emerald,
        ),
      ];
    } else if (_selectedReport == 'Payment Collection') {
      double upiBank = 0;
      double cash = 0;
      for (final pay in _rangePayments) {
        final mode = (pay['payment_mode'] ?? '').toString().toLowerCase();
        final amt = _number(pay['amount']);
        if (mode.contains('cash')) {
          cash += amt;
        } else {
          upiBank += amt;
        }
      }
      kpis = [
        TaxReportKpi(
          label: 'Receipts Count',
          value: '${_rangePayments.length} Entries',
          accentColor: TaxReportPdfService.sapphire,
        ),
        TaxReportKpi(
          label: 'UPI / Bank',
          value: TaxReportPdfService.formatRs(upiBank),
          accentColor: TaxReportPdfService.emerald,
        ),
        TaxReportKpi(
          label: 'Cash Received',
          value: TaxReportPdfService.formatRs(cash),
        ),
        TaxReportKpi(
          label: 'Total Collected',
          value: TaxReportPdfService.formatRs(reportTotal),
          accentColor: TaxReportPdfService.emerald,
        ),
      ];
    } else {
      final double fyBilling = _displayBilling;
      final double fyCollected = _displayCollected;
      final double fyOutstanding = _displayOutstanding;
      kpis = [
        TaxReportKpi(
          label: 'Total Clients',
          value: '${_customers.length}',
          accentColor: TaxReportPdfService.sapphire,
        ),
        TaxReportKpi(
          label: 'Net Billing',
          value: TaxReportPdfService.formatRs(fyBilling),
        ),
        TaxReportKpi(
          label: 'Total Realized',
          value: TaxReportPdfService.formatRs(fyCollected),
          accentColor: TaxReportPdfService.emerald,
        ),
        TaxReportKpi(
          label: 'Net Outstanding',
          value: TaxReportPdfService.formatRs(fyOutstanding),
          accentColor: fyOutstanding > 0
              ? TaxReportPdfService.corporateRed
              : TaxReportPdfService.emerald,
        ),
      ];
    }

    return TaxReportPdfService.createReportPdf(
      TaxReportDocumentData(
        reportTitle: _selectedReport,
        periodLabel: _pdfPeriod,
        financialYear: _selectedFy,
        reportReference: refTag,
        headers: headers,
        rows: rows,
        rightAlignedColumns: rightCols,
        kpis: kpis,
        taxBreakdown: taxBreakdown,
        grandTotalLabel: 'Report Total ($_selectedReport)',
        grandTotalAmount: reportTotal,
        landscape: _selectedReport == 'Payment Collection' ||
            _selectedReport == 'GSTR-1 Outward Supplies' ||
            _selectedReport == 'HSN/SAC Table 12' ||
            _selectedReport == 'TDS (26AS)' ||
            _selectedReport == 'Aging Analysis' ||
            _selectedReport == 'GSTR-9 Annual Summary',
      ),
    );
  }

  // SAVE PDF

  Future<void> _savePdf() async {
    if (_isExporting) return;

    setState(() => _isExporting = true);

    try {
      final bytes = await _generatePdfBytes();
      final fileName = _makeFileName();

      final savedUri = await AppLockGate.runWithoutLock(
        () => FilePicker.saveFile(
          dialogTitle: 'Save PS Tax Consultancy Report',
          fileName: fileName,
          type: FileType.custom,
          allowedExtensions: ['pdf'],
          bytes: bytes,
        ),
      );

      if (savedUri == null && !kIsWeb) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('PDF save cancelled.'),
          ),
        );
      } else {
        if (!kIsWeb &&
            savedUri != null &&
            (savedUri.scheme == 'file' || savedUri.scheme.isEmpty)) {
          final file = File(savedUri.toFilePath());
          await file.writeAsBytes(bytes, flush: true);
        }
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('PDF save completed.'),
            backgroundColor: _primaryRed,
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Unable to save PDF: $e'),
          backgroundColor: _primaryRed,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isExporting = false);
      }
    }
  }

  // SHARE PDF - ANDROID SHARE MENU / WHATSAPP

  Future<void> _sharePdf() async {
    if (_isExporting) return;

    setState(() => _isExporting = true);

    try {
      final bytes = await _generatePdfBytes();
      final fileName = _makeFileName();

      late final ShareResult result;
      if (kIsWeb) {
        result = await AppLockGate.runWithoutLock(
          () => SharePlus.instance.share(
            ShareParams(
              title: 'PS Tax Consultancy - $_selectedReport',
              text: 'PS Tax Consultancy Report\n'
                  'Report: $_selectedReport\n'
                  'Period: $_pdfPeriod',
              files: [
                XFile.fromData(
                  bytes,
                  name: fileName,
                  mimeType: 'application/pdf',
                ),
              ],
              fileNameOverrides: [fileName],
            ),
          ),
        );
      } else {
        final tempDir = await getTemporaryDirectory();

        final file = File(
          '${tempDir.path}${Platform.pathSeparator}$fileName',
        );

        await file.writeAsBytes(bytes, flush: true);

        if (!mounted) return;

        result = await AppLockGate.runWithoutLock(
          () => SharePlus.instance.share(
            ShareParams(
              title: 'PS Tax Consultancy - $_selectedReport',
              text: 'PS Tax Consultancy Report\n'
                  'Report: $_selectedReport\n'
                  'Period: $_pdfPeriod',
              files: [
                XFile(file.path, name: fileName, mimeType: 'application/pdf'),
              ],
              fileNameOverrides: [fileName],
            ),
          ),
        );
      }
      if (result.status == ShareResultStatus.unavailable) {
        await AppLockGate.runWithoutLock(
          () => Printing.sharePdf(bytes: bytes, filename: fileName),
        );
      }
    } on UnimplementedError {
      final bytes = await _generatePdfBytes();
      await AppLockGate.runWithoutLock(
        () => Printing.sharePdf(bytes: bytes, filename: _makeFileName()),
      );
    } on MissingPluginException {
      final bytes = await _generatePdfBytes();
      await AppLockGate.runWithoutLock(
        () => Printing.sharePdf(bytes: bytes, filename: _makeFileName()),
      );
    } on PlatformException {
      final bytes = await _generatePdfBytes();
      await AppLockGate.runWithoutLock(
        () => Printing.sharePdf(bytes: bytes, filename: _makeFileName()),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Unable to share PDF: $e'),
            backgroundColor: _primaryRed,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isExporting = false);
      }
    }
  }

  // PDF PREVIEW / PRINT

  Future<void> _exportPdf() async {
    if (_isExporting) return;

    setState(() => _isExporting = true);

    try {
      final bytes = await _generatePdfBytes();
      final fileName = _makeFileName();

      await AppLockGate.runWithoutLock(
        () => Printing.layoutPdf(
          onLayout: (format) async => bytes,
          name: fileName,
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('PDF export failed: $e'),
            backgroundColor: _primaryRed,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isExporting = false);
      }
    }
  }

  // SUMMARY CARD

  Widget _summaryCard(
    String title,
    double amount,
    IconData icon,
    Color color,
  ) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF090D16), Color(0xFF0F172A), Color(0xFF1E293B)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFF334155)),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0F172A).withValues(alpha: 0.20),
            blurRadius: 14,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(13),
              border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
            ),
            child: Icon(icon, color: Colors.white, size: 22),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title.toUpperCase(),
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.68),
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.8,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  _money(amount),
                  style: const TextStyle(
                    fontWeight: FontWeight.w900,
                    color: Colors.white,
                    fontSize: 19,
                    letterSpacing: -0.3,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _executiveMetricTile({
    required String title,
    required double amount,
    required IconData icon,
    required Color accentColor,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF090D16), Color(0xFF0F172A), Color(0xFF1E293B)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF334155)),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0F172A).withValues(alpha: 0.18),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(icon, color: Colors.white, size: 16),
          ),
          const SizedBox(height: 9),
          Text(
            title.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.5,
              color: Colors.white.withValues(alpha: 0.68),
            ),
          ),
          const SizedBox(height: 3),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              _money(amount),
              style: const TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w900,
                color: Colors.white,
                letterSpacing: -0.3,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // GSTR-1 OUTWARD SUPPLIES UI

  Widget _buildGstr1Report() {
    final invoices = _monthlyInvoices;
    final creditNotes = _monthlyCreditNotes;

    final totalValue = (invoices.fold<double>(
              0,
              (sum, invoice) => sum + _number(invoice['total']),
            ) -
            creditNotes.fold<double>(
              0,
              (sum, cn) => sum + _number(cn['total']),
            ))
        .clamp(0.0, double.infinity);
    final totalTaxable = (invoices.fold<double>(
              0,
              (sum, invoice) => sum + _netTaxable(invoice),
            ) -
            creditNotes.fold<double>(
              0,
              (sum, cn) => sum + _netTaxable(cn),
            ))
        .clamp(0.0, double.infinity);
    final totalTax = (invoices.fold<double>(
              0,
              (sum, invoice) => sum + _number(invoice['gst_amount']),
            ) -
            creditNotes.fold<double>(
              0,
              (sum, cn) => sum + _number(cn['gst_amount']),
            ))
        .clamp(0.0, double.infinity);

    int b2bCount = 0;
    int b2cCount = 0;
    for (final inv in invoices) {
      final cust = _getCustomer(inv['customer_id']);
      final gstin = (cust?['gstin'] ?? '').toString().trim();
      if (gstin.isNotEmpty) {
        b2bCount++;
      } else {
        b2cCount++;
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _summaryCard(
          'Total Outward Supplies',
          totalValue,
          Icons.account_balance_outlined,
          _primaryRed,
        ),
        const SizedBox(height: 12),

        // Quick Stats Row
        Row(
          children: [
            Expanded(
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Theme.of(context).cardColor,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Theme.of(context).dividerColor),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Taxable Value',
                      style: TextStyle(
                        fontSize: 11,
                        color: Theme.of(context)
                            .colorScheme
                            .onSurface
                            .withValues(alpha: 0.65),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(_money(totalTaxable),
                        style: const TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 14)),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Theme.of(context).cardColor,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Theme.of(context).dividerColor),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Total GST Tax',
                      style: TextStyle(
                        fontSize: 11,
                        color: Theme.of(context)
                            .colorScheme
                            .onSurface
                            .withValues(alpha: 0.65),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _money(totalTax),
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                        color: Theme.of(context).brightness == Brightness.dark
                            ? AppColors.sapphireBright
                            : _primaryRed,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),

        const SizedBox(height: 12),

        // Export Actions
        Row(
          children: [
            Expanded(
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor:
                      Theme.of(context).brightness == Brightness.dark
                          ? AppColors.sapphireBright
                          : AppColors.obsidian,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                onPressed: (invoices.isEmpty && creditNotes.isEmpty)
                    ? null
                    : () => _exportGstr1Csv(share: false),
                icon: const Icon(Icons.table_chart_rounded, size: 18),
                label: const Text('Export GSTR-1 CSV'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  side: const BorderSide(color: AppColors.emerald),
                  foregroundColor: AppColors.emerald,
                ),
                onPressed: (invoices.isEmpty && creditNotes.isEmpty)
                    ? null
                    : () => _exportGstr1Csv(share: true),
                icon: const Icon(Icons.share_rounded, size: 18),
                label: const Text('Share CSV'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF0F766E),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                onPressed: (invoices.isEmpty && creditNotes.isEmpty)
                    ? null
                    : _exportGstr1Json,
                icon: const Icon(Icons.data_object_rounded, size: 18),
                label: const Text('GST Portal GSTR-1 JSON'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  side: BorderSide(
                    color: Theme.of(context).brightness == Brightness.dark
                        ? AppColors.sapphireBright
                        : const Color(0xFF1E3A8A),
                  ),
                  foregroundColor:
                      Theme.of(context).brightness == Brightness.dark
                          ? AppColors.sapphireBright
                          : const Color(0xFF1E3A8A),
                ),
                onPressed: _exportTallyXml,
                icon: const Icon(Icons.code_rounded, size: 18),
                label: const Text('Tally XML'),
              ),
            ),
          ],
        ),

        const SizedBox(height: 14),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: Text(
                'Supplies: ${invoices.length} (B2B: $b2bCount | B2C: $b2cCount)${creditNotes.isNotEmpty ? ' • CN: ${creditNotes.length}' : ''}',
                style:
                    const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: Theme.of(context).cardColor,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: Theme.of(context).dividerColor),
              ),
              child: Text(_monthLabel,
                  style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w600)),
            ),
          ],
        ),
        const SizedBox(height: 8),

        if (invoices.isEmpty && creditNotes.isEmpty)
          const _EmptyReport(
            message: 'No outward tax supplies or credit notes found for this month.',
          )
        else ...[
          ...invoices.map((invoice) {
            final cust = _getCustomer(invoice['customer_id']);
            final gstin = (cust?['gstin'] ?? '').toString().trim();
            final isB2B = gstin.isNotEmpty;

            return Card(
              color: Theme.of(context).cardColor,
              elevation: 0.5,
              margin: const EdgeInsets.only(bottom: 8),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: isB2B
                                      ? AppColors.emeraldSoft
                                      : Theme.of(context)
                                          .scaffoldBackgroundColor,
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  isB2B ? 'B2B' : 'B2C',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: isB2B
                                        ? AppColors.emerald
                                        : Theme.of(context)
                                            .colorScheme
                                            .onSurface
                                            .withValues(alpha: 0.7),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  (invoice['invoice_number'] ?? 'Invoice')
                                      .toString(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.bold),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          _money(_number(invoice['total'])),
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color:
                                Theme.of(context).brightness == Brightness.dark
                                    ? AppColors.sapphireBright
                                    : _primaryRed,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _customerName(invoice['customer_id']),
                      style: const TextStyle(
                          fontSize: 13, fontWeight: FontWeight.w500),
                    ),
                    if (isB2B)
                      Text(
                        'GSTIN: $gstin',
                        style: const TextStyle(
                            fontSize: 11, color: Colors.blueGrey),
                      ),
                    const SizedBox(height: 6),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Flexible(
                          child: Text(
                            'Date: ${_date(invoice['invoice_date'])}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 11, color: Colors.grey),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            'Taxable: ${_money(_netTaxable(invoice))} | Tax: ${_money(_number(invoice['gst_amount']))}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.end,
                            style: const TextStyle(
                                fontSize: 11, color: Colors.grey),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          }),
          ...creditNotes.map((cn) {
            final cust = _getCustomer(cn['customer_id']);
            final gstin = (cust?['gstin'] ?? '').toString().trim();
            final isB2B = gstin.isNotEmpty;

            return Card(
              color: Theme.of(context).cardColor,
              elevation: 0.5,
              margin: const EdgeInsets.only(bottom: 8),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: Colors.red.shade50,
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  isB2B ? '9B CN (B2B)' : '9B CN (B2C)',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.red.shade800,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  (cn['invoice_number'] ?? 'Credit Note')
                                      .toString(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.bold),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '- ${_money(_number(cn['total']))}',
                          style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: Colors.red.shade800),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _customerName(cn['customer_id']),
                      style: const TextStyle(
                          fontSize: 13, fontWeight: FontWeight.w500),
                    ),
                    if (isB2B)
                      Text(
                        'GSTIN: $gstin',
                        style: const TextStyle(
                            fontSize: 11, color: Colors.blueGrey),
                      ),
                    const SizedBox(height: 6),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Flexible(
                          child: Text(
                            'Date: ${_date(cn['invoice_date'])}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 11, color: Colors.grey),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            'Taxable: -${_money(_netTaxable(cn))} | Tax: -${_money(_number(cn['gst_amount']))}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.end,
                            style: const TextStyle(
                                fontSize: 11, color: Colors.grey),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          }),
        ],
      ],
    );
  }

  // MONTHLY BILLING UI

  Widget _buildMonthlyBilling() {
    final invoices = _monthlyInvoices;

    final total = invoices.fold<double>(
      0,
      (sum, invoice) => sum + _number(invoice['total']),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _summaryCard(
          'Monthly Billing',
          total,
          Icons.receipt_long,
          _primaryRed,
        ),
        const SizedBox(height: 12),
        Text(
          'Invoices: ${invoices.length}',
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        if (invoices.isEmpty)
          const _EmptyReport(
            message: 'No invoices in this month.',
          )
        else
          ...invoices.map((invoice) {
            return Card(
              color: Theme.of(context).cardColor,
              child: ListTile(
                leading: Icon(
                  Icons.description_outlined,
                  color: Theme.of(context).brightness == Brightness.dark
                      ? AppColors.sapphireBright
                      : _primaryRed,
                ),
                title: Text(
                  (invoice['invoice_number'] ?? 'Invoice').toString(),
                ),
                subtitle: Text(
                  '${_customerName(invoice['customer_id'])}\n'
                  '${_date(invoice['invoice_date'])}',
                ),
                isThreeLine: true,
                trailing: Text(
                  _money(_number(invoice['total'])),
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            );
          }),
      ],
    );
  }

  // PAYMENT COLLECTION UI

  Widget _buildPaymentReport() {
    final payments = _rangePayments;

    final total = payments.fold<double>(
      0,
      (sum, payment) => sum + _number(payment['amount']),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _summaryCard(
          'Payments Received',
          total,
          Icons.payments_outlined,
          Colors.green,
        ),
        const SizedBox(height: 12),
        Text(
          'Payment Records: ${payments.length}',
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        if (payments.isEmpty)
          const _EmptyReport(
            message: 'No payments found in the selected date range.',
          )
        else
          ...payments.map((payment) {
            final notes = (payment['notes'] ?? '').toString().trim();
            final method =
                (payment['payment_mode'] ?? '-').toString();

            return Card(
              color: Theme.of(context).cardColor,
              child: ListTile(
                isThreeLine: true,
                leading: const Icon(
                  Icons.account_balance_wallet_outlined,
                  color: Colors.green,
                ),
                title: Text(
                  _customerName(payment['customer_id']),
                ),
                subtitle: Text(
                  '${_date(payment['payment_date'])}\n'
                  'Method: $method'
                  '${notes.isNotEmpty ? '\nNotes: $notes' : ''}',
                ),
                trailing: Text(
                  _money(_number(payment['amount'])),
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    color: Colors.green,
                  ),
                ),
              ),
            );
          }),
      ],
    );
  }

  // CUSTOMER-WISE UI

  Widget _buildCustomerReport() {
    if (_customers.isEmpty) {
      return const _EmptyReport(
        message: 'No customers found.',
      );
    }

    return Column(
      children: _customers.map((customer) {
        final id = customer['id'];
        final invoiced = _customerBilling(id);
        final paid = _customerPaid(id);
        final outstanding = _customerOutstanding(id);

        return Card(
          color: Theme.of(context).cardColor,
          child: ListTile(
            leading: const CircleAvatar(
              child: Icon(Icons.person_outline),
            ),
            title: Text(_customerDisplayName(customer)),
            subtitle: Text(
              'Billing: ${_money(invoiced)}\n'
              'Paid: ${_money(paid)}\n'
              'Outstanding: ${_money(outstanding)}',
            ),
            isThreeLine: true,
          ),
        );
      }).toList(),
    );
  }

  // OUTSTANDING UI

  Widget _buildOutstandingReport() {
    final rows = <Map<String, dynamic>>[];

    for (final customer in _customers) {
      final outstanding = _customerOutstanding(customer['id']);

      if (outstanding > 0.009) {
        rows.add({
          'customer': customer,
          'name': _customerDisplayName(customer),
          'outstanding': outstanding,
        });
      }
    }

    rows.sort(
      (a, b) => ((b['outstanding'] as num?)?.toDouble() ?? 0.0)
          .compareTo((a['outstanding'] as num?)?.toDouble() ?? 0.0),
    );

    final total = rows.fold<double>(
      0,
      (sum, row) => sum + ((row['outstanding'] as num?)?.toDouble() ?? 0.0),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _summaryCard(
          'Total Outstanding',
          total,
          Icons.pending_actions,
          _primaryRed,
        ),
        const SizedBox(height: 12),
        if (rows.isEmpty)
          const _EmptyReport(
            message: 'No outstanding customers.',
          )
        else
          ...rows.map((row) {
            final cust = row['customer'] as Map<String, dynamic>;
            final mobile = (cust['mobile'] ?? cust['phone'] ?? '').toString();
            final outVal = (row['outstanding'] as num?)?.toDouble() ?? 0.0;

            return Card(
              color: Theme.of(context).cardColor,
              child: ListTile(
                leading: Icon(
                  Icons.warning_amber_rounded,
                  color: Theme.of(context).brightness == Brightness.dark
                      ? AppColors.amber
                      : _primaryRed,
                ),
                title: Text(row['name'] as String),
                subtitle: mobile.isNotEmpty
                    ? Text(
                        'Mobile: $mobile',
                        style:
                            const TextStyle(fontSize: 12, color: Colors.grey),
                      )
                    : null,
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _money(outVal),
                      style: TextStyle(
                        color: Theme.of(context).brightness == Brightness.dark
                            ? AppColors.amber
                            : _primaryRed,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(width: 6),
                    IconButton(
                      tooltip: 'Send Reminder (WhatsApp / SMS)',
                      icon: const Icon(
                        Icons.notifications_active_rounded,
                        color: AppColors.sapphire,
                      ),
                      onPressed: () {
                        PaymentReminderService.showReminderSheet(
                          context,
                          customer: cust,
                          pendingAmount: outVal,
                        );
                      },
                    ),
                  ],
                ),
              ),
            );
          }),
      ],
    );
  }

  Widget _buildSelectedReport() {
    switch (_selectedReport) {
      case 'Monthly Billing':
        return _buildMonthlyBilling();

      case 'GSTR-1 Outward Supplies':
        return _buildGstr1Report();

      case 'Payment Collection':
        return _buildPaymentReport();

      case 'Customer-wise':
        return _buildCustomerReport();

      case 'Outstanding':
        return _buildOutstandingReport();

      case 'HSN/SAC Table 12':
        return _buildHsnSummaryReport();

      case 'TDS (26AS)':
        return _buildTdsReport();

      case 'Aging Analysis':
        return _buildAgingReport();

      case 'GSTR-9 Annual Summary':
        return _buildGstr9Report();

      default:
        return const SizedBox.shrink();
    }
  }

  Widget _buildGstr9Report() {
    double sumOutTaxable = 0;
    double sumOutTax = 0;
    double sumCn = 0;
    double sumItc = 0;
    double sumRcm = 0;
    for (final r in _gstr9Rows) {
      sumOutTaxable += (r['outTaxable'] as num?)?.toDouble() ?? 0.0;
      sumOutTax += (r['outTax'] as num?)?.toDouble() ?? 0.0;
      sumCn += (r['creditNotes'] as num?)?.toDouble() ?? 0.0;
      sumItc += (r['itcClaimed'] as num?)?.toDouble() ?? 0.0;
      sumRcm += (r['rcmLiability'] as num?)?.toDouble() ?? 0.0;
    }
    final netCashGst = (sumOutTax + sumRcm - sumItc).clamp(0.0, double.infinity);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Card(
          color: AppColors.obsidian,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'GSTR-9 ANNUAL CONSOLIDATION (${_selectedFy == FinancialYear.allTime ? FinancialYear.current : _selectedFy})',
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.7,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 16,
                  runSpacing: 8,
                  children: [
                    _gstr9Stat('Outward Taxable', _money(sumOutTaxable), Colors.white),
                    _gstr9Stat('Output Tax', _money(sumOutTax), const Color(0xFFFBBF24)),
                    _gstr9Stat('Credit Notes', _money(sumCn), const Color(0xFFF87171)),
                    _gstr9Stat('ITC Claimed', _money(sumItc), const Color(0xFF34D399)),
                    _gstr9Stat('RCM Liab', _money(sumRcm), const Color(0xFF60A5FA)),
                    _gstr9Stat('Net Cash GST', _money(netCashGst), Colors.white),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor:
                      Theme.of(context).brightness == Brightness.dark
                          ? AppColors.sapphireBright
                          : AppColors.obsidian,
                  foregroundColor: Colors.white,
                ),
                onPressed: () {
                  final headers = [
                    'Month',
                    'Out Taxable',
                    'Output Tax',
                    'Credit Notes',
                    'ITC Claimed',
                    'RCM Liability',
                  ];
                  final csvBuf = StringBuffer();
                  csvBuf.writeln(headers.map(CsvExportService.sanitizeCsvCell).join(','));
                  for (final r in _gstr9Rows) {
                    csvBuf.writeln([
                      (r['label'] ?? '').toString(),
                      ((r['outTaxable'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2),
                      ((r['outTax'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2),
                      ((r['creditNotes'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2),
                      ((r['itcClaimed'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2),
                      ((r['rcmLiability'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2),
                    ].map(CsvExportService.sanitizeCsvCell).join(','));
                  }
                  final fySlug = (_selectedFy == FinancialYear.allTime
                          ? FinancialYear.current
                          : _selectedFy)
                      .replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
                  CsvExportService.saveOrShareCsv(
                    context: context,
                    fileName: 'GSTR9_Annual_$fySlug.csv',
                    csvContent: csvBuf.toString(),
                    share: false,
                  );
                },
                icon: const Icon(Icons.download_rounded, size: 17),
                label: const Text('Export GSTR-9 CSV'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (_gstr9Rows.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text('No monthly data found for this Financial Year.'),
            ),
          )
        else
          ..._gstr9Rows.map((r) {
            final label = (r['label'] ?? '').toString();
            final outTaxable = (r['outTaxable'] as num?)?.toDouble() ?? 0.0;
            final outTax = (r['outTax'] as num?)?.toDouble() ?? 0.0;
            final cn = (r['creditNotes'] as num?)?.toDouble() ?? 0.0;
            final itc = (r['itcClaimed'] as num?)?.toDouble() ?? 0.0;
            final rcm = (r['rcmLiability'] as num?)?.toDouble() ?? 0.0;
            return Card(
              color: Theme.of(context).cardColor,
              margin: const EdgeInsets.only(bottom: 8),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          label,
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 13.5,
                          ),
                        ),
                        Text(
                          'Taxable: ${_money(outTaxable)}',
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 13,
                            color: Theme.of(context).brightness == Brightness.dark
                                ? AppColors.sapphireBright
                                : AppColors.obsidian,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Out Tax: ${_money(outTax)}  •  ITC: ${_money(itc)}  •  RCM: ${_money(rcm)}'
                      '${cn > 0 ? '  •  Cr Note: ${_money(cn)}' : ''}',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: Theme.of(context)
                            .colorScheme
                            .onSurface
                            .withValues(alpha: 0.68),
                      ),
                    ),
                  ],
                ),
              ),
            );
          }),
      ],
    );
  }

  Widget _gstr9Stat(String label, String val, Color color) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(color: Colors.white60, fontSize: 10.5)),
        Text(
          val,
          style: TextStyle(color: color, fontSize: 14, fontWeight: FontWeight.w800),
        ),
      ],
    );
  }

  Map<int, Map<String, dynamic>> get _customersByIdMap {
    final map = <int, Map<String, dynamic>>{};
    for (final c in _customers) {
      final cid = (c['id'] as num?)?.toInt();
      if (cid != null) map[cid] = c;
    }
    return map;
  }

  AgingReportSummary get _agingSummary {
    return GstTallyExportService.buildAgingReport(
      invoices: _filteredInvoices,
      customersById: _customersByIdMap,
      annualInterestPercent: _overdueInterestRate,
    );
  }

  Future<void> _exportGstr1Json() async {
    final fp =
        '${_selectedMonth.month.toString().padLeft(2, '0')}${_selectedMonth.year}';
    final monthlyHsn =
        await _database.getHsnSacSummaryReport(month: _selectedMonth);
    if (!mounted) return;
    final jsonText = GstTallyExportService.buildGstr1Json(
      supplierGstin: _supplierGstin,
      returnPeriodMmYyyy: fp,
      invoices: _monthlyInvoices,
      creditNotes: _monthlyCreditNotes,
      customersById: _customersByIdMap,
      hsnRows: monthlyHsn,
      homeStateCode: _homeStateCode,
    );
    await GstTallyExportService.exportTextFile(
      context,
      content: jsonText,
      fileName: 'GSTR1_${fp}_${_supplierGstin.isEmpty ? 'PSTC' : _supplierGstin}.json',
      extension: 'json',
      shareSubject: 'GSTR-1 JSON ($_monthLabel)',
    );
  }

  Future<void> _exportTallyXml() async {
    final xmlText = GstTallyExportService.buildTallyXml(
      companyName: _companyName,
      invoices: [..._filteredInvoices, ..._filteredCreditNotes],
      payments: _filteredPayments,
      expenses: _expenses,
      customersById: _customersByIdMap,
      homeStateCode: _homeStateCode,
    );
    final fySlug = _selectedFy.replaceAll(RegExp(r'[^a-zA-Z0-9]+'), '_');
    await GstTallyExportService.exportTextFile(
      context,
      content: xmlText,
      fileName: 'Tally_Vouchers_$fySlug.xml',
      extension: 'xml',
      shareSubject: 'Tally XML Vouchers ($_selectedFy)',
    );
  }

  Widget _buildAgingReport() {
    final summary = _agingSummary;
    if (summary.rows.isEmpty) {
      return const _EmptyReport(
        message: 'No unpaid/overdue receivables found. All real invoices are settled.',
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: _summaryCard(
                '0–30 Days',
                summary.bucket0To30,
                Icons.timelapse_rounded,
                AppColors.sapphire,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _summaryCard(
                '31–60 Days',
                summary.bucket31To60,
                Icons.schedule_rounded,
                AppColors.amber,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: _summaryCard(
                '61–90 Days',
                summary.bucket61To90,
                Icons.warning_amber_rounded,
                const Color(0xFFEA580C),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _summaryCard(
                '90+ Days Overdue',
                summary.bucket90Plus,
                Icons.report_problem_rounded,
                AppColors.crimson,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Card(
          color: const Color(0xFF0F172A),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Total Pending Receivables',
                          style: TextStyle(color: Colors.white70, fontSize: 11.5),
                        ),
                        Text(
                          _money(summary.totalPending),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 19,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ],
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          'Est. Late Interest (${_overdueInterestRate.toStringAsFixed(0)}% p.a.)',
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 11,
                          ),
                        ),
                        Text(
                          _money(summary.totalInterest),
                          style: const TextStyle(
                            color: Color(0xFFFBBF24),
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  children: [0.0, 12.0, 18.0, 24.0].map((rate) {
                    final selected = (_overdueInterestRate - rate).abs() < 0.01;
                    return ChoiceChip(
                      label: Text('${rate.toStringAsFixed(0)}% p.a.'),
                      selected: selected,
                      onSelected: (_) =>
                          setState(() => _overdueInterestRate = rate),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor:
                      Theme.of(context).brightness == Brightness.dark
                          ? AppColors.sapphireBright
                          : AppColors.obsidian,
                  foregroundColor: Colors.white,
                ),
                onPressed: () {
                  final headers = [
                    'Invoice No',
                    'Client',
                    'Mobile',
                    'Due Date',
                    'Days Late',
                    'Bucket',
                    'Pending',
                    'Est Interest',
                  ];
                  final csvBuf = StringBuffer();
                  csvBuf.writeln(headers.map(CsvExportService.sanitizeCsvCell).join(','));
                  for (final r in summary.rows) {
                    csvBuf.writeln([
                      r.invoiceNumber,
                      r.customerName,
                      r.customerMobile,
                      _date(r.dueDate),
                      r.daysPastDue,
                      '${r.bucket} days',
                      r.pendingAmount.toStringAsFixed(2),
                      r.interestAmount.toStringAsFixed(2),
                    ].map(CsvExportService.sanitizeCsvCell).join(','));
                  }
                  CsvExportService.saveOrShareCsv(
                    context: context,
                    fileName: 'PSTC_Receivable_Aging.csv',
                    csvContent: csvBuf.toString(),
                    share: false,
                  );
                },
                icon: const Icon(Icons.download_rounded, size: 17),
                label: const Text('Export Aging CSV'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (summary.topCustomers.isNotEmpty) ...[
          const Text(
            'Top Pending Clients (1-Tap Follow-Up)',
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
          ),
          const SizedBox(height: 8),
          ...summary.topCustomers.take(8).map((c) {
            final pending = (c['pending'] as num?)?.toDouble() ?? 0.0;
            final interest = (c['interest'] as num?)?.toDouble() ?? 0.0;
            final maxDays = (c['max_overdue_days'] as num?)?.toInt() ?? 0;
            final mobile = (c['mobile'] ?? '').toString().trim();
            final name = (c['customer_name'] ?? 'Client').toString();
            return Card(
              color: Theme.of(context).cardColor,
              margin: const EdgeInsets.only(bottom: 8),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              child: ListTile(
                title: Text(
                  name,
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                ),
                subtitle: Text(
                  'Bills: ${c['bill_count']} • Max Overdue: $maxDays days'
                  '${interest > 0 ? ' • Int: ${_money(interest)}' : ''}',
                  style: const TextStyle(fontSize: 11.5),
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _money(pending),
                      style: const TextStyle(
                        fontWeight: FontWeight.w900,
                        color: AppColors.crimson,
                      ),
                    ),
                    if (mobile.isNotEmpty)
                      IconButton(
                        tooltip: 'Send WhatsApp Reminder',
                        icon: const Icon(
                          Icons.chat_rounded,
                          color: Color(0xFF16A34A),
                          size: 20,
                        ),
                        onPressed: () async {
                          final msg = await PaymentReminderService.buildReminderMessage(
                            customer: {
                              'name': name,
                              'mobile': mobile,
                            },
                            pendingAmount: pending,
                            invoiceNumber: '$maxDays+ days overdue bills',
                          );
                          await PaymentReminderService.sendWhatsApp(
                            rawPhone: mobile,
                            message: msg,
                          );
                        },
                      ),
                  ],
                ),
              ),
            );
          }),
          const SizedBox(height: 12),
        ],
        const Text(
          'Invoice-wise Aging Breakup',
          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
        ),
        const SizedBox(height: 8),
        ...summary.rows.map((r) {
          final Color badgeColor = switch (r.bucket) {
            '90+' => AppColors.crimson,
            '61-90' => const Color(0xFFEA580C),
            '31-60' => AppColors.amber,
            _ => AppColors.sapphire,
          };
          return Card(
            color: Theme.of(context).cardColor,
            margin: const EdgeInsets.only(bottom: 8),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            child: ListTile(
              title: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: badgeColor.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      '${r.bucket}d',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        color: badgeColor,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${r.invoiceNumber} • ${r.customerName}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                    ),
                  ),
                ],
              ),
              subtitle: Text(
                'Due: ${_date(r.dueDate)} • Overdue: ${r.daysPastDue} days'
                '${r.interestAmount > 0 ? ' • Int: ${_money(r.interestAmount)}' : ''}',
                style: const TextStyle(fontSize: 11.5),
              ),
              trailing: Text(
                _money(r.pendingAmount),
                style: TextStyle(
                  fontWeight: FontWeight.w900,
                  color: badgeColor,
                ),
              ),
            ),
          );
        }),
      ],
    );
  }

  Widget _buildHsnSummaryReport() {
    if (_hsnSummary.isEmpty) {
      return const _EmptyReport(
        message: 'No HSN/SAC outward supplies found for this period.',
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor:
                        Theme.of(context).brightness == Brightness.dark
                            ? AppColors.sapphireBright
                            : const Color(0xFF0F172A),
                    foregroundColor: Colors.white,
                  ),
                  onPressed: () {
                    final csv =
                        CsvExportService.buildHsnSacSummaryCsv(_hsnSummary);
                    CsvExportService.saveOrShareCsv(
                      context: context,
                      fileName: 'GSTR1_Table12_HSN_Summary.csv',
                      csvContent: csv,
                      share: false,
                    );
                  },
                  icon: const Icon(Icons.download_rounded, size: 17),
                  label: const Text('Export Table 12 CSV'),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: () {
                  final csv =
                      CsvExportService.buildHsnSacSummaryCsv(_hsnSummary);
                  CsvExportService.saveOrShareCsv(
                    context: context,
                    fileName: 'GSTR1_Table12_HSN_Summary.csv',
                    csvContent: csv,
                    share: true,
                  );
                },
                icon: const Icon(Icons.share_rounded, size: 17),
                label: const Text('Share'),
              ),
            ],
          ),
        ),
        ..._hsnSummary.map((r) {
          final hsn = (r['hsn_sac'] ?? '998233').toString();
          final desc = (r['description'] ?? 'Consultancy Service').toString();
          final rate = ((r['gst_rate'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(0);
          final taxVal = (r['taxable_value'] as num?)?.toDouble() ?? 0.0;
          final c = (r['cgst'] as num?)?.toDouble() ?? 0.0;
          final s = (r['sgst'] as num?)?.toDouble() ?? 0.0;
          final ig = (r['igst'] as num?)?.toDouble() ?? 0.0;
          final tot = (r['total_value'] as num?)?.toDouble() ?? 0.0;
          return Card(
            elevation: 1,
            margin: const EdgeInsets.only(bottom: 10),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            child: ListTile(
              title: Text(
                'HSN/SAC $hsn ($rate% GST) • $desc',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
              ),
              subtitle: Text(
                'Taxable: ₹${taxVal.toStringAsFixed(2)} • CGST: ₹${c.toStringAsFixed(2)} • SGST: ₹${s.toStringAsFixed(2)} • IGST: ₹${ig.toStringAsFixed(2)}',
                style: const TextStyle(fontSize: 11.5),
              ),
              trailing: Text(
                '₹${tot.toStringAsFixed(2)}',
                style: TextStyle(
                  fontWeight: FontWeight.w900,
                  color: Theme.of(context).brightness == Brightness.dark
                      ? AppColors.sapphireBright
                      : const Color(0xFF0F172A),
                ),
              ),
            ),
          );
        }),
      ],
    );
  }

  Widget _buildTdsReport() {
    final tRows =
        (_tdsReport['rows'] as List?)?.cast<Map<String, dynamic>>() ?? const [];
    final totalCash = (_tdsReport['total_cash'] as num?)?.toDouble() ?? 0.0;
    final totalTds = (_tdsReport['total_tds'] as num?)?.toDouble() ?? 0.0;
    final totalSettled =
        (_tdsReport['total_settled'] as num?)?.toDouble() ?? 0.0;
    if (tRows.isEmpty) {
      return const _EmptyReport(
        message: 'No TDS deductions recorded yet. Enter TDS Deducted while recording client payments.',
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Card(
          color: const Color(0xFF0F172A),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          margin: const EdgeInsets.only(bottom: 12),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Total TDS Receivable (Form 26AS)',
                      style: TextStyle(color: Colors.white70, fontSize: 11.5),
                    ),
                    Text(
                      '₹${totalTds.toStringAsFixed(2)}',
                      style: const TextStyle(
                        color: Color(0xFF10B981),
                        fontSize: 20,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ],
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      'Cash: ₹${totalCash.toStringAsFixed(0)}',
                      style: const TextStyle(color: Colors.white70, fontSize: 12),
                    ),
                    Text(
                      'Settled: ₹${totalSettled.toStringAsFixed(0)}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 12.5,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF0F766E),
                    foregroundColor: Colors.white,
                  ),
                  onPressed: () {
                    final csv = CsvExportService.buildTds26asCsv(tRows);
                    CsvExportService.saveOrShareCsv(
                      context: context,
                      fileName: 'PSTC_TDS_26AS_Receivables.csv',
                      csvContent: csv,
                      share: false,
                    );
                  },
                  icon: const Icon(Icons.download_rounded, size: 17),
                  label: const Text('Export 26AS TDS CSV'),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: () {
                  final csv = CsvExportService.buildTds26asCsv(tRows);
                  CsvExportService.saveOrShareCsv(
                    context: context,
                    fileName: 'PSTC_TDS_26AS_Receivables.csv',
                    csvContent: csv,
                    share: true,
                  );
                },
                icon: const Icon(Icons.share_rounded, size: 17),
                label: const Text('Share'),
              ),
            ],
          ),
        ),
        ...tRows.map((r) {
          final cash = (r['amount'] as num?)?.toDouble() ?? 0.0;
          final tds = (r['tds_amount'] as num?)?.toDouble() ?? 0.0;
          final pan = (r['customer_pan'] ?? '').toString().trim();
          final invNo = (r['invoice_number'] ?? 'Advance').toString();
          return Card(
            elevation: 1,
            margin: const EdgeInsets.only(bottom: 8),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            child: ListTile(
              title: Text(
                (r['customer_name'] ?? 'Client').toString(),
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
              ),
              subtitle: Text(
                '${_date(r['payment_date'])} • Inv: $invNo${pan.isNotEmpty ? ' • PAN: $pan' : ''}\nCash: ₹${cash.toStringAsFixed(2)}',
                style: const TextStyle(fontSize: 11.5),
              ),
              trailing: Text(
                'TDS ₹${tds.toStringAsFixed(2)}',
                style: const TextStyle(
                  fontWeight: FontWeight.w900,
                  color: Color(0xFF0F766E),
                ),
              ),
            ),
          );
        }),
      ],
    );
  }

  // MAIN SCREEN

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final onSurface = theme.colorScheme.onSurface;
    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: _darkBlack,
        foregroundColor: Colors.white,
        title: const Text('Reports'),
        actions: [
          IconButton(
            tooltip: 'Refresh Reports',
            onPressed: _loadReports,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _isLoading
          ? const Center(
              child: CircularProgressIndicator(),
            )
          : RefreshIndicator(
              onRefresh: _loadReports,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  // ==========================================
                  // EXECUTIVE KPI ROW
                  // ==========================================
                  Row(
                    children: [
                      Expanded(
                        child: _executiveMetricTile(
                          title: 'Total Billing',
                          amount: _displayBilling,
                          icon: Icons.receipt_long_rounded,
                          accentColor: AppColors.sapphire,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _executiveMetricTile(
                          title: 'Collected',
                          amount: _displayCollected,
                          icon: Icons.check_circle_rounded,
                          accentColor: AppColors.emerald,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _executiveMetricTile(
                          title: 'Outstanding',
                          amount: _displayOutstanding,
                          icon: Icons.pending_actions_rounded,
                          accentColor: _displayOutstanding > 0
                              ? AppColors.amber
                              : AppColors.emerald,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),

                  // ==========================================
                  // REPORT & PERIOD SELECTOR
                  // ==========================================
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: theme.cardColor,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: theme.dividerColor),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFF0F172A).withValues(alpha: 0.04),
                          blurRadius: 12,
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
                              padding: const EdgeInsets.all(6),
                              decoration: BoxDecoration(
                                color: onSurface.withValues(alpha: 0.08),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Icon(
                                Icons.analytics_rounded,
                                color: onSurface,
                                size: 18,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'STATUTORY & TAX FILINGS',
                                    style: TextStyle(
                                      color: onSurface.withValues(alpha: 0.65),
                                      fontSize: 10,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 0.8,
                                    ),
                                  ),
                                  Text(
                                    'Select Report & Assessment Period',
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 14,
                                      color: onSurface,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),

                        // Report Type Selector Chips
                        const Text(
                          'REPORT CATEGORY',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.6,
                            color: Color(0xFF64748B),
                          ),
                        ),
                        const SizedBox(height: 8),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              'Monthly Billing',
                              'GSTR-1 Outward Supplies',
                              'HSN/SAC Table 12',
                              'TDS (26AS)',
                              'Payment Collection',
                              'Customer-wise',
                              'Outstanding',
                              'Aging Analysis',
                              'GSTR-9 Annual Summary',
                            ].map((rep) {
                              final isSel = _selectedReport == rep;
                              final isDark = theme.brightness == Brightness.dark;
                              final selBg = isDark
                                  ? AppColors.sapphireBright
                                  : const Color(0xFF0F172A);
                              return Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: ChoiceChip(
                                  label: Text(
                                    rep == 'GSTR-1 Outward Supplies'
                                        ? 'GSTR-1 Return'
                                        : rep,
                                  ),
                                  selected: isSel,
                                  selectedColor: selBg,
                                  backgroundColor: theme.scaffoldBackgroundColor,
                                  side: BorderSide(
                                    color: isSel ? selBg : theme.dividerColor,
                                    width: isSel ? 1 : 0.8,
                                  ),
                                  labelStyle: TextStyle(
                                    color: isSel ? Colors.white : onSurface,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 11.5,
                                  ),
                                  onSelected: (_) {
                                    setState(() => _selectedReport = rep);
                                  },
                                ),
                              );
                            }).toList(),
                          ),
                        ),

                        const SizedBox(height: 14),

                        // Financial Year Dropdown
                        DropdownButtonFormField<String>(
                          initialValue: _selectedFy,
                          decoration: InputDecoration(
                            filled: true,
                            fillColor: theme.scaffoldBackgroundColor,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(color: theme.dividerColor),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(color: theme.dividerColor),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: const BorderRadius.all(Radius.circular(12)),
                              borderSide: BorderSide(color: theme.colorScheme.primary, width: 1.5),
                            ),
                            labelText: 'Financial Year (FY)',
                            prefixIcon: Icon(Icons.date_range_rounded,
                                color: onSurface, size: 20),
                            contentPadding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 10),
                          ),
                          items: FinancialYear.options.map((fy) {
                            return DropdownMenuItem(
                              value: fy,
                              child: Text(
                                fy,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            );
                          }).toList(),
                          onChanged: (val) {
                            if (val != null) {
                              setState(() {
                                _selectedFy = val;
                                final range = FinancialYear.getRange(val);
                                if (range != null) {
                                  if (_selectedMonth.isBefore(range.start) ||
                                      _selectedMonth.isAfter(range.end)) {
                                    _selectedMonth = DateTime(
                                        range.start.year, range.start.month, 1);
                                  }
                                  if (_fromDate.isBefore(range.start) ||
                                      _fromDate.isAfter(range.end)) {
                                    _fromDate = range.start;
                                  }
                                  if (_toDate.isBefore(range.start) ||
                                      _toDate.isAfter(range.end)) {
                                    _toDate = DateTime(
                                      range.end.year,
                                      range.end.month,
                                      range.end.day,
                                    );
                                  }
                                }
                              });
                              _loadReports();
                            }
                          },
                        ),

                        const SizedBox(height: 12),

                        if (_selectedReport == 'Monthly Billing' ||
                            _selectedReport == 'GSTR-1 Outward Supplies')
                          InkWell(
                            onTap: _chooseMonth,
                            borderRadius: BorderRadius.circular(12),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 14, vertical: 12),
                              decoration: BoxDecoration(
                                color: theme.scaffoldBackgroundColor,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: theme.dividerColor),
                              ),
                              child: Row(
                                children: [
                                  Icon(Icons.calendar_month_rounded,
                                      color: onSurface, size: 20),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      'Tax Month: $_monthLabel',
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: onSurface,
                                      ),
                                    ),
                                  ),
                                  Icon(Icons.arrow_drop_down,
                                      color: onSurface.withValues(alpha: 0.65)),
                                ],
                              ),
                            ),
                          ),

                        if (_selectedReport == 'Payment Collection') ...[
                          Text(
                            'PAYMENT DATE RANGE',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.6,
                              color: onSurface.withValues(alpha: 0.65),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: _chooseFromDate,
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: onSurface,
                                    side: BorderSide(color: theme.dividerColor),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    padding: const EdgeInsets.symmetric(vertical: 10),
                                  ),
                                  icon: Icon(Icons.date_range,
                                      size: 16, color: onSurface),
                                  label: Text(
                                    'From\n${_date(_fromDate)}',
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                        fontSize: 12, fontWeight: FontWeight.w600),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: _chooseToDate,
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: onSurface,
                                    side: BorderSide(color: theme.dividerColor),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    padding: const EdgeInsets.symmetric(vertical: 10),
                                  ),
                                  icon: Icon(Icons.event,
                                      size: 16, color: onSurface),
                                  label: Text(
                                    'To\n${_date(_toDate)}',
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                        fontSize: 12, fontWeight: FontWeight.w600),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Selected Range: $_dateRangeLabel',
                            style: TextStyle(
                              color: onSurface.withValues(alpha: 0.65),
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],

                        const SizedBox(height: 16),

                        // Export Actions Row
                        Row(
                          children: [
                            Expanded(
                              child: SizedBox(
                                height: 48,
                                child: ElevatedButton.icon(
                                  onPressed: _isExporting ? null : _savePdf,
                                  icon: const Icon(Icons.save_alt_rounded,
                                      size: 18, color: Colors.white),
                                  label: const Text(
                                    'Save PDF',
                                    style: TextStyle(
                                        fontWeight: FontWeight.bold, fontSize: 13),
                                  ),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor:
                                        theme.brightness == Brightness.dark
                                            ? AppColors.sapphireBright
                                            : const Color(0xFF0F172A),
                                    foregroundColor: Colors.white,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    elevation: 2,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: SizedBox(
                                height: 48,
                                child: ElevatedButton.icon(
                                  onPressed: _isExporting ? null : _sharePdf,
                                  icon: const Icon(Icons.share_rounded, size: 18),
                                  label: const Text(
                                    'Share PDF',
                                    style: TextStyle(
                                        fontWeight: FontWeight.bold, fontSize: 13),
                                  ),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: const Color(0xFF1E293B),
                                    foregroundColor: Colors.white,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    elevation: 2,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: _isExporting ? null : _exportPdf,
                                icon: _isExporting
                                    ? SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: onSurface,
                                        ),
                                      )
                                    : Icon(Icons.print_rounded,
                                        size: 18, color: onSurface),
                                label: Text(
                                  _isExporting
                                      ? 'Preparing PDF...'
                                      : 'Preview / Print',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 12.5,
                                    color: onSurface,
                                  ),
                                ),
                                style: OutlinedButton.styleFrom(
                                  side: BorderSide(color: theme.dividerColor),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  padding: const EdgeInsets.symmetric(vertical: 12),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: _exportTallyXml,
                                icon: Icon(
                                  Icons.code_rounded,
                                  size: 18,
                                  color: theme.brightness == Brightness.dark
                                      ? AppColors.sapphireBright
                                      : const Color(0xFF1E3A8A),
                                ),
                                label: Text(
                                  'Tally XML',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 12.5,
                                    color: theme.brightness == Brightness.dark
                                        ? AppColors.sapphireBright
                                        : const Color(0xFF1E3A8A),
                                  ),
                                ),
                                style: OutlinedButton.styleFrom(
                                  side: BorderSide(
                                    color: theme.brightness == Brightness.dark
                                        ? AppColors.sapphireBright
                                        : const Color(0xFF1E3A8A),
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  padding: const EdgeInsets.symmetric(vertical: 12),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  _buildSelectedReport(),
                  const SizedBox(height: 24),
                  Text(
                    'Note: Reports use the current invoice and '
                    'payment records. Payment Collection uses the '
                    'selected date range.',
                    style: TextStyle(
                      color: onSurface.withValues(alpha: 0.6),
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

class _EmptyReport extends StatelessWidget {
  final String message;

  const _EmptyReport({required this.message});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      color: theme.cardColor,
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Center(
          child: Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
            ),
          ),
        ),
      ),
    );
  }
}
