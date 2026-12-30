import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/notification_service.dart';
import '../theme/app_theme.dart';
import '../widgets/mnc_toggle_switch.dart';

class NotificationSettingsScreen extends StatefulWidget {
  const NotificationSettingsScreen({super.key});

  @override
  State<NotificationSettingsScreen> createState() =>
      _NotificationSettingsScreenState();
}

class _NotificationSettingsScreenState
    extends State<NotificationSettingsScreen> {
  static const Color primaryRed = Color(0xFF0F172A);
  static const Color darkBlack = Color(0xFF0F172A);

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
  Future<void> _prefQueue = Future.value();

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
  }) {
    final completer = _prefQueue.then((_) async {
      if (!mounted) return;
      final previousValue = switch (key) {
        'notification_invoice_reminders' => _invoiceReminders,
        'notification_payment_reminders' => _paymentReminders,
        'notification_overdue_reminders' => _overdueReminders,
        'notification_gstr1_reminders' => _gstr1Reminders,
        'notification_gstr3b_reminders' => _gstr3bReminders,
        'notification_sound_enabled' => _soundEnabled,
        _ => _vibrationEnabled,
      };

      setState(() => update(value));

      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool(key, value);

        if (!NotificationService.isSupportedPlatform) {
          if (!mounted) return;
          _showMessage(
            value
                ? 'Preference saved (scheduled alerts require an Android device).'
                : 'Reminder preference turned OFF.',
          );
          return;
        }

        final success =
            await NotificationService.instance.syncAllPreferencesFromStorage(
          requestPermission: value,
        );

        if (!mounted) return;

        if (!success && value) {
          await prefs.setBool(key, previousValue);
          if (!mounted) return;
          setState(() => update(previousValue));
          _showMessage(
            'Notification permission not granted. Please allow in device Settings.',
          );
        } else if (value) {
          _showMessage('Reminder preference updated and active.');
        } else {
          _showMessage('Reminder preference turned OFF.');
        }
      } catch (e) {
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setBool(key, previousValue);
        } catch (_) {}

        if (!mounted) return;

        setState(() {
          update(previousValue);
        });

        _showMessage('Failed to update settings: $e');
      }
    });
    _prefQueue = completer.catchError((_) {});
    return completer;
  }

  Future<void> _selectReminderTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _reminderTime,
      builder: (context, child) {
        final theme = Theme.of(context);
        final isDark = theme.brightness == Brightness.dark;
        return Theme(
          data: theme.copyWith(
            colorScheme: isDark
                ? ColorScheme.dark(
                    primary: AppColors.sapphireBright,
                    onPrimary: Colors.white,
                    surface: theme.cardColor,
                    onSurface: theme.colorScheme.onSurface,
                  )
                : const ColorScheme.light(
                    primary: primaryRed,
                    onPrimary: Colors.white,
                    onSurface: darkBlack,
                  ),
          ),
          child: child!,
        );
      },
    );

    if (mounted && picked != null && picked != _reminderTime) {
      final previousTime = _reminderTime;
      setState(() {
        _reminderTime = picked;
      });

      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setInt('notification_reminder_hour', picked.hour);
        await prefs.setInt('notification_reminder_minute', picked.minute);

        if (!NotificationService.isSupportedPlatform) {
          if (!mounted) return;
          _showMessage(
            'Reminder time saved (${picked.format(context)}). Scheduled alerts activate on Android.',
          );
          return;
        }

        final success = await NotificationService.instance
            .syncAllPreferencesFromStorage(requestPermission: true);

        if (!mounted) return;
        if (!success) {
          _showMessage(
            'Time saved (${picked.format(context)}), but notification permission is disabled.',
          );
        } else {
          _showMessage(
            'Daily reminder scheduled for ${picked.format(context)}',
          );
        }
      } catch (e) {
        if (!mounted) return;
        setState(() => _reminderTime = previousTime);
        _showMessage('Failed to update reminder time: $e');
      }
    }
  }

  Future<void> _sendTestNotification() async {
    if (_isTestingNotification) return;
    if (!NotificationService.isSupportedPlatform) {
      _showMessage(
        'Sample tray notifications are supported on Android devices only.',
      );
      return;
    }

    setState(() => _isTestingNotification = true);

    try {
      final success = await NotificationService.instance.showTestNotification(
        sound: _soundEnabled,
        vibration: _vibrationEnabled,
      );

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
        style: TextStyle(
          fontWeight: FontWeight.bold,
          color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.62),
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
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final onSurface = theme.colorScheme.onSurface;
    final muted = onSurface.withValues(alpha: 0.65);
    final activeBg = isDark ? AppColors.sapphire : const Color(0xFF0F172A);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              gradient: value
                  ? LinearGradient(
                      colors: isDark
                          ? [AppColors.sapphire, AppColors.sapphireBright]
                          : const [Color(0xFF0F172A), Color(0xFF334155)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    )
                  : null,
              color: value ? null : theme.scaffoldBackgroundColor,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: value ? activeBg : theme.dividerColor,
                width: 1,
              ),
            ),
            child: Icon(
              icon,
              color: value
                  ? Colors.white
                  : (isDark ? AppColors.sapphireBright : const Color(0xFF0F172A)),
              size: 22,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        title,
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 14.5,
                          color: onSurface,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        color: value
                            ? activeBg
                            : theme.scaffoldBackgroundColor,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: value ? activeBg : theme.dividerColor,
                        ),
                      ),
                      child: Text(
                        value ? 'ACTIVE' : 'OFF',
                        style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          color: value ? Colors.white : muted,
                          letterSpacing: 0.4,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 12,
                    color: muted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          MncSwitch(
            value: value,
            onChanged: onChanged,
            activeColor: activeBg,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final onSurface = theme.colorScheme.onSurface;
    final muted = onSurface.withValues(alpha: 0.65);
    final accent = isDark ? AppColors.sapphireBright : primaryRed;
    final btnBg = isDark ? AppColors.sapphire : primaryRed;
    final anyReminderActive = _invoiceReminders ||
        _paymentReminders ||
        _overdueReminders ||
        _gstr1Reminders ||
        _gstr3bReminders;

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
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
          ? Center(
              child: CircularProgressIndicator(color: accent),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                // Top Schedule Status Banner
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: theme.cardColor,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: theme.dividerColor),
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
                              ? (isDark
                                  ? AppColors.emerald.withValues(alpha: 0.18)
                                  : Colors.green.shade50)
                              : theme.scaffoldBackgroundColor,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Icon(
                          anyReminderActive
                              ? Icons.alarm_on_rounded
                              : Icons.alarm_off_rounded,
                          color: anyReminderActive
                              ? (isDark
                                  ? AppColors.emeraldBright
                                  : Colors.green.shade700)
                              : muted,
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
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                                color: onSurface,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              anyReminderActive
                                  ? 'Fires daily at ${_reminderTime.format(context)}'
                                  : 'Turn on invoice or payment alerts below',
                              style: TextStyle(
                                fontSize: 12,
                                color: muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      OutlinedButton(
                        onPressed: _selectReminderTime,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: accent,
                          side: BorderSide(color: accent),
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
                  color: theme.cardColor,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: BorderSide(color: theme.dividerColor),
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
                  color: theme.cardColor,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: BorderSide(color: theme.dividerColor),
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
                  color: theme.cardColor,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: BorderSide(color: theme.dividerColor),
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
                  color: theme.cardColor,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: BorderSide(color: theme.dividerColor),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.notifications_active_outlined,
                              color: accent,
                              size: 24,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'Test Notification Alerts',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 15,
                                  color: onSurface,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Send an immediate preview notification with your current pending invoice & collection figures.',
                          style: TextStyle(
                            color: muted,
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
                              backgroundColor: btnBg,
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
