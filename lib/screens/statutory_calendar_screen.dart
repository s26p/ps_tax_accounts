import 'package:flutter/material.dart';

import '../database/database_helper.dart';
import '../theme/app_theme.dart';
import '../utils/app_strings.dart';
import '../utils/financial_year.dart';

class StatutoryDueEvent {
  final int dayOfMonth;
  final String title;
  final String category; // 'GST', 'TDS', 'INCOME_TAX', 'NOTICE', 'CHEQUE', 'FILING'
  final String description;
  final bool isUrgent;

  const StatutoryDueEvent({
    required this.dayOfMonth,
    required this.title,
    required this.category,
    required this.description,
    this.isUrgent = false,
  });
}

class StatutoryCalendarService {
  static List<StatutoryDueEvent> getMonthlyStatutoryDates(int year, int month) {
    final events = <StatutoryDueEvent>[
      const StatutoryDueEvent(
        dayOfMonth: 7,
        title: 'TDS / TCS Challan Payment',
        category: 'TDS',
        description: 'Monthly deposit of Tax Deducted at Source (ITNS 281)',
      ),
      const StatutoryDueEvent(
        dayOfMonth: 11,
        title: 'GSTR-1 Monthly Due Date',
        category: 'GST',
        description: 'Outward supplies return for regular monthly taxpayers',
      ),
      const StatutoryDueEvent(
        dayOfMonth: 13,
        title: 'GSTR-1 IFF (QRMP Scheme)',
        category: 'GST',
        description: 'Invoice Furnishing Facility for quarterly filers',
      ),
      const StatutoryDueEvent(
        dayOfMonth: 15,
        title: 'EPF / ESIC Monthly Contribution',
        category: 'TDS',
        description: 'Monthly PF & ESIC remittance deadline',
      ),
      const StatutoryDueEvent(
        dayOfMonth: 20,
        title: 'GSTR-3B Monthly Due Date',
        category: 'GST',
        description: 'Monthly GST summary return & tax payment',
      ),
    ];

    if (month == 1 || month == 4 || month == 7 || month == 10) {
      events.add(const StatutoryDueEvent(
        dayOfMonth: 18,
        title: 'CMP-08 Composition GST',
        category: 'GST',
        description: 'Quarterly statement cum challan for Composition dealers',
      ));
      events.add(const StatutoryDueEvent(
        dayOfMonth: 22,
        title: 'GSTR-3B (QRMP Group 1 / TN)',
        category: 'GST',
        description: 'Quarterly payment / PMT-06 / QRMP due for South States',
      ));
    }

    if (month == 6) {
      events.add(const StatutoryDueEvent(
        dayOfMonth: 15,
        title: 'Advance Tax Q1 (15%)',
        category: 'INCOME_TAX',
        description: '1st installment of Advance Income Tax (>= 15% total)',
      ));
    } else if (month == 7) {
      events.add(const StatutoryDueEvent(
        dayOfMonth: 31,
        title: 'ITR Due Date (Non-Audit) & TDS Q1',
        category: 'INCOME_TAX',
        description: 'Individual ITR filing + Form 24Q/26Q Q1 return',
      ));
    } else if (month == 9) {
      events.add(const StatutoryDueEvent(
        dayOfMonth: 15,
        title: 'Advance Tax Q2 (45%)',
        category: 'INCOME_TAX',
        description: '2nd installment of Advance Tax (cumulative >= 45%)',
      ));
      events.add(const StatutoryDueEvent(
        dayOfMonth: 30,
        title: 'Tax Audit Report (Form 3CA/3CB-3CD)',
        category: 'INCOME_TAX',
        description: 'Income Tax Audit u/s 44AB submission deadline',
      ));
    } else if (month == 10) {
      events.add(const StatutoryDueEvent(
        dayOfMonth: 31,
        title: 'ITR (Audit Cases) & TDS Q2',
        category: 'INCOME_TAX',
        description: 'Audited return filing + Form 24Q/26Q Q2 return',
      ));
    } else if (month == 12) {
      events.add(const StatutoryDueEvent(
        dayOfMonth: 15,
        title: 'Advance Tax Q3 (75%)',
        category: 'INCOME_TAX',
        description: '3rd installment of Advance Tax (cumulative >= 75%)',
      ));
      events.add(const StatutoryDueEvent(
        dayOfMonth: 31,
        title: 'Belated / Revised ITR + GSTR-9 Annual',
        category: 'INCOME_TAX',
        description: 'Last date for Revised/Belated ITR & GST Annual Return',
      ));
    } else if (month == 1) {
      events.add(const StatutoryDueEvent(
        dayOfMonth: 31,
        title: 'TDS Q3 (24Q/26Q) Return',
        category: 'TDS',
        description: 'Oct–Dec quarterly TDS return filing',
      ));
    } else if (month == 3) {
      events.add(const StatutoryDueEvent(
        dayOfMonth: 15,
        title: 'Advance Tax Q4 (100%)',
        category: 'INCOME_TAX',
        description: 'Final 100% Advance Tax installment for FY close',
      ));
    } else if (month == 5) {
      events.add(const StatutoryDueEvent(
        dayOfMonth: 31,
        title: 'TDS Q4 (24Q/26Q) Return',
        category: 'TDS',
        description: 'Jan–Mar quarterly TDS return filing',
      ));
    }

    if (month == 1 || month == 4 || month == 7 || month == 10) {
      events.add(const StatutoryDueEvent(
        dayOfMonth: 24,
        title: 'GSTR-3B (QRMP Group 2)',
        category: 'GST',
        description: 'Quarterly return / tax settlement for remaining States',
      ));
    }

    events.sort((a, b) => a.dayOfMonth.compareTo(b.dayOfMonth));
    return events;
  }
}

