import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/notification_service.dart';

class NotificationSettingsScreen extends StatefulWidget {
  const NotificationSettingsScreen({super.key});

  @override
  State<NotificationSettingsScreen> createState() =>
      _NotificationSettingsScreenState();
}

class _NotificationSettingsScreenState
    extends State<NotificationSettingsScreen> {
  static const Color primaryRed = Color(0xFFE50914);
  static const Color darkBlack = Color(0xFF111111);
  static const Color background = Color(0xFFF6F7F9);

  bool _invoiceReminders = true;
  bool _paymentReminders = true;
  bool _overdueReminders = true;
  bool _gstr1Reminders = true;
  bool _gstr3bReminders = true;
  bool _soundEnabled = true;
  bool _vibrationEnabled = true;

  TimeOfDay _reminderTime = const TimeOfDay(hour: 10, minute: 0);

  bool _isLoading = true;
  bool _isTestingNotification = false;
  bool _isUpdatingReminder = false;

  @override
  void initState() {
    super.initState();
    _loadPreferences();
  }

  Future<void> _loadPreferences() async {
    try {
      final prefs = await SharedPreferences.getInstance();

      if (!mounted) return;

      final hour = prefs.getInt('notification_reminder_hour') ?? 10;
      final minute = prefs.getInt('notification_reminder_minute') ?? 0;

      setState(() {
        _reminderTime = TimeOfDay(hour: hour, minute: minute);
        _invoiceReminders =
            prefs.getBool('notification_invoice_reminders') ?? true;
        _paymentReminders =
            prefs.getBool('notification_payment_reminders') ?? true;
        _overdueReminders =
            prefs.getBool('notification_overdue_reminders') ?? true;
        _gstr1Reminders =
            prefs.getBool('notification_gstr1_reminders') ?? true;
        _gstr3bReminders =
            prefs.getBool('notification_gstr3b_reminders') ?? true;
        _soundEnabled =
            prefs.getBool('notification_sound_enabled') ?? true;
        _vibrationEnabled =
            prefs.getBool('notification_vibration_enabled') ?? true;
        _isLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      _showMessage('Failed to load notification settings.');
    }
  }

  Future<void> _changePreference({
    required String key,
    required bool value,
    required void Function(bool) update,
  }) async {
    if (_isUpdatingReminder) return;

    final previousValue = switch (key) {
      'notification_invoice_reminders' => _invoiceReminders,
      'notification_payment_reminders' => _paymentReminders,
      'notification_overdue_reminders' => _overdueReminders,
      'notification_gstr1_reminders' => _gstr1Reminders,
      'notification_gstr3b_reminders' => _gstr3bReminders,
      'notification_sound_enabled' => _soundEnabled,
      _ => _vibrationEnabled,
    };

    final isReminder =
        key == 'notification_invoice_reminders' ||
        key == 'notification_payment_reminders';

    if (isReminder) {
      setState(() => _isUpdatingReminder = true);
    } else {
      setState(() => update(value));
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(key, value);

      if (isReminder) {
        if (mounted) {
          setState(() => update(value));
        }

        final success =
            await NotificationService.instance.scheduleDailyReminders(
          invoiceEnabled: _invoiceReminders,
          paymentEnabled: _paymentReminders,
          hour: _reminderTime.hour,
          minute: _reminderTime.minute,
        );

        if (!mounted) return;

        if (!success) {
          _showMessage(
            'Notification permission not granted. '
            'Please allow notifications in device Settings.',
          );
        } else if (value) {
          _showMessage(
            'Daily ${_reminderTime.format(context)} reminder scheduled.',
          );
        } else {
          _showMessage('Reminder turned OFF.');
        }
      } else {
        if (!mounted) return;
        _showMessage('Preference saved.');
      }
    } catch (e) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(key, previousValue);

      if (!mounted) return;

      setState(() {
        update(previousValue);
      });

      _showMessage('Failed to update settings: $e');
    } finally {
      if (mounted && isReminder) {
        setState(() => _isUpdatingReminder = false);
      }
    }
  }

  Future<void> _selectReminderTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _reminderTime,
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: const ColorScheme.light(
              primary: primaryRed,
              onPrimary: Colors.white,
              onSurface: darkBlack,
            ),
          ),
          child: child!,
        );
      },
    );

    if (picked != null && picked != _reminderTime) {
      setState(() {
        _reminderTime = picked;
      });

      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('notification_reminder_hour', picked.hour);
      await prefs.setInt('notification_reminder_minute', picked.minute);

      await NotificationService.instance.scheduleDailyReminders(
        invoiceEnabled: _invoiceReminders,
        paymentEnabled: _paymentReminders,
        hour: picked.hour,
        minute: picked.minute,
      );

      if (!mounted) return;
      _showMessage(
        'Daily reminder scheduled for ${picked.format(context)}',
      );
    }
  }

  Future<void> _sendTestNotification() async {
    if (_isTestingNotification) return;

    setState(() => _isTestingNotification = true);

    try {
      final success =
          await NotificationService.instance.showTestNotification();

      if (!mounted) return;

      if (success) {
        _showMessage(
          'Test Notification sent! Please check your notification tray.',
        );
      } else {
        _showMessage(
          'Notification permission not granted. '
          'Please allow notifications in device Settings.',
        );
      }
    } catch (e) {
      if (!mounted) return;
      _showMessage('Failed to send notification: $e');
    } finally {
      if (mounted) {
        setState(() => _isTestingNotification = false);
      }
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 3),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Widget _buildSectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8, top: 16),
      child: Text(
        title,
        style: const TextStyle(
          fontWeight: FontWeight.bold,
          color: Colors.black54,
          fontSize: 12,
          letterSpacing: 1,
        ),
      ),
    );
  }

  Widget _buildSwitchTile({
    required IconData icon,
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return SwitchListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      activeThumbColor: primaryRed,
      secondary: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: primaryRed.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(
          icon,
          color: primaryRed,
          size: 22,
        ),
      ),
      title: Text(
        title,
        style: const TextStyle(
          fontWeight: FontWeight.bold,
          fontSize: 15,
          color: darkBlack,
        ),
      ),
      subtitle: Text(
        subtitle,
        style: const TextStyle(
          fontSize: 12,
          color: Colors.black54,
        ),
      ),
      value: value,
      onChanged: onChanged,
    );
  }

  @override
  Widget build(BuildContext context) {
    final anyReminderActive = _invoiceReminders || _paymentReminders;

    return Scaffold(
      backgroundColor: background,
      appBar: AppBar(
        title: const Text(
          'Notification Preferences',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        backgroundColor: darkBlack,
        foregroundColor: Colors.white,
        elevation: 0,
      ),
      body: _isLoading
          ? const Center(
              child: CircularProgressIndicator(color: primaryRed),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                // Top Schedule Status Banner
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: Colors.grey.shade200),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.03),
                        blurRadius: 10,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          color: anyReminderActive
                              ? Colors.green.shade50
                              : Colors.grey.shade100,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Icon(
                          anyReminderActive
                              ? Icons.alarm_on_rounded
                              : Icons.alarm_off_rounded,
                          color: anyReminderActive
                              ? Colors.green.shade700
                              : Colors.grey,
                          size: 26,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              anyReminderActive
                                  ? 'Active Daily Schedule'
                                  : 'Reminders Inactive',
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                                color: darkBlack,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              anyReminderActive
                                  ? 'Fires daily at ${_reminderTime.format(context)}'
                                  : 'Turn on invoice or payment alerts below',
                              style: const TextStyle(
                                fontSize: 12,
                                color: Colors.black54,
                              ),
                            ),
                          ],
                        ),
                      ),
                      OutlinedButton(
                        onPressed: _selectReminderTime,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: primaryRed,
                          side: const BorderSide(color: primaryRed),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                        ),
                        child: Text(
                          _reminderTime.format(context),
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                // Section 1: Billing & Invoice Reminders
                _buildSectionHeader('BILLING & INVOICES'),
                Card(
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: BorderSide(color: Colors.grey.shade200),
                  ),
                  child: Column(
                    children: [
                      _buildSwitchTile(
                        icon: Icons.receipt_long_outlined,
                        title: 'Invoice Reminders',
                        subtitle: 'Daily review of pending and draft invoices',
                        value: _invoiceReminders,
                        onChanged: (val) => _changePreference(
                          key: 'notification_invoice_reminders',
                          value: val,
                          update: (v) => _invoiceReminders = v,
                        ),
                      ),
                      const Divider(height: 1, indent: 70),
                      _buildSwitchTile(
                        icon: Icons.payments_outlined,
                        title: 'Payment Collection Reminders',
                        subtitle: 'Daily morning review of total outstanding collections',
                        value: _paymentReminders,
                        onChanged: (val) => _changePreference(
                          key: 'notification_payment_reminders',
                          value: val,
                          update: (v) => _paymentReminders = v,
                        ),
                      ),
                      const Divider(height: 1, indent: 70),
                      _buildSwitchTile(
                        icon: Icons.error_outline_rounded,
                        title: 'Overdue Invoice Alerts',
                        subtitle: 'Specific alerts when invoices exceed due dates',
                        value: _overdueReminders,
                        onChanged: (val) => _changePreference(
                          key: 'notification_overdue_reminders',
                          value: val,
                          update: (v) => _overdueReminders = v,
                        ),
                      ),
                    ],
                  ),
                ),

                // Section 2: GST & Tax Compliance Alerts
                _buildSectionHeader('TAX & COMPLIANCE ALERTS'),
                Card(
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: BorderSide(color: Colors.grey.shade200),
                  ),
                  child: Column(
                    children: [
                      _buildSwitchTile(
                        icon: Icons.account_balance_outlined,
                        title: 'GSTR-1 Filing Reminder',
                        subtitle: 'Monthly 10th / 11th return filing deadline reminder',
                        value: _gstr1Reminders,
                        onChanged: (val) => _changePreference(
                          key: 'notification_gstr1_reminders',
                          value: val,
                          update: (v) => _gstr1Reminders = v,
                        ),
                      ),
                      const Divider(height: 1, indent: 70),
                      _buildSwitchTile(
                        icon: Icons.fact_check_outlined,
                        title: 'GSTR-3B Filing Reminder',
                        subtitle: 'Monthly 20th summary tax payment & return reminder',
                        value: _gstr3bReminders,
                        onChanged: (val) => _changePreference(
                          key: 'notification_gstr3b_reminders',
                          value: val,
                          update: (v) => _gstr3bReminders = v,
                        ),
                      ),
                    ],
                  ),
                ),

                // Section 3: Alert Behavior
                _buildSectionHeader('ALERT BEHAVIOR'),
                Card(
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: BorderSide(color: Colors.grey.shade200),
                  ),
                  child: Column(
                    children: [
                      _buildSwitchTile(
                        icon: Icons.volume_up_outlined,
                        title: 'Notification Sound',
                        subtitle: 'Play alert sound when reminder triggers',
                        value: _soundEnabled,
                        onChanged: (val) => _changePreference(
                          key: 'notification_sound_enabled',
                          value: val,
                          update: (v) => _soundEnabled = v,
                        ),
                      ),
                      const Divider(height: 1, indent: 70),
                      _buildSwitchTile(
                        icon: Icons.vibration_rounded,
                        title: 'Vibration Alert',
                        subtitle: 'Vibrate device for scheduled reminders',
                        value: _vibrationEnabled,
                        onChanged: (val) => _changePreference(
                          key: 'notification_vibration_enabled',
                          value: val,
                          update: (v) => _vibrationEnabled = v,
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 16),

                // Test Notification Action
                Card(
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: BorderSide(color: Colors.grey.shade200),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Row(
                          children: [
                            Icon(
                              Icons.notifications_active_outlined,
                              color: primaryRed,
                              size: 24,
                            ),
                            SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'Test Notification Alerts',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 15,
                                  color: darkBlack,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'Send an immediate preview notification with your current pending invoice & collection figures.',
                          style: TextStyle(
                            color: Colors.black54,
                            fontSize: 12,
                            height: 1.4,
                          ),
                        ),
                        const SizedBox(height: 14),
                        SizedBox(
                          width: double.infinity,
                          height: 46,
                          child: ElevatedButton.icon(
                            onPressed: _isTestingNotification
                                ? null
                                : _sendTestNotification,
                            icon: _isTestingNotification
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Icon(Icons.send_rounded, size: 18),
                            label: Text(
                              _isTestingNotification
                                  ? 'Sending Alert...'
                                  : 'Send Sample Reminder',
                              style: const TextStyle(fontWeight: FontWeight.bold),
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: primaryRed,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                const SizedBox(height: 20),
              ],
            ),
    );
  }
}
