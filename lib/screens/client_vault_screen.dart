import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import '../database/database_helper.dart';
import '../services/firestore_sync_service.dart';
import '../theme/app_theme.dart';
import '../utils/app_strings.dart';
import '../utils/financial_year.dart';
import '../widgets/app_lock_gate.dart';

class ClientVaultScreen extends StatefulWidget {
  final int? initialCustomerId;
  final String? initialCustomerName;

  const ClientVaultScreen({
    super.key,
    this.initialCustomerId,
    this.initialCustomerName,
  });

  @override
  State<ClientVaultScreen> createState() => _ClientVaultScreenState();
}

class _ClientVaultScreenState extends State<ClientVaultScreen> {
  static const List<String> _categories = [
    'ALL',
    'PAN',
    'AADHAAR',
    'GST_CERT',
    'ITR_ACK',
    'GSTR_RECEIPT',
    'TDS_CHALLAN',
    'OTHER',
  ];

  static String _categoryLabel(String cat) {
    return switch (cat) {
      'PAN' => 'PAN Card',
      'AADHAAR' => 'Aadhaar',
      'GST_CERT' => 'GST Cert',
      'ITR_ACK' => 'ITR Ack',
      'GSTR_RECEIPT' => 'GSTR Receipt',
      'TDS_CHALLAN' => 'TDS Challan',
      'OTHER' => 'Other Doc',
      _ => 'All Docs',
    };
  }

  final TextEditingController _searchCtrl = TextEditingController();
  bool _isLoading = true;
  String _selectedFy = FinancialYear.allTime;
  String _selectedCategory = 'ALL';
  int? _customerFilterId;

  List<Map<String, dynamic>> _docs = [];
  List<Map<String, dynamic>> _customers = [];

