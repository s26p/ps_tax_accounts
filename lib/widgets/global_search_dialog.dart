import 'package:flutter/material.dart';

import '../database/database_helper.dart';
import '../screens/compliance_retainer_screen.dart';
import '../screens/customer_details_screen.dart';
import '../screens/expenses_cashbook_screen.dart';
import '../screens/invoice_details_screen.dart';
import '../screens/item_catalog_screen.dart';
import '../theme/app_theme.dart';
import '../utils/app_strings.dart';

class GlobalSearchDialog extends StatefulWidget {
  const GlobalSearchDialog({super.key});

  static Future<bool> open(BuildContext context) async {
    final navigator = Navigator.of(context);
    final routeBuilder = await showDialog<WidgetBuilder>(
      context: context,
      builder: (_) => const GlobalSearchDialog(),
    );
    if (routeBuilder == null) return false;
    await navigator.push(MaterialPageRoute<void>(builder: routeBuilder));
    return true;
  }

  @override
  State<GlobalSearchDialog> createState() => _GlobalSearchDialogState();
}

class _GlobalSearchDialogState extends State<GlobalSearchDialog> {
  final TextEditingController _ctrl = TextEditingController();
  bool _loading = false;
  Map<String, List<Map<String, dynamic>>> _results = const {
    'customers': [],
    'invoices': [],
    'catalog': [],
    'expenses': [],
    'filings': [],
  };

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _runSearch(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      setState(() {
        _loading = false;
        _results = const {
          'customers': [],
          'invoices': [],
          'catalog': [],
          'expenses': [],
          'filings': [],
        };
      });
      return;
    }
    setState(() => _loading = true);
    try {
      final data = await DatabaseHelper.instance.globalSearch(trimmed);
      if (!mounted || _ctrl.text.trim() != trimmed) return;
      setState(() {
        _results = data;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || _ctrl.text.trim() != trimmed) return;
      setState(() {
        _loading = false;
      });
    }
  }

  int get _totalHits =>
      (_results['customers']?.length ?? 0) +
      (_results['invoices']?.length ?? 0) +
      (_results['catalog']?.length ?? 0) +
      (_results['expenses']?.length ?? 0) +
      (_results['filings']?.length ?? 0);

  @override
  Widget build(BuildContext context) {
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640, maxHeight: 560),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              TextField(
                controller: _ctrl,
                autofocus: true,
                decoration: InputDecoration(
                  hintText: AppStrings.quickSearchHint,
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () {
                      if (_ctrl.text.isNotEmpty) {
                        _ctrl.clear();
                        _runSearch('');
                      } else {
                        Navigator.pop(context);
                      }
                    },
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onChanged: _runSearch,
              ),
              const SizedBox(height: 10),
              if (_loading)
                const LinearProgressIndicator(minHeight: 2)
              else
                const SizedBox(height: 2),
              Expanded(
                child: _ctrl.text.trim().isEmpty
                    ? Center(
                        child: Text(
                          AppStrings.t(
                            'Type client name, GSTIN, bill no, service or filing period...',
                            'கிளையன்ட் பெயர், GSTIN, பில் எண் அல்லது சேவையை உள்ளிடவும்...',
                          ),
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: AppColors.textMuted),
                        ),
                      )
                    : (_loading && _totalHits == 0)
                        ? const Center(child: CircularProgressIndicator())
                        : _totalHits == 0
                            ? const Center(
                                child: Text(
                                  'No matching records found',
                                  style: TextStyle(color: AppColors.textMuted),
                                ),
                              )
                            : ListView(
                            children: [
                              if ((_results['customers'] ?? []).isNotEmpty) ...[
                                _header('Clients / Parties'),
                                ...(_results['customers']!).map((c) => ListTile(
                                      leading: const Icon(Icons.person_rounded,
                                          color: AppColors.sapphire),
                                      title: Text((c['business_name']?.toString().isNotEmpty == true)
                                          ? c['business_name'].toString()
                                          : (c['name'] ?? '').toString()),
                                      subtitle: Text(
                                          '${c['mobile'] ?? ''} ${c['gstin'] ?? ''}'.trim()),
                                      onTap: () => Navigator.pop<WidgetBuilder>(
                                        context,
                                        (_) => CustomerDetailsScreen(customer: c),
                                      ),
                                    )),
                              ],
                              if ((_results['invoices'] ?? []).isNotEmpty) ...[
                                _header('Invoices, Quotes & Credit Notes'),
                                ...(_results['invoices']!).map((inv) => ListTile(
                                      leading: const Icon(
                                          Icons.receipt_long_rounded,
                                          color: AppColors.obsidian),
                                      title: Text(
                                          '${inv['invoice_number']} • ₹${((inv['total'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(0)}'),
                                      subtitle: Text(
                                          '${inv['doc_type'] ?? 'INVOICE'} • ${inv['customer_name'] ?? ''}'),
                                      onTap: () => Navigator.pop<WidgetBuilder>(
                                        context,
                                        (_) => InvoiceDetailsScreen(invoice: inv),
                                      ),
                                    )),
                              ],
                              if ((_results['filings'] ?? []).isNotEmpty) ...[
                                _header('Compliance Filings'),
                                ...(_results['filings']!).map((f) => ListTile(
                                      leading: const Icon(
                                          Icons.fact_check_rounded,
                                          color: AppColors.amber),
                                      title: Text(
                                          '${f['filing_type']} • ${f['period_label']}'),
                                      subtitle: Text(
                                          '${f['client_name']} (${f['status']})'),
                                      onTap: () => Navigator.pop<WidgetBuilder>(
                                        context,
                                        (_) => const ComplianceRetainerScreen(),
                                      ),
                                    )),
                              ],
                              if ((_results['catalog'] ?? []).isNotEmpty) ...[
                                _header('Items & Services Master'),
                                ...(_results['catalog']!).map((cat) => ListTile(
                                      leading: const Icon(
                                          Icons.inventory_2_rounded,
                                          color: AppColors.emerald),
                                      title: Text((cat['name'] ?? '').toString()),
                                      subtitle: Text(
                                          'SAC/HSN: ${cat['hsn_sac']} • ₹${cat['rate']}'),
                                      onTap: () => Navigator.pop<WidgetBuilder>(
                                        context,
                                        (_) => const ItemCatalogScreen(),
                                      ),
                                    )),
                              ],
                              if ((_results['expenses'] ?? []).isNotEmpty) ...[
                                _header('Expenses'),
                                ...(_results['expenses']!).map((ex) => ListTile(
                                      leading: const Icon(
                                          Icons.money_off_csred_rounded,
                                          color: AppColors.crimson),
                                      title: Text(
                                          '${ex['title']} • ₹${ex['amount']}'),
                                      subtitle: Text('${ex['category']}'),
                                      onTap: () => Navigator.pop<WidgetBuilder>(
                                        context,
                                        (_) => const ExpensesCashbookScreen(),
                                      ),
                                    )),
                              ],
                            ],
                          ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(String text) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 10, 4, 4),
      child: Text(
        text.toUpperCase(),
        style: const TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w800,
          color: AppColors.textMuted,
          letterSpacing: 0.7,
        ),
      ),
    );
  }
}
