import 'package:flutter/material.dart';

import '../database/database_helper.dart';
import '../services/payment_reminder_service.dart';
import '../theme/app_theme.dart';
import '../utils/app_strings.dart';

class BulkReminderSheet extends StatefulWidget {
  final List<Map<String, dynamic>> overdueInvoices;

  const BulkReminderSheet({
    super.key,
    required this.overdueInvoices,
  });

  static Future<void> open(
    BuildContext context,
    List<Map<String, dynamic>> overdueInvoices,
  ) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).cardColor,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (_) => BulkReminderSheet(overdueInvoices: overdueInvoices),
    );
  }

  @override
  State<BulkReminderSheet> createState() => _BulkReminderSheetState();
}

class _BulkReminderSheetState extends State<BulkReminderSheet> {
  final Set<int> _sentIds = {};
  final Set<int> _sendingIds = {};
  String? _statusMessage;

  double _effectiveDueFor(Map<String, dynamic> inv) {
    final effective = inv['effective_due'];
    if (effective is num) {
      return effective.toDouble().clamp(0.0, double.infinity);
    }
    final total = (inv['total'] as num?)?.toDouble() ?? 0.0;
    final paid = (inv['paid_amount'] as num?)?.toDouble() ?? 0.0;
    return (total - paid).clamp(0.0, double.infinity);
  }

  Future<void> _sendForInvoice(Map<String, dynamic> inv) async {
    final cid = (inv['customer_id'] as num?)?.toInt();
    final invId = (inv['id'] as num?)?.toInt() ?? 0;
    if (_sendingIds.contains(invId)) return;
    final due = _effectiveDueFor(inv);
    if (due <= 0.009) {
      if (!mounted) return;
      setState(() {
        _statusMessage = 'This invoice has no pending due.';
      });
      return;
    }

    setState(() {
      _sendingIds.add(invId);
      _statusMessage = null;
    });
    try {
      Map<String, dynamic> cust = {
        'name': inv['customer_name'] ?? inv['business_name'] ?? 'Customer',
        'business_name': inv['business_name'] ?? '',
        'mobile': inv['customer_mobile'] ?? '',
      };
      if (cid != null && cid > 0) {
        final fetched = await DatabaseHelper.instance.getCustomerById(cid);
        if (fetched != null) cust = fetched;
      }

      final mobile = (cust['mobile'] ?? '').toString().trim();
      if (mobile.isEmpty) {
        if (!mounted) return;
        setState(() {
          _statusMessage =
              'Customer mobile number is missing for WhatsApp reminder.';
        });
        return;
      }

      final msg = await PaymentReminderService.buildReminderMessage(
        customer: cust,
        pendingAmount: due,
        invoiceNumber: (inv['invoice_number'] ?? '').toString(),
        invoiceDate: (inv['invoice_date'] ?? '').toString(),
      );

      final ok = await PaymentReminderService.sendWhatsApp(
        rawPhone: mobile,
        message: msg,
      );
      if (!mounted) return;
      if (ok) {
        setState(() => _sentIds.add(invId));
      } else {
        setState(() {
          _statusMessage = 'Could not open WhatsApp for this client.';
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusMessage = 'Unable to send reminder: $e';
      });
    } finally {
      if (mounted) {
        setState(() => _sendingIds.remove(invId));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        18,
        18,
        18,
        MediaQuery.of(context).padding.bottom + 18,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.72,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.notifications_active_rounded,
                    color: AppColors.crimson),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    AppStrings.t(
                      'Overdue Payment Reminders (${widget.overdueInvoices.length})',
                      'நிலுவை கட்டண நினைவூட்டல் (${widget.overdueInvoices.length})',
                    ),
                    style: TextStyle(
                      fontSize: 16.5,
                      fontWeight: FontWeight.w800,
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
            Text(
              'Tap WhatsApp next to each party to send invoice amount + UPI/Bank details.',
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.onSurface.withValues(
                      alpha: 0.68,
                    ),
              ),
            ),
            if (_statusMessage != null) ...[
              const SizedBox(height: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: AppColors.crimsonSoft,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                      color: AppColors.crimson.withValues(alpha: 0.3)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.error_outline_rounded,
                        size: 16, color: AppColors.crimson),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _statusMessage!,
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.crimson,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    GestureDetector(
                      onTap: () => setState(() => _statusMessage = null),
                      child: const Icon(Icons.close_rounded,
                          size: 16, color: AppColors.crimson),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 12),
            Expanded(
              child: ListView.separated(
                itemCount: widget.overdueInvoices.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (_, idx) {
                  final inv = widget.overdueInvoices[idx];
                  final invId = (inv['id'] as num?)?.toInt() ?? 0;
                  final isSent = _sentIds.contains(invId);
                  final due = _effectiveDueFor(inv);
                  final days = (inv['days_overdue'] as num?)?.toInt() ?? 0;
                  final name = (inv['customer_name'] ??
                          inv['business_name'] ??
                          'Customer')
                      .toString();

                  return ListTile(
                    contentPadding: const EdgeInsets.symmetric(vertical: 4),
                    title: Text(
                      name,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13.5,
                      ),
                    ),
                    subtitle: Text(
                      '${inv['invoice_number']} • Due: ₹${due.toStringAsFixed(0)} ($days days late)',
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: AppColors.crimson,
                      ),
                    ),
                    trailing: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: isSent
                            ? AppColors.emerald
                            : const Color(0xFF047857),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 6),
                      ),
                      icon: Icon(
                        isSent ? Icons.check_rounded : Icons.chat_rounded,
                        size: 15,
                      ),
                      label: Text(
                        isSent ? 'Sent' : 'WhatsApp',
                        style: const TextStyle(
                            fontSize: 11.5, fontWeight: FontWeight.w700),
                      ),
                      onPressed:
                          _sendingIds.contains(invId)
                              ? null
                              : () => _sendForInvoice(inv),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
