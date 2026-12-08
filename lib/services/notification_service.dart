import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import '../database/database_helper.dart';
import '../utils/financial_year.dart';

class NotificationService {
  NotificationService._();

  static final NotificationService instance = NotificationService._();

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  bool _isInitialized = false;
  bool _timezoneInitialized = false;

  // Notification IDs
  static const int _testNotificationId = 1001;
  static const int _invoiceReminderId = 2001;
  static const int _paymentReminderId = 2002;
  static const int _overdueReminderId = 2003;
  static const int _gstr1ReminderId = 3001;
  static const int _gstr3bReminderId = 3002;

  // MNC Brand Color
  static const Color _brandColor = Color(0xFFB91C1C);

  // ------------------------------------------------------------
  // INITIALIZATION
  // ------------------------------------------------------------

  Future<void> _initialize() async {
    if (kIsWeb || !Platform.isAndroid) return;

    if (_isInitialized) return;

    const settings = InitializationSettings(
      android: AndroidInitializationSettings('ic_notification'),
    );

    await _plugin.initialize(settings: settings);
    _isInitialized = true;
  }

  Future<void> _initializeTimezone() async {
    if (_timezoneInitialized) return;

    tz_data.initializeTimeZones();

    try {
      final timezoneInfo = await FlutterTimezone.getLocalTimezone();
      tz.setLocalLocation(tz.getLocation(timezoneInfo.identifier));
    } catch (_) {
      // Default to Asia/Kolkata (IST) for tax consultancy in India
      try {
        tz.setLocalLocation(tz.getLocation('Asia/Kolkata'));
      } catch (_) {}
    }

    _timezoneInitialized = true;
  }

  Future<bool> _requestNotificationPermission() async {
    final androidPlugin = _plugin
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();

    final bool? permissionGranted =
        await androidPlugin?.requestNotificationsPermission();

    return permissionGranted ?? true;
  }

  // ------------------------------------------------------------
  // MASTER PREFERENCE SYNC (CALLED AT APP STARTUP & PREFERENCE CHANGES)
  // ------------------------------------------------------------

  Future<bool> syncAllPreferencesFromStorage({
    bool requestPermission = false,
  }) async {
    if (kIsWeb || !Platform.isAndroid) return true;

    await _initialize();

    if (requestPermission) {
      final granted = await _requestNotificationPermission();
      if (!granted) return false;
    }

    final prefs = await SharedPreferences.getInstance();

    final invoiceEnabled =
        prefs.getBool('notification_invoice_reminders') ?? true;
    final paymentEnabled =
        prefs.getBool('notification_payment_reminders') ?? true;
    final overdueEnabled =
        prefs.getBool('notification_overdue_reminders') ?? true;
    final gstr1Enabled =
        prefs.getBool('notification_gstr1_reminders') ?? true;
    final gstr3bEnabled =
        prefs.getBool('notification_gstr3b_reminders') ?? true;
    final soundEnabled =
        prefs.getBool('notification_sound_enabled') ?? true;
    final vibrationEnabled =
        prefs.getBool('notification_vibration_enabled') ?? true;

    final hour = prefs.getInt('notification_reminder_hour') ?? 10;
    final minute = prefs.getInt('notification_reminder_minute') ?? 0;

    return await scheduleAllReminders(
      invoiceEnabled: invoiceEnabled,
      paymentEnabled: paymentEnabled,
      overdueEnabled: overdueEnabled,
      gstr1Enabled: gstr1Enabled,
      gstr3bEnabled: gstr3bEnabled,
      soundEnabled: soundEnabled,
      vibrationEnabled: vibrationEnabled,
      hour: hour,
      minute: minute,
      requestPermission: requestPermission,
    );
  }

  // ------------------------------------------------------------
  // TEST NOTIFICATION
  // ------------------------------------------------------------

