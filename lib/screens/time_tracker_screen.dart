import 'dart:async';

import 'package:flutter/material.dart';

import '../database/database_helper.dart';
import '../services/firestore_sync_service.dart';
import '../theme/app_theme.dart';
import '../utils/app_strings.dart';
import 'invoice_details_screen.dart';

class TimeTrackerScreen extends StatefulWidget {
  final int? initialCustomerId;

  const TimeTrackerScreen({super.key, this.initialCustomerId});

  @override
  State<TimeTrackerScreen> createState() => _TimeTrackerScreenState();
}

class _TimeTrackerScreenState extends State<TimeTrackerScreen> {
  bool _isLoading = true;
  bool? _billedFilter = false; // false=Unbilled, true=Billed, null=All
  List<Map<String, dynamic>> _logs = [];
  List<Map<String, dynamic>> _customers = [];
  final Set<int> _selectedIds = <int>{};

  // Live Stopwatch state
  int? _timerCustId;
  final TextEditingController _timerTaskCtrl =
      TextEditingController(text: 'Audit & Consultation');
  final TextEditingController _timerRateCtrl =
      TextEditingController(text: '1000');
  Timer? _ticker;
  DateTime? _startedAt;
  int _accumulatedSeconds = 0;
  int _elapsedSeconds = 0;
  bool _running = false;

  int get _currentElapsedSeconds {
    if (_running && _startedAt != null) {
      return _accumulatedSeconds +
          DateTime.now().difference(_startedAt!).inSeconds;
    }
    return _accumulatedSeconds;
  }

  @override
  void initState() {
    super.initState();
    _loadData();
    FirestoreSyncService.instance.syncEventNotifier.addListener(_onRemoteSync);
  }

  void _onRemoteSync() {
    if (mounted) _loadData();
  }