class StatutoryCalendarScreen extends StatefulWidget {
  const StatutoryCalendarScreen({super.key});

  @override
  State<StatutoryCalendarScreen> createState() =>
      _StatutoryCalendarScreenState();
}

class _StatutoryCalendarScreenState extends State<StatutoryCalendarScreen> {
  DateTime _selectedMonth = DateTime(DateTime.now().year, DateTime.now().month, 1);
  bool _isLoading = true;
  List<StatutoryDueEvent> _events = [];

  static const _months = [
    'January', 'February', 'March', 'April', 'May', 'June',
    'July', 'August', 'September', 'October', 'November', 'December',
  ];

  @override
  void initState() {
    super.initState();
    _loadCalendar();
  }

  Future<void> _loadCalendar() async {
    if (mounted) setState(() => _isLoading = true);
    final base = StatutoryCalendarService.getMonthlyStatutoryDates(
      _selectedMonth.year,
      _selectedMonth.month,
    );
    final combined = <StatutoryDueEvent>[...base];

    try {
      final db = DatabaseHelper.instance;
      final notices = await db.getTaxNotices();
      for (final n in notices) {
        if (n['status'] == 'CLOSED' || n['status'] == 'REPLIED') continue;
        final dt = FinancialYear.parseDate(n['due_date']);
        if (dt != null &&
            dt.year == _selectedMonth.year &&
            dt.month == _selectedMonth.month) {
          combined.add(StatutoryDueEvent(
            dayOfMonth: dt.day,
            title: 'Notice Reply: ${n['customer_name']} (${n['section_code']})',
            category: 'NOTICE',
            description: '${n['authority']} • Due reply on ${n['due_date']}',
            isUrgent: true,
          ));
        }
      }

      final cheques = await db.getChequePdcEntries(statusFilter: 'PENDING');
      for (final c in cheques) {
        final dt = FinancialYear.parseDate(c['deposit_date']);
        if (dt != null &&
            dt.year == _selectedMonth.year &&
            dt.month == _selectedMonth.month) {
          combined.add(StatutoryDueEvent(
            dayOfMonth: dt.day,
            title: 'PDC Deposit: #${c['cheque_number']} (${c['customer_name']})',
            category: 'CHEQUE',
            description: 'Amount ₹${((c['amount'] as num?)?.toDouble() ?? 0).toStringAsFixed(0)}',
          ));
        }
      }

      final filings = await db.getComplianceFilings();
      for (final f in filings) {
        final st = (f['status'] ?? 'PENDING').toString().trim().toUpperCase();
        if (st == 'FILED') continue;
        final dt = FinancialYear.parseDate(f['due_date']);
        if (dt != null &&
            dt.year == _selectedMonth.year &&
            dt.month == _selectedMonth.month) {
          combined.add(StatutoryDueEvent(
            dayOfMonth: dt.day,
            title: '${f['filing_type']} Filing: ${f['customer_name']}',
            category: 'FILING',
            description: 'Period: ${f['period_label'] ?? ''}',
          ));
        }
      }

      final licenses = await db.getClientLicenses();
      for (final l in licenses) {
        if ((l['status'] ?? '').toString().toUpperCase() == 'RENEWED') continue;
        final dt = FinancialYear.parseDate(l['expiry_date']);
        if (dt != null &&
            dt.year == _selectedMonth.year &&
            dt.month == _selectedMonth.month) {
          combined.add(StatutoryDueEvent(
            dayOfMonth: dt.day,
            title: 'License Renewal: ${l['license_type']} (${l['customer_name']})',
            category: 'FILING',
            description: 'No: ${l['license_number'] ?? '-'} • Expiry: ${l['expiry_date']}',
            isUrgent: true,
          ));
        }
      }
    } catch (_) {}

    combined.sort((a, b) => a.dayOfMonth.compareTo(b.dayOfMonth));
    if (mounted) {
      setState(() {
        _events = combined;
        _isLoading = false;
      });
    }
  }