  Future<bool> showTestNotification({
    bool sound = true,
    bool vibration = true,
  }) async {
    if (kIsWeb || !Platform.isAndroid) return false;
    await _initialize();

    final permissionGranted = await _requestNotificationPermission();
    if (!permissionGranted) return false;

    String testBody = 'Notification alerts are active and running properly.';
    try {
      final invoices = await DatabaseHelper.instance.getInvoices();
      int pendingCount = 0;
      double pendingAmount = 0.0;
      final now = DateTime.now();
      final todayDate = DateTime(now.year, now.month, now.day);

      int overdueCount = 0;
      for (final invoice in invoices) {
        final docType =
            (invoice['doc_type'] ?? 'INVOICE').toString().trim().toUpperCase();
        if (docType.isNotEmpty && docType != 'INVOICE') continue;
        final status =
            (invoice['payment_status'] ?? '').toString().trim().toUpperCase();
        if (status == 'PENDING' || status == 'PARTIAL') {
          pendingCount++;
          final total = (invoice['total'] as num?)?.toDouble() ?? 0.0;
          final paid = (invoice['paid_amount'] as num?)?.toDouble() ?? 0.0;
          pendingAmount += (total - paid).clamp(0.0, double.infinity);

          final dueDateStr = (invoice['due_date'] ?? '').toString().trim();
          if (dueDateStr.isNotEmpty) {
            final due = FinancialYear.parseDate(dueDateStr);
            if (due != null) {
              final dueDay = DateTime(due.year, due.month, due.day);
              if (dueDay.isBefore(todayDate)) overdueCount++;
            }
          }
        }
      }

      final outstanding =
          await DatabaseHelper.instance.getTotalOutstandingAmount();

      testBody =
          'Active Alerts • Pending: $pendingCount (₹${pendingAmount.toStringAsFixed(0)}) • Overdue: $overdueCount • Outstanding: ₹${outstanding.toStringAsFixed(0)}';
    } catch (_) {}

    final androidDetails = AndroidNotificationDetails(
      'pstc_test_notifications',
      'Test & Preview Alerts',
      channelDescription: 'Preview and testing of tax consultancy alerts',
      importance: Importance.max,
      priority: Priority.high,
      playSound: sound,
      enableVibration: vibration,
      color: _brandColor,
    );

    await _plugin.show(
      id: _testNotificationId,
      title: 'PS Tax Consultancy',
      body: testBody,
      notificationDetails: NotificationDetails(android: androidDetails),
    );

    return true;
  }

  // ------------------------------------------------------------
  // REMINDER MESSAGES BUILDERS
  // ------------------------------------------------------------

  Future<String> _getInvoiceReminderMessage() async {
    try {
      final invoices = await DatabaseHelper.instance.getInvoices();
      var pendingCount = 0;
      double pendingTotal = 0.0;

      for (final invoice in invoices) {
        final docType =
            (invoice['doc_type'] ?? 'INVOICE').toString().trim().toUpperCase();
        if (docType.isNotEmpty && docType != 'INVOICE') continue;
        final status =
            (invoice['payment_status'] ?? '').toString().trim().toUpperCase();
        if (status == 'PENDING' || status == 'PARTIAL') {
          pendingCount++;
          final total = (invoice['total'] as num?)?.toDouble() ?? 0.0;
          final paid = (invoice['paid_amount'] as num?)?.toDouble() ?? 0.0;
          pendingTotal += (total - paid).clamp(0.0, double.infinity);
        }
      }

      if (pendingCount == 0) {
        return 'All invoices are up-to-date and cleared.';
      }

      return 'You have $pendingCount pending invoice(s) totaling ₹${pendingTotal.toStringAsFixed(2)}. Tap to review.';
    } catch (_) {
      return 'Please review pending invoices in your account register.';
    }
  }

  Future<String> _getPaymentReminderMessage() async {
    try {
      final outstandingAmount =
          await DatabaseHelper.instance.getTotalOutstandingAmount();
      final amount = outstandingAmount < 0 ? 0.0 : outstandingAmount;

      if (amount == 0) {
        return 'Zero outstanding balance. All customer collections are settled!';
      }

      return 'Total outstanding collections: ₹${amount.toStringAsFixed(2)}. Tap to review client balances.';
    } catch (_) {
      return 'Please review pending customer payment collections.';
    }
  }