  @override
  void dispose() {
    FirestoreSyncService.instance.syncEventNotifier
        .removeListener(_onRemoteSync);
    _ticker?.cancel();
    _timerTaskCtrl.dispose();
    _timerRateCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    if (mounted) setState(() => _isLoading = true);
    try {
      final db = DatabaseHelper.instance;
      final res = await Future.wait([
        db.getTimeLogs(
          customerId: widget.initialCustomerId,
          isBilled: _billedFilter,
        ),
        db.getCustomers(),
      ]);
      if (!mounted) return;
      setState(() {
        _logs = res[0];
        _customers = res[1];
        if (_timerCustId != null &&
            !_customers.any((c) => (c['id'] as num?)?.toInt() == _timerCustId)) {
          _timerCustId = null;
        }
        _timerCustId ??= widget.initialCustomerId != null &&
                _customers.any(
                    (c) => (c['id'] as num?)?.toInt() == widget.initialCustomerId)
            ? widget.initialCustomerId
            : (_customers.isNotEmpty ? (_customers.first['id'] as num).toInt() : null);
        _selectedIds.removeWhere((id) => !_logs.any((l) => l['id'] == id));
        _isLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _toggleTimer() {
    if (_running) {
      _ticker?.cancel();
      final total = _currentElapsedSeconds;
      setState(() {
        _accumulatedSeconds = total;
        _elapsedSeconds = total;
        _startedAt = null;
        _running = false;
      });
    } else {
      _startedAt = DateTime.now();
      _ticker?.cancel();
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() => _elapsedSeconds = _currentElapsedSeconds);
      });
      setState(() {
        _elapsedSeconds = _accumulatedSeconds;
        _running = true;
      });
    }
  }

  Future<void> _stopAndSaveTimer() async {
    _ticker?.cancel();
    final elapsed = _currentElapsedSeconds;
    setState(() {
      _running = false;
      _startedAt = null;
      _accumulatedSeconds = 0;
      _elapsedSeconds = 0;
    });
    final cid = _timerCustId;
    if (cid == null || cid <= 0) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Please select a client first before saving timer.'),
            backgroundColor: AppColors.amber,
          ),
        );
      }
      return;
    }
    final mins = (elapsed / 60).ceil().clamp(1, 1440);
    final rate = double.tryParse(_timerRateCtrl.text.trim()) ?? 0.0;
    await DatabaseHelper.instance.saveTimeLog({
      'customer_id': cid,
      'task_title': _timerTaskCtrl.text.trim().isNotEmpty
          ? _timerTaskCtrl.text.trim()
          : 'Consultation',
      'work_date': DateTime.now().toIso8601String().split('T').first,
      'duration_minutes': mins,
      'hourly_rate': rate,
      'is_billed': 0,
    });
    FirestoreSyncService.instance.triggerBackgroundSync();
    await _loadData();
  }

  Future<void> _openManualLogDialog() async {
    if (_customers.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please add a client first.')),
      );
      return;
    }
    int custId = _timerCustId ?? (_customers.first['id'] as num).toInt();
    if (!_customers.any((c) => (c['id'] as num?)?.toInt() == custId)) {
      custId = (_customers.first['id'] as num).toInt();
    }
    final taskCtrl = TextEditingController();
    final minsCtrl = TextEditingController(text: '60');
    final rateCtrl = TextEditingController(text: '1000');

    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDlg) => AlertDialog(
            title: const Text('Log Billable Work Hours'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<int>(
                  initialValue: custId,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Client *'),
                  items: _customers.map((c) {
                    final cid = (c['id'] as num).toInt();
                    final label = (c['business_name']?.toString().trim().isNotEmpty == true
                            ? c['business_name']
                            : c['name'])
                        .toString();
                    return DropdownMenuItem(
                      value: cid,
                      child: Text(label, overflow: TextOverflow.ellipsis),
                    );
                  }).toList(),
                  onChanged: (v) {
                    if (v != null) setDlg(() => custId = v);
                  },
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: taskCtrl,
                  decoration: const InputDecoration(labelText: 'Work / Task Description *'),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: minsCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'Minutes'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: rateCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'Hourly Rate (₹)'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: () {
                  if (taskCtrl.text.trim().isEmpty) return;
                  Navigator.pop(ctx, true);
                },
                child: const Text('Save Time Log'),
              ),
            ],
          ),
        ),
      );
      if (ok == true) {
        await DatabaseHelper.instance.saveTimeLog({
          'customer_id': custId,
          'task_title': taskCtrl.text.trim(),
          'work_date': DateTime.now().toIso8601String().split('T').first,
          'duration_minutes': int.tryParse(minsCtrl.text.trim()) ?? 60,
          'hourly_rate': double.tryParse(rateCtrl.text.trim()) ?? 0.0,
          'is_billed': 0,
        });
        FirestoreSyncService.instance.triggerBackgroundSync();
        await _loadData();
      }
    } finally {
      Future.delayed(const Duration(milliseconds: 350), () {
        taskCtrl.dispose();
        minsCtrl.dispose();
        rateCtrl.dispose();
      });
    }
  }

  Future<void> _convertSelectedToInvoice() async {
    if (_selectedIds.isEmpty) return;
    final selectedRows =
        _logs.where((l) => _selectedIds.contains(l['id'])).toList();
    final custIds =
        selectedRows.map((l) => (l['customer_id'] as num).toInt()).toSet();
    if (custIds.length != 1) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Select time logs belonging to ONE client to invoice together.'),
          backgroundColor: AppColors.amber,
        ),
      );
      return;
    }
    final cid = custIds.first;
    final invId = await DatabaseHelper.instance.convertUnbilledTimeLogsToInvoice(
      customerId: cid,
      timeLogIds: _selectedIds.toList(),
    );
    FirestoreSyncService.instance.triggerBackgroundSync();
    _selectedIds.clear();
    await _loadData();

    final allInvs = await DatabaseHelper.instance.getInvoices();
    final created = allInvs.where((i) => i['id'] == invId).toList();
    if (!mounted) return;
    if (created.isNotEmpty) {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => InvoiceDetailsScreen(invoice: created.first),
        ),
      );
    }
  }

  String _fmtTimer(int totalSec) {
    final h = (totalSec ~/ 3600).toString().padLeft(2, '0');
    final m = ((totalSec % 3600) ~/ 60).toString().padLeft(2, '0');
    final s = (totalSec % 60).toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final totalBillable = _logs.fold<double>(
      0.0,
      (s, l) => s + ((l['billable_amount'] as num?)?.toDouble() ?? 0.0),
    );
    final validTimerCustId = _customers.any(
            (c) => (c['id'] as num?)?.toInt() == _timerCustId)
        ? _timerCustId
        : null;

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: AppColors.obsidian,
        foregroundColor: Colors.white,
        title: Text(
          AppStrings.t('Time-Tracker & Billing', 'நேரப் பதிவு & பில்லிங்'),
        ),
        actions: [
          if (_selectedIds.isNotEmpty)
            TextButton.icon(
              onPressed: _convertSelectedToInvoice,
              icon: const Icon(Icons.receipt_long_rounded, color: AppColors.emeraldBright),
              label: Text(
                'Invoice (${_selectedIds.length})',
                style: const TextStyle(color: AppColors.emeraldBright, fontWeight: FontWeight.w800),
              ),
            ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: isDark ? AppColors.sapphireBright : AppColors.obsidian,
        foregroundColor: Colors.white,
        onPressed: _openManualLogDialog,
        icon: const Icon(Icons.add_rounded),
        label: const Text('Manual Log'),
      ),
      body: Column(
        children: [
          Card(
            color: AppColors.obsidian,
            margin: const EdgeInsets.all(12),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(
                color: isDark ? const Color(0xFF334155) : Colors.transparent,
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        _fmtTimer(_elapsedSeconds),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 24,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      Row(
                        children: [
                          ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: _running ? AppColors.amber : AppColors.emerald,
                              foregroundColor: Colors.white,
                            ),
                            onPressed: _toggleTimer,
                            icon: Icon(_running ? Icons.pause_rounded : Icons.play_arrow_rounded),
                            label: Text(_running ? 'Pause' : 'Start'),
                          ),
                          if (_elapsedSeconds > 0) ...[
                            const SizedBox(width: 6),
                            OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: Colors.white,
                                side: const BorderSide(color: Colors.white54),
                              ),
                              onPressed: _stopAndSaveTimer,
                              child: const Text('Save'),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                  if (_customers.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    DropdownButtonFormField<int?>(
                      initialValue: validTimerCustId,
                      isExpanded: true,
                      dropdownColor: const Color(0xFF1E293B),
                      style: const TextStyle(color: Colors.white, fontSize: 12.5),
                      iconEnabledColor: Colors.white70,
                      decoration: const InputDecoration(
                        filled: false,
                        isDense: true,
                        labelText: 'Client',
                        labelStyle: TextStyle(color: Colors.white70),
                        enabledBorder: UnderlineInputBorder(
                          borderSide: BorderSide(color: Colors.white24),
                        ),
                      ),
                      items: _customers.map((c) {
                        final cid = (c['id'] as num?)?.toInt();
                        final label =
                            (c['business_name']?.toString().trim().isNotEmpty == true
                                    ? c['business_name']
                                    : c['name'])
                                .toString();
                        return DropdownMenuItem<int?>(
                          value: cid,
                          child: Text(
                            label,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white),
                          ),
                        );
                      }).toList(),
                      onChanged: (v) => setState(() => _timerCustId = v),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        flex: 2,
                        child: TextField(
                          controller: _timerTaskCtrl,
                          style: const TextStyle(color: Colors.white, fontSize: 12.5),
                          decoration: const InputDecoration(
                            filled: false,
                            labelText: 'Active Task',
                            labelStyle: TextStyle(color: Colors.white70),
                            enabledBorder: UnderlineInputBorder(
                              borderSide: BorderSide(color: Colors.white24),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: _timerRateCtrl,
                          keyboardType: TextInputType.number,
                          style: const TextStyle(color: Colors.white, fontSize: 12.5),
                          decoration: const InputDecoration(
                            filled: false,
                            labelText: '₹ / Hour',
                            labelStyle: TextStyle(color: Colors.white70),
                            enabledBorder: UnderlineInputBorder(
                              borderSide: BorderSide(color: Colors.white24),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              children: [
                ChoiceChip(
                  label: const Text('Unbilled'),
                  selected: _billedFilter == false,
                  onSelected: (_) {
                    _billedFilter = false;
                    _loadData();
                  },
                ),
                const SizedBox(width: 6),
                ChoiceChip(
                  label: const Text('Billed'),
                  selected: _billedFilter == true,
                  onSelected: (_) {
                    _billedFilter = true;
                    _loadData();
                  },
                ),
                const SizedBox(width: 6),
                ChoiceChip(
                  label: const Text('All'),
                  selected: _billedFilter == null,
                  onSelected: (_) {
                    _billedFilter = null;
                    _loadData();
                  },
                ),
                const Spacer(),
                Text(
                  '₹${totalBillable.toStringAsFixed(0)}',
                  style: const TextStyle(fontWeight: FontWeight.w900),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : _logs.isEmpty
                    ? Center(
                        child: Text(
                          'No time logs found. Start the timer or tap + Manual Log.',
                          style: TextStyle(
                            color: theme.colorScheme.onSurface
                                .withValues(alpha: 0.68),
                          ),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(14, 4, 14, 90),
                        itemCount: _logs.length,
                        itemBuilder: (_, i) {
                          final l = _logs[i];
                          final id = (l['id'] as num).toInt();
                          final mins = (l['duration_minutes'] as num?)?.toInt() ?? 0;
                          final amt = (l['billable_amount'] as num?)?.toDouble() ?? 0.0;
                          final billed = ((l['is_billed'] as num?)?.toInt() ?? 0) == 1;
                          return Card(
                            margin: const EdgeInsets.only(bottom: 8),
                            child: ListTile(
                              leading: billed
                                  ? const Icon(Icons.check_circle_rounded, color: AppColors.emerald)
                                  : Checkbox(
                                      value: _selectedIds.contains(id),
                                      onChanged: (v) {
                                        setState(() {
                                          if (v == true) {
                                            _selectedIds.add(id);
                                          } else {
                                            _selectedIds.remove(id);
                                          }
                                        });
                                      },
                                    ),
                              title: Text(
                                '${l['customer_name']} • ${l['task_title']}',
                                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                              ),
                              subtitle: Text(
                                '${l['work_date']} • $mins mins @ ₹${l['hourly_rate']}/hr'
                                '${l['invoice_number'] != null ? ' • Inv: ${l['invoice_number']}' : ''}',
                                style: const TextStyle(fontSize: 11.5),
                              ),
                              trailing: Text(
                                '₹${amt.toStringAsFixed(0)}',
                                style: const TextStyle(fontWeight: FontWeight.w900),
                              ),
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