  void _shiftMonth(int delta) {
    setState(() {
      _selectedMonth = DateTime(_selectedMonth.year, _selectedMonth.month + delta, 1);
    });
    _loadCalendar();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final monthLabel = '${_months[_selectedMonth.month - 1]} ${_selectedMonth.year}';
    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: AppColors.obsidian,
        foregroundColor: Colors.white,
        title: Text(
          AppStrings.t('Statutory Tax Due Calendar', 'அரசு வரி கால அட்டவணை'),
        ),
      ),
      body: Column(
        children: [
          Container(
            color: theme.cardColor,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                IconButton(
                  onPressed: () => _shiftMonth(-1),
                  icon: const Icon(Icons.chevron_left_rounded),
                ),
                Text(
                  monthLabel,
                  style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
                ),
                IconButton(
                  onPressed: () => _shiftMonth(1),
                  icon: const Icon(Icons.chevron_right_rounded),
                ),
              ],
            ),
          ),
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : ListView.builder(
                    padding: const EdgeInsets.all(14),
                    itemCount: _events.length,
                    itemBuilder: (_, i) {
                      final ev = _events[i];
                      final Color c = switch (ev.category) {
                        'NOTICE' => AppColors.crimson,
                        'GST' => const Color(0xFF0F766E),
                        'INCOME_TAX' => AppColors.sapphire,
                        'TDS' => AppColors.amber,
                        'CHEQUE' => AppColors.emerald,
                        _ => isDark
                            ? AppColors.sapphireBright
                            : AppColors.obsidian,
                      };
                      return Card(
                        margin: const EdgeInsets.only(bottom: 10),
                        child: ListTile(
                          leading: Container(
                            width: 44,
                            height: 44,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: c.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              '${ev.dayOfMonth}',
                              style: TextStyle(
                                color: c,
                                fontWeight: FontWeight.w900,
                                fontSize: 16,
                              ),
                            ),
                          ),
                          title: Text(
                            ev.title,
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                          ),
                          subtitle: Text(
                            '${ev.category} • ${ev.description}',
                            style: const TextStyle(fontSize: 11.5),
                          ),
                          trailing: ev.isUrgent
                              ? const Icon(Icons.priority_high_rounded, color: AppColors.crimson)
                              : null,
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