  Future<String> _getOverdueReminderMessage() async {
    try {
      final invoices = await DatabaseHelper.instance.getInvoices();
      int overdueCount = 0;
      double overdueTotal = 0.0;
      final now = DateTime.now();
      final todayDate = DateTime(now.year, now.month, now.day);

      for (final invoice in invoices) {
        final docType =
            (invoice['doc_type'] ?? 'INVOICE').toString().trim().toUpperCase();
        if (docType.isNotEmpty && docType != 'INVOICE') continue;
        final status =
            (invoice['payment_status'] ?? '').toString().trim().toUpperCase();
        final total = (invoice['total'] as num?)?.toDouble() ?? 0.0;
        final paid = (invoice['paid_amount'] as num?)?.toDouble() ?? 0.0;
        final remaining = total - paid;
        if (status != 'PAID' && remaining > 0.01) {
          final dueDateStr = (invoice['due_date'] ?? '').toString().trim();
          if (dueDateStr.isNotEmpty) {
            final dueDate = FinancialYear.parseDate(dueDateStr);
            if (dueDate != null) {
              final dueDay = DateTime(dueDate.year, dueDate.month, dueDate.day);
              if (dueDay.isBefore(todayDate)) {
                overdueCount++;
                overdueTotal += remaining;
              }
            }
          }
        }
      }

      if (overdueCount == 0) {
        return 'No overdue invoices. All client credit accounts are within terms.';
      }

      return 'Urgent: $overdueCount invoice(s) totaling ₹${overdueTotal.toStringAsFixed(2)} are past due date! Tap to follow up.';
    } catch (_) {
      return 'Please check overdue invoice follow-ups.';
    }
  }

  // ------------------------------------------------------------
  // SCHEDULE ALL REMINDERS
  // ------------------------------------------------------------

