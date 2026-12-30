
import 'package:flutter/material.dart';
import '../database/database_helper.dart';
import '../services/firestore_sync_service.dart';
import '../theme/app_theme.dart';

class DataManagementScreen extends StatefulWidget {
  const DataManagementScreen({super.key});

  @override
  State<DataManagementScreen> createState() =>
      _DataManagementScreenState();
}

class _DataManagementScreenState
    extends State<DataManagementScreen> {
  bool _isLoading = true;
  String? _errorMessage;

  int _customerCount = 0;
  int _invoiceCount = 0;
  int _paymentCount = 0;

  double _totalBilling = 0;
  double _totalPaid = 0;
  double _outstanding = 0;

  @override
  void initState() {
    super.initState();
    _loadData();
    FirestoreSyncService.instance.syncEventNotifier.addListener(_onRemoteSync);
  }

  int _loadSeq = 0;

  void _onRemoteSync() {
    if (mounted) _loadData(showSpinner: false);
  }

  @override
  void dispose() {
    FirestoreSyncService.instance.syncEventNotifier
        .removeListener(_onRemoteSync);
    super.dispose();
  }

  Future<void> _loadData({bool showSpinner = true}) async {
    final reqSeq = ++_loadSeq;
    if (mounted && (showSpinner || _isLoading)) {
      setState(() {
        _isLoading = true;
        _errorMessage = null;
      });
    }

    try {
      final db = DatabaseHelper.instance;
      final results = await Future.wait([
        db.getCustomerCount(),
        db.getInvoiceCount(),
        db.getPaymentCount(),
        db.getTotalInvoiceAmount(),
        db.getTotalPaidAmount(),
        db.getTotalOutstandingAmount(),
      ]);

      final customers = results[0] as int;
      final invoices = results[1] as int;
      final paymentCount = results[2] as int;
      final billing = results[3] as double;
      final paid = results[4] as double;
      final outstanding = results[5] as double;

      if (!mounted || reqSeq != _loadSeq) return;

      setState(() {
        _customerCount = customers;
        _invoiceCount = invoices;
        _paymentCount = paymentCount;
        _totalBilling = billing;
        _totalPaid = paid;
        _outstanding = outstanding;
        _errorMessage = null;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted || reqSeq != _loadSeq) return;

      setState(() {
        _isLoading = false;
        _errorMessage = e.toString();
      });
    }
  }

  String _formatAmount(double amount) {
    return '\u20B9 ${amount.toStringAsFixed(2)}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final onSurface = theme.colorScheme.onSurface;
    final muted = onSurface.withValues(alpha: 0.65);
    final accent = isDark ? AppColors.sapphireBright : const Color(0xFF0F172A);

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        title: const Text(
          'Data Management',
          style: TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.bold,
          ),
        ),
        backgroundColor: const Color(0xFF0F172A),
        iconTheme: const IconThemeData(color: Colors.white),
        actions: [
          IconButton(
            onPressed: _isLoading ? null : _loadData,
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh Data',
          ),
        ],
      ),
      body: _isLoading
          ? Center(
              child: CircularProgressIndicator(
                color: accent,
              ),
            )
          : _errorMessage != null
              ? _buildError(accent)
              : RefreshIndicator(
                  color: accent,
                  onRefresh: _loadData,
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      Text(
                        'Database Summary',
                        style: TextStyle(
                          fontSize: 21,
                          fontWeight: FontWeight.bold,
                          color: onSurface,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Your customers, invoices and payment records.',
                        style: TextStyle(
                          color: muted,
                        ),
                      ),
                      const SizedBox(height: 20),

                      _buildSectionTitle(context, 'Record Counts'),
                      const SizedBox(height: 10),

                      Row(
                        children: [
                          Expanded(
                            child: _buildCountCard(
                              context: context,
                              title: 'Customers',
                              count: _customerCount,
                              icon: Icons.people_alt_outlined,
                              color: accent,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: _buildCountCard(
                              context: context,
                              title: 'Invoices',
                              count: _invoiceCount,
                              icon: Icons.receipt_long_outlined,
                              color: accent,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),

                      _buildCountCard(
                        context: context,
                        title: 'Payment Records',
                        count: _paymentCount,
                        icon: Icons.payments_outlined,
                        color: accent,
                      ),

                      const SizedBox(height: 24),
                      _buildSectionTitle(context, 'Billing Summary'),
                      const SizedBox(height: 10),

                      _buildAmountCard(
                        context: context,
                        title: 'Total Billing',
                        amount: _formatAmount(_totalBilling),
                        icon: Icons.account_balance_wallet_outlined,
                        color: accent,
                      ),
                      _buildAmountCard(
                        context: context,
                        title: 'Total Paid',
                        amount: _formatAmount(_totalPaid),
                        icon: Icons.check_circle_outline,
                        color: AppColors.emerald,
                      ),
                      _buildAmountCard(
                        context: context,
                        title: 'Outstanding Amount',
                        amount: _formatAmount(_outstanding),
                        icon: Icons.pending_actions_outlined,
                        color: AppColors.amber,
                      ),

                      const SizedBox(height: 20),
                      Card(
                        elevation: 0,
                        color: theme.cardColor,
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Row(
                            crossAxisAlignment:
                                CrossAxisAlignment.start,
                            children: [
                              Icon(
                                Icons.info_outline,
                                color: accent,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  'This screen displays a summary of '
                                  'your saved data. It does not delete '
                                  'or modify customer, invoice or payment '
                                  'records.',
                                  style: TextStyle(
                                    height: 1.5,
                                    color: onSurface,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
    );
  }

  Widget _buildError(Color primaryRed) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.error_outline,
              size: 48,
              color: primaryRed,
            ),
            const SizedBox(height: 12),
            const Text(
              'Unable to load data',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              _errorMessage ?? 'An unknown error occurred.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            ElevatedButton.icon(
              onPressed: _loadData,
              icon: const Icon(Icons.refresh),
              label: const Text('Try Again'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSectionTitle(BuildContext context, String title) {
    return Text(
      title,
      style: TextStyle(
        fontSize: 17,
        fontWeight: FontWeight.bold,
        color: Theme.of(context).colorScheme.onSurface,
      ),
    );
  }

  Widget _buildCountCard({
    required BuildContext context,
    required String title,
    required int count,
    required IconData icon,
    required Color color,
  }) {
    final theme = Theme.of(context);
    final onSurface = theme.colorScheme.onSurface;
    return Card(
      elevation: 0,
      color: theme.cardColor,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: color, size: 28),
            const SizedBox(height: 12),
            Text(
              '$count',
              style: TextStyle(
                fontSize: 25,
                fontWeight: FontWeight.bold,
                color: onSurface,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              title,
              style: TextStyle(
                color: onSurface.withValues(alpha: 0.65),
                fontSize: 13,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAmountCard({
    required BuildContext context,
    required String title,
    required String amount,
    required IconData icon,
    required Color color,
  }) {
    final theme = Theme.of(context);
    final onSurface = theme.colorScheme.onSurface;
    return Card(
      elevation: 0,
      color: theme.cardColor,
      margin: const EdgeInsets.only(bottom: 10),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: color.withValues(alpha: 0.14),
          child: Icon(icon, color: color),
        ),
        title: Text(
          title,
          style: TextStyle(
            fontWeight: FontWeight.w500,
            color: onSurface,
          ),
        ),
        subtitle: Text(
          'Based on saved records',
          style: TextStyle(color: onSurface.withValues(alpha: 0.62)),
        ),
        trailing: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 140),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Text(
              amount,
              maxLines: 1,
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 15,
                color: onSurface,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
