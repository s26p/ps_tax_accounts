import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../database/database_helper.dart';
import '../services/firestore_sync_service.dart';
import '../services/payment_reminder_service.dart';
import '../theme/app_theme.dart';
import '../utils/app_strings.dart';

class WhatsappTemplatesScreen extends StatefulWidget {
  const WhatsappTemplatesScreen({super.key});

  @override
  State<WhatsappTemplatesScreen> createState() =>
      _WhatsappTemplatesScreenState();
}

class _WhatsappTemplatesScreenState extends State<WhatsappTemplatesScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  bool _isLoading = true;
  String _cohort = 'REGULAR_MONTHLY';
  int? _selectedTplId;
  List<Map<String, dynamic>> _templates = [];
  List<Map<String, dynamic>> _cohortClients = [];
  final Set<int> _sentClientIds = <int>{};
  String _firmName = 'PS Tax Consultancy';

  static const _cohorts = <(String, String)>[
    ('REGULAR_MONTHLY', 'Regular Monthly GST'),
    ('QRMP_QUARTERLY', 'QRMP Quarterly'),
    ('COMPOSITION_CMP08', 'Composition CMP-08'),
    ('PENDING_ITR', 'Pending ITR Clients'),
    ('EXPIRING_LICENSES', 'Expiring Licenses / DSC'),
    ('ALL', 'All Clients'),
  ];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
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
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    if (mounted) setState(() => _isLoading = true);
    try {
      final prefs = await SharedPreferences.getInstance();
      final firm = (prefs.getString('business_name') ?? '').trim();
      final tpls = await DatabaseHelper.instance.getWhatsappTemplates();
      final clients =
          await DatabaseHelper.instance.getBroadcastClientsForCohort(_cohort);
      if (!mounted) return;
      setState(() {
        _firmName = firm.isEmpty ? 'PS Tax Consultancy' : firm;
        _templates = tpls;
        _cohortClients = clients;
        if (_selectedTplId == null ||
            !tpls.any((t) => (t['id'] as num?)?.toInt() == _selectedTplId)) {
          final matching = tpls.where((t) => t['category'] == _cohort);
          _selectedTplId = matching.isNotEmpty
              ? (matching.first['id'] as num?)?.toInt()
              : (tpls.isNotEmpty ? (tpls.first['id'] as num?)?.toInt() : null);
        }
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error loading WhatsApp templates: $e')),
      );
    }
  }

  String _personalize(String body, Map<String, dynamic> c) {
    final name = (c['name'] ?? 'Client').toString().trim();
    final biz = (c['business_name']?.toString().trim().isNotEmpty == true
            ? c['business_name']
            : name)
        .toString();
    return body
        .replaceAll('{name}', name)
        .replaceAll('{business}', biz)
        .replaceAll('{office}', _firmName);
  }

  Future<void> _openTemplateDialog([Map<String, dynamic>? existing]) async {
    final titleCtrl =
        TextEditingController(text: existing?['title']?.toString() ?? '');
    final bodyCtrl =
        TextEditingController(text: existing?['body']?.toString() ?? '');
    String cat = (existing?['category'] ?? _cohort).toString();
    String lang = (existing?['lang'] ?? 'EN').toString();

    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDlg) => AlertDialog(
            title:
                Text(existing == null ? 'New WhatsApp Template' : 'Edit Template'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: titleCtrl,
                    decoration: const InputDecoration(labelText: 'Template Title *'),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: _cohorts.any((e) => e.$1 == cat)
                              ? cat
                              : 'ALL',
                          isExpanded: true,
                          decoration: const InputDecoration(labelText: 'Category'),
                          items: _cohorts
                              .map((e) => DropdownMenuItem(
                                    value: e.$1,
                                    child: Text(e.$2, overflow: TextOverflow.ellipsis),
                                  ))
                              .toList(),
                          onChanged: (v) {
                            if (v != null) setDlg(() => cat = v);
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        width: 90,
                        child: DropdownButtonFormField<String>(
                          initialValue: lang,
                          decoration: const InputDecoration(labelText: 'Lang'),
                          items: const [
                            DropdownMenuItem(value: 'EN', child: Text('EN')),
                            DropdownMenuItem(value: 'TA', child: Text('தமிழ்')),
                          ],
                          onChanged: (v) {
                            if (v != null) setDlg(() => lang = v);
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: bodyCtrl,
                    maxLines: 5,
                    decoration: const InputDecoration(
                      labelText: 'Message Body',
                      helperText: 'Placeholders: {name}, {business}, {office}',
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: () {
                  if (titleCtrl.text.trim().isEmpty ||
                      bodyCtrl.text.trim().isEmpty) {
                    return;
                  }
                  Navigator.pop(ctx, true);
                },
                child: const Text('Save Template'),
              ),
            ],
          ),
        ),
      );
      if (ok == true) {
        await DatabaseHelper.instance.saveWhatsappTemplate({
          if (existing?['id'] != null) 'id': existing!['id'],
          'title': titleCtrl.text.trim(),
          'category': cat,
          'lang': lang,
          'body': bodyCtrl.text.trim(),
          'is_default': existing?['is_default'] ?? 0,
        });
        FirestoreSyncService.instance.triggerBackgroundSync();
        await _loadData();
      }
    } finally {
      Future.delayed(const Duration(milliseconds: 350), () {
        titleCtrl.dispose();
        bodyCtrl.dispose();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final activeTpl = _templates
        .where((t) => (t['id'] as num?)?.toInt() == _selectedTplId)
        .firstOrNull;

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: AppColors.obsidian,
        foregroundColor: Colors.white,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              AppStrings.t(
                'Bilingual WhatsApp Templates',
                'தமிழ் & ஆங்கிலம் WhatsApp டெம்ப்ளேட்கள்',
              ),
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
            ),
            const Text(
              'Category Broadcast Queue (Regular / QRMP / CMP-08 / ITR)',
              style: TextStyle(fontSize: 11, color: Colors.white70),
            ),
          ],
        ),
        bottom: TabBar(
          controller: _tabController,
          indicatorColor: Colors.white,
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white70,
          tabs: [
            Tab(text: 'Broadcast Queue (${_cohortClients.length})'),
            Tab(text: 'Templates Library (${_templates.length})'),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: isDark ? AppColors.sapphireBright : AppColors.obsidian,
        foregroundColor: Colors.white,
        onPressed: () => _openTemplateDialog(),
        icon: const Icon(Icons.add_comment_rounded),
        label: Text(AppStrings.t('New Template', 'புதிய டெம்ப்ளேட்')),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : TabBarView(
              controller: _tabController,
              children: [
                Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              initialValue: _cohort,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Client Cohort',
                                isDense: true,
                              ),
                              items: _cohorts
                                  .map((c) => DropdownMenuItem(
                                        value: c.$1,
                                        child: Text(c.$2, overflow: TextOverflow.ellipsis),
                                      ))
                                  .toList(),
                              onChanged: (v) {
                                if (v != null) {
                                  _cohort = v;
                                  _selectedTplId = null;
                                  _sentClientIds.clear();
                                  _loadData();
                                }
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: DropdownButtonFormField<int?>(
                              initialValue: _templates.any(
                                      (t) => (t['id'] as num?)?.toInt() == _selectedTplId)
                                  ? _selectedTplId
                                  : null,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Message Template',
                                isDense: true,
                              ),
                              items: _templates
                                  .map((t) => DropdownMenuItem<int?>(
                                        value: (t['id'] as num).toInt(),
                                        child: Text(
                                          '[${t['lang']}] ${t['title']}',
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ))
                                  .toList(),
                              onChanged: (v) => setState(() => _selectedTplId = v),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: _cohortClients.isEmpty
                          ? Center(
                              child: Text(
                                'No clients with phone numbers found in this cohort.',
                                style: TextStyle(color: Theme.of(context).hintColor),
                              ),
                            )
                          : ListView.builder(
                              padding: const EdgeInsets.fromLTRB(12, 6, 12, 90),
                              itemCount: _cohortClients.length,
                              itemBuilder: (_, idx) {
                                final c = _cohortClients[idx];
                                final cid = (c['id'] as num).toInt();
                                final done = _sentClientIds.contains(cid);
                                final body = activeTpl != null
                                    ? _personalize(
                                        (activeTpl['body'] ?? '').toString(),
                                        c,
                                      )
                                    : '';
                                final name = (c['business_name']?.toString().trim().isNotEmpty == true
                                        ? c['business_name']
                                        : c['name'])
                                    .toString();
                                return Card(
                                  margin: const EdgeInsets.only(bottom: 8),
                                  child: ListTile(
                                    title: Text(name,
                                        style: const TextStyle(fontWeight: FontWeight.w700)),
                                    subtitle: Text(
                                      '${c['mobile']} • ${c['gst_scheme'] ?? 'REGULAR_MONTHLY'}\n$body',
                                      maxLines: 3,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 11.5),
                                    ),
                                    trailing: ElevatedButton.icon(
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: done
                                            ? AppColors.emerald
                                            : const Color(0xFF16A34A),
                                        foregroundColor: Colors.white,
                                      ),
                                      onPressed: body.isEmpty
                                          ? null
                                          : () async {
                                              final sent =
                                                  await PaymentReminderService
                                                      .sendWhatsApp(
                                                rawPhone:
                                                    (c['mobile'] ?? '').toString(),
                                                message: body,
                                              );
                                              if (!context.mounted) return;
                                              if (sent) {
                                                setState(() =>
                                                    _sentClientIds.add(cid));
                                              } else {
                                                ScaffoldMessenger.of(context)
                                                    .showSnackBar(
                                                  const SnackBar(
                                                    content: Text(
                                                      'Could not open WhatsApp on this device.',
                                                    ),
                                                  ),
                                                );
                                              }
                                            },
                                      icon: Icon(
                                        done
                                            ? Icons.check_rounded
                                            : Icons.send_rounded,
                                        size: 16,
                                      ),
                                      label: Text(done ? 'Sent' : 'Send'),
                                    ),
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                ),
                ListView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 90),
                  itemCount: _templates.length,
                  itemBuilder: (_, idx) {
                    final t = _templates[idx];
                    final id = (t['id'] as num).toInt();
                    return Card(
                      margin: const EdgeInsets.only(bottom: 10),
                      child: ListTile(
                        onTap: () => _openTemplateDialog(t),
                        title: Text(
                          '${t['title']}',
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                        subtitle: Text(
                          '[${t['category']} • ${t['lang']}]\n${t['body']}',
                          style: const TextStyle(fontSize: 12),
                        ),
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline_rounded,
                              color: AppColors.crimson),
                          onPressed: () async {
                            final canDel = await DatabaseHelper.instance
                                .canActiveStaffDelete();
                            if (!context.mounted) return;
                            if (!canDel) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('Delete permission is restricted for this Staff role.'),
                                  backgroundColor: AppColors.crimson,
                                ),
                              );
                              return;
                            }
                            final confirm = await showDialog<bool>(
                              context: context,
                              builder: (dCtx) => AlertDialog(
                                title: const Text('Delete WhatsApp Template?'),
                                content: Text('Delete "${t['title']}"?'),
                                actions: [
                                  TextButton(
                                    onPressed: () => Navigator.pop(dCtx, false),
                                    child: const Text('Cancel'),
                                  ),
                                  ElevatedButton(
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: Colors.red.shade700,
                                      foregroundColor: Colors.white,
                                    ),
                                    onPressed: () => Navigator.pop(dCtx, true),
                                    child: const Text('Delete'),
                                  ),
                                ],
                              ),
                            );
                            if (confirm != true) return;
                            await DatabaseHelper.instance
                                .deleteWhatsappTemplate(id);
                            FirestoreSyncService.instance
                                .triggerBackgroundSync();
                            _loadData();
                          },
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
    );
  }
}