  Future<bool> scheduleAllReminders({
    required bool invoiceEnabled,
    required bool paymentEnabled,
    required bool overdueEnabled,
    required bool gstr1Enabled,
    required bool gstr3bEnabled,
    bool soundEnabled = true,
    bool vibrationEnabled = true,
    int hour = 10,
    int minute = 0,
    bool requestPermission = true,
  }) async {
    if (kIsWeb || !Platform.isAndroid) return false;
    await _initialize();

    if (requestPermission) {
      final permissionGranted = await _requestNotificationPermission();
      if (!permissionGranted) return false;
    }

    await _initializeTimezone();

    final now = tz.TZDateTime.now(tz.local);

    var scheduledDailyTime = tz.TZDateTime(
      tz.local,
      now.year,
      now.month,
      now.day,
      hour,
      minute,
    );

    if (!scheduledDailyTime.isAfter(now)) {
      scheduledDailyTime = scheduledDailyTime.add(const Duration(days: 1));
    }

    // 1. INVOICE REMINDER
    if (invoiceEnabled) {
      final message = await _getInvoiceReminderMessage();
      final details = NotificationDetails(
        android: AndroidNotificationDetails(
          'pstc_invoice_reminders',
          'Daily Invoice Reminders',
          channelDescription: 'Daily alerts to review pending and draft invoices',
          importance: Importance.high,
          priority: Priority.high,
          playSound: soundEnabled,
          enableVibration: vibrationEnabled,
          color: _brandColor,
        ),
      );

      await _plugin.zonedSchedule(
        id: _invoiceReminderId,
        title: 'PS Tax Consultancy - Invoice Register',
        body: message,
        scheduledDate: scheduledDailyTime,
        notificationDetails: details,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        matchDateTimeComponents: DateTimeComponents.time,
      );
    } else {
      await _plugin.cancel(id: _invoiceReminderId);
    }

    // 2. PAYMENT COLLECTION REMINDER
    if (paymentEnabled) {
      final message = await _getPaymentReminderMessage();
      final details = NotificationDetails(
        android: AndroidNotificationDetails(
          'pstc_payment_reminders',
          'Daily Payment Reminders',
          channelDescription: 'Daily alerts to review outstanding customer payments',
          importance: Importance.high,
          priority: Priority.high,
          playSound: soundEnabled,
          enableVibration: vibrationEnabled,
          color: _brandColor,
        ),
      );

      // Offset by 2 minutes so multiple reminders don't chime at the exact same second
      final paymentTime = scheduledDailyTime.add(const Duration(minutes: 2));

      await _plugin.zonedSchedule(
        id: _paymentReminderId,
        title: 'PS Tax Consultancy - Receivables Due',
        body: message,
        scheduledDate: paymentTime,
        notificationDetails: details,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        matchDateTimeComponents: DateTimeComponents.time,
      );
    } else {
      await _plugin.cancel(id: _paymentReminderId);
    }

    // 3. OVERDUE INVOICE ALERT
    if (overdueEnabled) {
      final message = await _getOverdueReminderMessage();
      final details = NotificationDetails(
        android: AndroidNotificationDetails(
          'pstc_overdue_reminders',
          'Overdue Invoice Alerts',
          channelDescription: 'Specific alerts when invoices exceed credit due dates',
          importance: Importance.high,
          priority: Priority.high,
          playSound: soundEnabled,
          enableVibration: vibrationEnabled,
          color: _brandColor,
        ),
      );

      final overdueTime = scheduledDailyTime.add(const Duration(minutes: 4));

      await _plugin.zonedSchedule(
        id: _overdueReminderId,
        title: 'PS Tax Consultancy - Overdue Notice',
        body: message,
        scheduledDate: overdueTime,
        notificationDetails: details,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        matchDateTimeComponents: DateTimeComponents.time,
      );
    } else {
      await _plugin.cancel(id: _overdueReminderId);
    }

    // 4. GSTR-1 COMPLIANCE FILING REMINDER (Fires on 10th of every month)
    if (gstr1Enabled) {
      var gstr1Date = tz.TZDateTime(
        tz.local,
        now.year,
        now.month,
        10,
        hour,
        minute,
      );

      if (!gstr1Date.isAfter(now)) {
        final nextMonth = now.month == 12 ? 1 : now.month + 1;
        final nextYear = now.month == 12 ? now.year + 1 : now.year;
        gstr1Date = tz.TZDateTime(tz.local, nextYear, nextMonth, 10, hour, minute);
      }

      final details = NotificationDetails(
        android: AndroidNotificationDetails(
          'pstc_gstr1_reminders',
          'GSTR-1 Tax Return Reminder',
          channelDescription: 'Monthly 10th / 11th outward supply return filing alerts',
          importance: Importance.high,
          priority: Priority.high,
          playSound: soundEnabled,
          enableVibration: vibrationEnabled,
          color: _brandColor,
        ),
      );

      await _plugin.zonedSchedule(
        id: _gstr1ReminderId,
        title: 'GST Compliance - GSTR-1 Due Soon',
        body: 'Reminder: GSTR-1 return filing deadline is approaching (11th). Please verify outward supplies in Tax Reports.',
        scheduledDate: gstr1Date,
        notificationDetails: details,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        matchDateTimeComponents: DateTimeComponents.dayOfMonthAndTime,
      );
    } else {
      await _plugin.cancel(id: _gstr1ReminderId);
    }

    // 5. GSTR-3B COMPLIANCE FILING REMINDER (Fires on 19th of every month)
    if (gstr3bEnabled) {
      var gstr3bDate = tz.TZDateTime(
        tz.local,
        now.year,
        now.month,
        19,
        hour,
        minute,
      );

      if (!gstr3bDate.isAfter(now)) {
        final nextMonth = now.month == 12 ? 1 : now.month + 1;
        final nextYear = now.month == 12 ? now.year + 1 : now.year;
        gstr3bDate = tz.TZDateTime(tz.local, nextYear, nextMonth, 19, hour, minute);
      }

      final details = NotificationDetails(
        android: AndroidNotificationDetails(
          'pstc_gstr3b_reminders',
          'GSTR-3B Tax Return Reminder',
          channelDescription: 'Monthly 19th / 20th summary tax payment & return alerts',
          importance: Importance.high,
          priority: Priority.high,
          playSound: soundEnabled,
          enableVibration: vibrationEnabled,
          color: _brandColor,
        ),
      );

      await _plugin.zonedSchedule(
        id: _gstr3bReminderId,
        title: 'GST Compliance - GSTR-3B Payment Due',
        body: 'Reminder: GSTR-3B monthly tax summary & payment deadline is on the 20th. Ensure all tax dues and ITC reconciliation are finalized.',
        scheduledDate: gstr3bDate,
        notificationDetails: details,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        matchDateTimeComponents: DateTimeComponents.dayOfMonthAndTime,
      );
    } else {
      await _plugin.cancel(id: _gstr3bReminderId);
    }

    return true;
  }

  // Backward compatibility alias
  Future<bool> scheduleDailyReminders({
    required bool invoiceEnabled,
    required bool paymentEnabled,
    int hour = 10,
    int minute = 0,
    bool requestPermission = true,
  }) async {
    return await scheduleAllReminders(
      invoiceEnabled: invoiceEnabled,
      paymentEnabled: paymentEnabled,
      overdueEnabled: true,
      gstr1Enabled: true,
      gstr3bEnabled: true,
      hour: hour,
      minute: minute,
      requestPermission: requestPermission,
    );
  }
}