  @override
  void initState() {
    super.initState();
    _customerFilterId = widget.initialCustomerId;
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
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    if (mounted) setState(() => _isLoading = true);
    try {
      final db = DatabaseHelper.instance;
      final results = await Future.wait([
        db.getClientDocuments(
          customerId: _customerFilterId,
          fyLabel: _selectedFy,
          docCategory: _selectedCategory,
        ),
        db.getCustomers(),
      ]);
      if (!mounted) return;
      setState(() {
        _docs = results[0];
        _customers = results[1];
        _isLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  List<Map<String, dynamic>> get _filteredDocs {
    final q = _searchCtrl.text.trim().toLowerCase();
    if (q.isEmpty) return _docs;
    return _docs.where((d) {
      final title = (d['title'] ?? '').toString().toLowerCase();
      final cust = (d['customer_name'] ?? '').toString().toLowerCase();
      final file = (d['file_name'] ?? '').toString().toLowerCase();
      final notes = (d['notes'] ?? '').toString().toLowerCase();
      return title.contains(q) ||
          cust.contains(q) ||
          file.contains(q) ||
          notes.contains(q);
    }).toList();
  }

  Future<File?> _materializeDocFile(Map<String, dynamic> doc) async {
    if (kIsWeb) return null;
    final rawPath = (doc['file_path'] ?? '').toString().trim();
    if (rawPath.isNotEmpty) {
      final f = File(rawPath);
      if (await f.exists()) return f;
    }
    final b64 = (doc['file_data_b64'] ?? '').toString().trim();
    if (b64.isEmpty) return null;
    final bytes = base64Decode(b64);
    final dir = await getApplicationDocumentsDirectory();
    final vaultDir = Directory(p.join(dir.path, 'client_vault'));
    if (!await vaultDir.exists()) {
      await vaultDir.create(recursive: true);
    }
    final origName = (doc['file_name'] ?? 'document.bin').toString().trim();
    final safeName = origName.isEmpty
        ? 'doc_${doc['id'] ?? DateTime.now().millisecondsSinceEpoch}.bin'
        : origName.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final target = File(
      p.join(vaultDir.path, '${doc['id'] ?? 'sync'}_$safeName'),
    );
    await target.writeAsBytes(bytes, flush: true);
    return target;
  }

  bool _isImageName(String name) {
    final lower = name.toLowerCase();
    return lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.png') ||
        lower.endsWith('.webp');
  }

  Future<void> _previewOrShareDoc(
    Map<String, dynamic> doc, {
    required bool shareOnly,
  }) async {
    try {
      final file = await _materializeDocFile(doc);
      if (file == null || !await file.exists()) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              AppStrings.t(
                'File was stored locally on another device (>250 KB) or removed.',
                'இந்தக் கோப்பு மற்ற சாதனத்தில் (>250 KB) சேமிக்கப்பட்டது.',
              ),
            ),
          ),
        );
        return;
      }

      final fileName = (doc['file_name'] ?? p.basename(file.path)).toString();
      final lower = fileName.toLowerCase();
      if (!shareOnly && lower.endsWith('.pdf')) {
        final pdfBytes = await file.readAsBytes();
        await AppLockGate.runWithoutLock(
          () => Printing.layoutPdf(
            name: fileName.replaceAll(RegExp(r'[<>:/\\|?*"]'), '_'),
            onLayout: (_) async => pdfBytes,
          ),
        );
        return;
      }
      if (!shareOnly && _isImageName(fileName) && mounted) {
        await showDialog<void>(
          context: context,
          builder: (ctx) => Dialog(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AppBar(
                  title: Text(
                    (doc['title'] ?? fileName).toString(),
                    overflow: TextOverflow.ellipsis,
                  ),
                  automaticallyImplyLeading: false,
                  actions: [
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
                Flexible(
                  child: InteractiveViewer(
                    child: Image.file(file, fit: BoxFit.contain),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(10),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton.icon(
                        onPressed: () {
                          Navigator.pop(ctx);
                          _saveAsCopy(file, fileName);
                        },
                        icon: const Icon(Icons.save_alt_rounded),
                        label: const Text('Save Copy'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
        return;
      }

      if (!kIsWeb && Platform.isWindows && !shareOnly) {
        await _saveAsCopy(file, fileName);
        return;
      }

      try {
        final res = await AppLockGate.runWithoutLock(
          () => SharePlus.instance.share(
            ShareParams(
              files: [XFile(file.path)],
              text: '${doc['customer_name'] ?? 'Client'} — ${doc['title'] ?? fileName}',
              subject: (doc['title'] ?? fileName).toString(),
            ),
          ),
        );
        if (res.status == ShareResultStatus.unavailable) {
          await _saveAsCopy(file, fileName);
        }
      } on UnimplementedError {
        await _saveAsCopy(file, fileName);
      } on MissingPluginException {
        await _saveAsCopy(file, fileName);
      } on PlatformException {
        await _saveAsCopy(file, fileName);
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Unable to open document: $e')),
      );
    }
  }

  Future<void> _saveAsCopy(File file, String fileName) async {
    final safeName = fileName.replaceAll(RegExp(r'[<>:/\\|?*"]'), '_');
    final bytes = await file.readAsBytes();
    final ext = p.extension(safeName).replaceAll('.', '');
    final saved = await AppLockGate.runWithoutLock(
      () => FilePicker.saveFile(
        dialogTitle: 'Save Document Copy',
        fileName: safeName,
        type: ext.isNotEmpty ? FileType.custom : FileType.any,
        allowedExtensions: ext.isNotEmpty ? [ext] : null,
        bytes: bytes,
      ),
    );
    if (saved != null && !kIsWeb && (saved.scheme == 'file' || saved.scheme.isEmpty)) {
      await File(saved.toFilePath()).writeAsBytes(bytes, flush: true);
    }
    if (saved != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Saved: $safeName'),
          backgroundColor: AppColors.emerald,
        ),
      );
    }
  }

  Future<void> _deleteDoc(Map<String, dynamic> doc) async {
    final allowed = await DatabaseHelper.instance.canActiveStaffDelete();
    if (!allowed) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Delete permission is disabled for this Staff role.'),
          backgroundColor: AppColors.crimson,
        ),
      );
      return;
    }
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove Document?'),
        content: Text('Delete "${doc['title']}" from client vault?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.crimson),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final id = (doc['id'] as num?)?.toInt();
    if (id == null) return;
    await DatabaseHelper.instance.deleteClientDocument(id);
    final rawPath = (doc['file_path'] ?? '').toString().trim();
    if (rawPath.isNotEmpty) {
      try {
        final f = File(rawPath);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
    _loadData();
  }

  Future<void> _openAddDocumentDialog() async {
    if (_customers.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please add a client first.')),
      );
      return;
    }
    int selectedCustId = _customerFilterId ??
        ((_customers.first['id'] as num?)?.toInt() ?? 0);
    String fy = FinancialYear.current;
    String category = 'ITR_ACK';
    final titleCtrl = TextEditingController();
    final notesCtrl = TextEditingController();
    String pickedName = '';
    String savedVaultPath = '';
    int fileSize = 0;
    String? b64Data;
    String mimeType = 'application/octet-stream';

    final fyChoices = FinancialYear.options
        .where((e) => e != FinancialYear.allTime)
        .toList();
    if (!fyChoices.contains(fy)) fy = fyChoices.first;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          return AlertDialog(
            title: Text(
              AppStrings.t('Add Client Document', 'கிளையன்ட் ஆவணம் சேர்க்க'),
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<int>(
                    initialValue: _customers.any((c) => c['id'] == selectedCustId)
                        ? selectedCustId
                        : null,
                    decoration: const InputDecoration(
                      labelText: 'Client',
                      border: OutlineInputBorder(),
                    ),
                    items: _customers.map((c) {
                      final cid = (c['id'] as num).toInt();
                      final b = (c['business_name'] ?? '').toString().trim();
                      final n = (c['name'] ?? 'Client').toString().trim();
                      return DropdownMenuItem(
                        value: cid,
                        child: Text(
                          b.isNotEmpty ? b : n,
                          overflow: TextOverflow.ellipsis,
                        ),
                      );
                    }).toList(),
                    onChanged: (v) {
                      if (v != null) setModalState(() => selectedCustId = v);
                    },
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: category,
                    decoration: const InputDecoration(
                      labelText: 'Document Category',
                      border: OutlineInputBorder(),
                    ),
                    items: _categories
                        .where((e) => e != 'ALL')
                        .map(
                          (cat) => DropdownMenuItem(
                            value: cat,
                            child: Text(_categoryLabel(cat)),
                          ),
                        )
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setModalState(() => category = v);
                    },
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: fy,
                    decoration: const InputDecoration(
                      labelText: 'Financial Year',
                      border: OutlineInputBorder(),
                    ),
                    items: fyChoices
                        .map((f) => DropdownMenuItem(value: f, child: Text(f)))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setModalState(() => fy = v);
                    },
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: titleCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Document Title *',
                      hintText: 'e.g., AY 2026-27 ITR-V Ack',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: notesCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Notes / Ack No. (optional)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final picked = await AppLockGate.runWithoutLock(
                        () => FilePicker.pickFiles(
                          type: FileType.custom,
                          allowedExtensions: const [
                            'pdf',
                            'jpg',
                            'jpeg',
                            'png',
                            'webp',
                            'xlsx',
                            'csv',
                            'json',
                            'txt',
                          ],
                        ),
                      );
                      if (picked.isEmpty) return;
                      try {
                        final pf = picked.first;
                        final name = pf.name;
                        final bytes = await pf.readAsBytes();
                        String targetPath = pf.path ?? '';
                        if (!kIsWeb) {
                          final appDir =
                              await getApplicationDocumentsDirectory();
                          final vaultDir =
                              Directory(p.join(appDir.path, 'client_vault'));
                          if (!await vaultDir.exists()) {
                            await vaultDir.create(recursive: true);
                          }
                          final cleanName = name.replaceAll(
                            RegExp(r'[^a-zA-Z0-9._-]'),
                            '_',
                          );
                          final dest = File(
                            p.join(
                              vaultDir.path,
                              '${DateTime.now().millisecondsSinceEpoch}_$cleanName',
                            ),
                          );
                          await dest.writeAsBytes(bytes, flush: true);
                          targetPath = dest.path;
                        }
                        if (!ctx.mounted) return;
                        final ext = p.extension(name).toLowerCase();
                        final detectedMime = switch (ext) {
                          '.pdf' => 'application/pdf',
                          '.jpg' || '.jpeg' => 'image/jpeg',
                          '.png' => 'image/png',
                          '.webp' => 'image/webp',
                          '.json' => 'application/json',
                          '.csv' => 'text/csv',
                          _ => 'application/octet-stream',
                        };
                        setModalState(() {
                          pickedName = name;
                          savedVaultPath = targetPath;
                          fileSize = bytes.length;
                          mimeType = detectedMime;
                          // Keep cloud sync lightweight (<= 250 KB embedded)
                          b64Data = bytes.length <= 250 * 1024
                              ? base64Encode(bytes)
                              : null;
                          if (titleCtrl.text.trim().isEmpty) {
                            titleCtrl.text = p.basenameWithoutExtension(name);
                          }
                        });
                      } catch (e) {
                        if (!ctx.mounted) return;
                        ScaffoldMessenger.of(ctx).showSnackBar(
                          SnackBar(
                            content: Text('Failed to read file: $e'),
                            backgroundColor: AppColors.crimson,
                          ),
                        );
                      }
                    },
                    icon: const Icon(Icons.attach_file_rounded),
                    label: Text(
                      pickedName.isEmpty
                          ? 'Pick File (PDF / Image / Doc)'
                          : '$pickedName (${(fileSize / 1024).toStringAsFixed(1)} KB)',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (pickedName.isNotEmpty && b64Data == null)
                    const Padding(
                      padding: EdgeInsets.only(top: 6),
                      child: Text(
                        'Note: File >250 KB — saved on this device; metadata only syncs to Cloud.',
                        style: TextStyle(fontSize: 11, color: AppColors.amber),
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
                style: ElevatedButton.styleFrom(
                  backgroundColor:
                      Theme.of(ctx).brightness == Brightness.dark
                          ? AppColors.sapphireBright
                          : AppColors.obsidian,
                  foregroundColor: Colors.white,
                ),
                onPressed: () async {
                  if (titleCtrl.text.trim().isEmpty) {
                    ScaffoldMessenger.of(ctx).showSnackBar(
                      const SnackBar(content: Text('Document title is required.')),
                    );
                    return;
                  }
                  await DatabaseHelper.instance.saveClientDocument({
                    'customer_id': selectedCustId,
                    'fy_label': fy,
                    'doc_category': category,
                    'title': titleCtrl.text.trim(),
                    'file_name': pickedName,
                    'file_path': savedVaultPath,
                    'mime_type': mimeType,
                    'file_size_bytes': fileSize,
                    'file_data_b64': b64Data,
                    'notes': notesCtrl.text.trim(),
                  });
                  if (ctx.mounted) Navigator.pop(ctx, true);
                },
                child: const Text('Save to Vault'),
              ),
            ],
          );
        },
      ),
    );
    Future.delayed(const Duration(milliseconds: 350), () {
      titleCtrl.dispose();
      notesCtrl.dispose();
    });
    if (saved == true) _loadData();
  }

  @override
  Widget build(BuildContext context) {
    final visible = _filteredDocs;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: AppColors.obsidian,
        foregroundColor: Colors.white,
        title: Text(
          widget.initialCustomerName != null
              ? '${widget.initialCustomerName} • Vault'
              : AppStrings.t('Client Document Vault', 'கிளையன்ட் ஆவணக் களஞ்சியம்'),
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: _loadData,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: isDark ? AppColors.sapphireBright : AppColors.obsidian,
        foregroundColor: Colors.white,
        onPressed: _openAddDocumentDialog,
        icon: const Icon(Icons.upload_file_rounded),
        label: Text(AppStrings.t('Add Document', 'ஆவணம் சேர்')),
      ),
      body: Column(
        children: [
          Container(
            color: theme.cardColor,
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: TextField(
                        controller: _searchCtrl,
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                          hintText: AppStrings.t(
                            'Search title, client, ACK...',
                            'தலைப்பு, கிளையன்ட் தேடு...',
                          ),
                          prefixIcon: const Icon(Icons.search_rounded, size: 20),
                          isDense: true,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 2,
                      child: DropdownButtonFormField<String>(
                        initialValue: _selectedFy,
                        isExpanded: true,
                        decoration: InputDecoration(
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 10,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        items: FinancialYear.options
                            .map(
                              (f) => DropdownMenuItem(
                                value: f,
                                child: Text(
                                  f,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ),
                            )
                            .toList(),
                        onChanged: (v) {
                          if (v != null) {
                            _selectedFy = v;
                            _loadData();
                          }
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: _categories.map((cat) {
                      final selected = _selectedCategory == cat;
                      return Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: Text(_categoryLabel(cat)),
                          selected: selected,
                          onSelected: (_) {
                            _selectedCategory = cat;
                            _loadData();
                          },
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : visible.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            AppStrings.t(
                              'No documents stored yet. Tap + Add Document to store PAN, GST, ITR-V or Challans.',
                              'இன்னும் ஆவணங்கள் இல்லை. + ஆவணம் சேர் பொத்தானை அழுத்தவும்.',
                            ),
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: theme.colorScheme.onSurface
                                  .withValues(alpha: 0.68),
                            ),
                          ),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(14, 10, 14, 88),
                        itemCount: visible.length,
                        itemBuilder: (ctx, i) {
                          final doc = visible[i];
                          final fileName = (doc['file_name'] ?? '').toString();
                          final sizeBytes =
                              (doc['file_size_bytes'] as num?)?.toInt() ?? 0;
                          final sizeText = sizeBytes > 0
                              ? '${(sizeBytes / 1024).toStringAsFixed(1)} KB'
                              : 'Metadata';
                          final cat = (doc['doc_category'] ?? 'OTHER').toString();
                          return Card(
                            margin: const EdgeInsets.only(bottom: 10),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: ListTile(
                              leading: CircleAvatar(
                                backgroundColor: (isDark
                                        ? AppColors.sapphireBright
                                        : AppColors.sapphire)
                                    .withValues(alpha: 0.14),
                                child: Icon(
                                  _isImageName(fileName)
                                      ? Icons.image_rounded
                                      : Icons.description_rounded,
                                  color: isDark
                                      ? AppColors.sapphireBright
                                      : AppColors.sapphire,
                                ),
                              ),
                              title: Text(
                                (doc['title'] ?? 'Document').toString(),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 14,
                                ),
                              ),
                              subtitle: Text(
                                '${doc['customer_name'] ?? 'Client'} • ${_categoryLabel(cat)} • ${doc['fy_label'] ?? ''}\n'
                                '${fileName.isNotEmpty ? '$fileName ($sizeText)' : 'No attachment'}'
                                '${(doc['notes'] ?? '').toString().trim().isNotEmpty ? ' • ${doc['notes']}' : ''}',
                                style: const TextStyle(fontSize: 11.5),
                              ),
                              isThreeLine: true,
                              trailing: PopupMenuButton<String>(
                                onSelected: (action) {
                                  if (action == 'open') {
                                    _previewOrShareDoc(doc, shareOnly: false);
                                  } else if (action == 'share') {
                                    _previewOrShareDoc(doc, shareOnly: true);
                                  } else if (action == 'delete') {
                                    _deleteDoc(doc);
                                  }
                                },
                                itemBuilder: (_) => const [
                                  PopupMenuItem(
                                    value: 'open',
                                    child: Text('Open / Save Copy'),
                                  ),
                                  PopupMenuItem(
                                    value: 'share',
                                    child: Text('Share to WhatsApp / Email'),
                                  ),
                                  PopupMenuItem(
                                    value: 'delete',
                                    child: Text(
                                      'Delete',
                                      style: TextStyle(color: Colors.red),
                                    ),
                                  ),
                                ],
                              ),
                              onTap: () =>
                                  _previewOrShareDoc(doc, shareOnly: false),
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
