
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../database/database_helper.dart';
import '../services/auto_backup_service.dart';
import '../services/firestore_sync_service.dart';
import '../services/notification_service.dart';
import '../utils/app_strings.dart';
import '../widgets/app_lock_gate.dart';

class BackupRestoreScreen extends StatefulWidget {
  const BackupRestoreScreen({super.key});

  @override
  State<BackupRestoreScreen> createState() =>
      _BackupRestoreScreenState();
}

class _BackupRestoreScreenState extends State<BackupRestoreScreen> {
  static const Color primaryRed = Color(0xFF0F172A);

  static const String backupFormat = 'PS_TAX_CONSULTANCY_BACKUP';
  static const int backupVersion = 1;

  bool _isBusy = false;
  String _autoFreq = 'DAILY';
  String _lastAutoRun = '';
  List<File> _autoBackups = [];

  @override
  void initState() {
    super.initState();
    _loadAutoBackupStatus();
  }

  Future<void> _loadAutoBackupStatus() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final freq = (prefs.getString(AutoBackupService.prefFrequencyKey) ?? 'DAILY')
          .toUpperCase();
      final last = prefs.getString(AutoBackupService.prefLastRunKey) ?? '';
      final files = await AutoBackupService.listAutoBackups();
      if (!mounted) return;
      setState(() {
        _autoFreq = ['OFF', 'DAILY', 'WEEKLY'].contains(freq) ? freq : 'DAILY';
        _lastAutoRun = last;
        _autoBackups = files;
      });
    } catch (_) {}
  }

  Future<void> _setAutoFrequency(String freq) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(AutoBackupService.prefFrequencyKey, freq);
    if (!mounted) return;
    setState(() => _autoFreq = freq);
    _message('Auto-backup schedule updated to $freq.');
  }

  Future<void> _runAutoSnapshotNow() async {
    if (_isBusy) return;
    setState(() => _isBusy = true);
    try {
      final file = await AutoBackupService.runAutoBackupIfDue(force: true);
      await _loadAutoBackupStatus();
      if (file != null) {
        _message('Auto-backup saved (${file.uri.pathSegments.last}).');
      } else {
        _message('Auto-backup completed.');
      }
    } catch (e) {
      _message('Auto-backup failed: $e');
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  static const Set<String> _excludedPreferenceKeys = <String>{
    'is_logged_in',
    'is_offline_mode',
    'logged_in_email',
    'last_synced_uid',
    'last_synced_email',
    'dismissed_app_update_id',
    'login_username',
    'login_password',
    'gst_lookup_api_key',
    'gst_lookup_client_id',
  };

  static const Set<String> _doublePreferenceKeys = <String>{
    'invoice_default_gst',
  };

  Map<String, dynamic> _validateBackup(Uint8List fileBytes) {
    if (fileBytes.isEmpty) {
      throw const FormatException('The selected backup file is empty.');
    }

    if (fileBytes.length > 100 * 1024 * 1024) {
      throw const FormatException(
        'Backup file is too large to process safely.',
      );
    }

    dynamic decoded;

    try {
      decoded = jsonDecode(utf8.decode(fileBytes));
    } on FormatException {
      throw const FormatException(
        'The backup file is not valid JSON or uses an unsupported encoding.',
      );
    }

    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Invalid backup file structure.');
    }

    if (decoded['format'] != backupFormat) {
      throw const FormatException(
        'This is not a PS Tax Consultancy backup file.',
      );
    }

    if (decoded['version'] != backupVersion) {
      throw const FormatException(
        'Unsupported backup version.',
      );
    }

    if (decoded['database'] is! String ||
        (decoded['database'] as String).isEmpty) {
      throw const FormatException(
        'The backup does not contain database data.',
      );
    }

    if (decoded['preferences'] is! Map<String, dynamic>) {
      throw const FormatException(
        'The backup settings section is invalid.',
      );
    }

    final preferences =
        decoded['preferences'] as Map<String, dynamic>;

    for (final entry in preferences.entries) {
      if (_excludedPreferenceKeys.contains(entry.key)) continue;
      if (entry.key.isEmpty ||
          !AutoBackupService.isSupportedPreferenceValue(entry.value)) {
        throw FormatException(
          'Unsupported setting value in backup: ${entry.key}',
        );
      }
    }

    try {
      base64Decode(decoded['database'] as String);
    } on FormatException {
      throw const FormatException(
        'The database data in the backup is corrupted.',
      );
    }

    return decoded;
  }

  Future<void> _restorePreferences(
    Map<String, dynamic> values,
  ) async {
    final prefs = await SharedPreferences.getInstance();

    // Remove non-session app keys first so stale profile/bank keys do not linger.
    for (final existingKey in prefs.getKeys().toList()) {
      if (!_excludedPreferenceKeys.contains(existingKey)) {
        await prefs.remove(existingKey);
      }
    }

    for (final entry in values.entries) {
      final key = entry.key;
      final value = entry.value;

      if (_excludedPreferenceKeys.contains(key)) continue;

      if (value is String) {
        await prefs.setString(key, value);
      } else if (value is bool) {
        await prefs.setBool(key, value);
      } else if (value is int) {
        if (_doublePreferenceKeys.contains(key)) {
          await prefs.setDouble(key, value.toDouble());
        } else {
          await prefs.setInt(key, value);
        }
      } else if (value is double) {
        await prefs.setDouble(key, value);
      } else if (value is List &&
          value.every((item) => item is String)) {
        await prefs.setStringList(key, value.cast<String>());
      } else {
        throw FormatException(
          'Unsupported setting value: $key',
        );
      }
    }

    // Mark restored business profile, bank, settings & branding keys dirty so cloud sync preserves them.
    if (values.keys.any((k) => k.startsWith('business_') || k == 'owner_name' || k == 'invoice_prefix')) {
      await prefs.setBool('business_profile_dirty', true);
    }
    if (values.keys.any((k) => k.startsWith('bank_') || const {'account_number', 'ifsc_code', 'branch', 'upi_id'}.contains(k))) {
      await prefs.setBool('bank_details_dirty', true);
    }
    if (values.keys.any((k) =>
        k.startsWith('invoice_') ||
        k.startsWith('payment_') ||
        k == 'default_payment_method' ||
        k == 'consultancy_services' ||
        k == 'app_locale')) {
      await prefs.setBool('app_settings_dirty', true);
    }
    if (values.keys.any((k) => k.startsWith('pdf_custom_'))) {
      await prefs.setBool('branding_assets_dirty', true);
    }
  }

  void _message(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _createBackup() async {
    if (_isBusy) return;
    if (kIsWeb) {
      _message(
        'Local SQLite .pstcbackup export is only supported on Android and Desktop.',
      );
      return;
    }

    setState(() => _isBusy = true);

    try {
      final bytes = await AutoBackupService.buildBackupEnvelopeBytes();

      final savedUri = await AppLockGate.runWithoutLock(
        () => FilePicker.saveFile(
          dialogTitle: 'Save PS Tax Consultancy Backup',
          fileName:
              'PS_Tax_Consultancy_${DateTime.now().toIso8601String().split('T').first}.pstcbackup',
          bytes: bytes,
          mimeType: 'application/octet-stream',
        ),
      );

      if (savedUri == null || savedUri.toString().trim().isEmpty) {
        if (!mounted) return;
        _message('Backup cancelled.');
      } else {
        if (savedUri.scheme == 'file' || savedUri.scheme.isEmpty) {
          final file = File(savedUri.toFilePath());
          await file.writeAsBytes(bytes, flush: true);
        }
        if (!mounted) return;
        _message('Backup saved successfully.');
      }
    } catch (e) {
      _message('Backup failed: $e');
    } finally {
      if (mounted) {
        setState(() => _isBusy = false);
      }
    }
  }

  Future<void> _restoreBackup() async {
    if (_isBusy) return;
    if (kIsWeb) {
      _message(
        'Local SQLite .pstcbackup restore is only supported on Android and Desktop.',
      );
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Restore Backup?'),
        content: const Text(
          'Restoring replaces the current database with the selected '
          'backup. A safety copy of the existing database will be kept. '
          'Newer records may be lost. Create a backup of current data first.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: primaryRed,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('RESTORE'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() => _isBusy = true);

    try {
      // Android SAF/Drive pickers often hide custom extensions when MimeTypeMap
      // lacks an entry for `.pstcbackup`, so allow picking safely and validate JSON magic.
      final picked = await AppLockGate.runWithoutLock(
        () => FilePicker.pickFile(
          type: FileType.any,
        ),
      );

      if (picked == null) {
        _message('Restore cancelled.');
        return;
      }

      final fileBytes = await picked.readAsBytes();
      await _applyBackupBytes(fileBytes);
    } on FormatException catch (e) {
      _message('Backup file validation failed: ${e.message}');
    } catch (e) {
      _message('Restore failed: $e');
    } finally {
      if (mounted) {
        setState(() => _isBusy = false);
      }
    }
  }

  Future<void> _applyBackupBytes(Uint8List fileBytes) async {
    final decoded = _validateBackup(fileBytes);
    final databaseBytes = Uint8List.fromList(
      base64Decode(decoded['database'] as String),
    );
    final preferences = decoded['preferences'] as Map<String, dynamic>;

    // Stop active Cloud listeners before replacing SQLite so remote events
    // never race or overwrite during file swap.
    FirestoreSyncService.instance.cancelListeners();
    FirestoreSyncService.instance.resetSyncState();

    // DatabaseHelper validates SQLite integrity and required tables,
    // and keeps a safety copy of the current database.
    await DatabaseHelper.instance.restoreBackupBytes(databaseBytes);

    await _restorePreferences(preferences);
    await AppStrings.loadSavedLocale();
    try {
      await NotificationService.instance.syncAllPreferencesFromStorage(
        requestPermission: false,
      );
    } catch (_) {}
    FirestoreSyncService.instance.syncEventNotifier.value++;
    await _loadAutoBackupStatus();
    if (FirestoreSyncService.instance.isFirebaseReady) {
      await FirestoreSyncService.instance.initialize();
    }

    _message(
      'Restore completed successfully. Active data has been refreshed.',
    );
  }

  Widget _buildAutoBackupCard() {
    final theme = Theme.of(context);
    final parsedLast = DateTime.tryParse(_lastAutoRun)?.toLocal();
    final lastLabel = parsedLast == null
        ? 'Never'
        : '${parsedLast.day.toString().padLeft(2, '0')}-${parsedLast.month.toString().padLeft(2, '0')}-${parsedLast.year} ${parsedLast.hour.toString().padLeft(2, '0')}:${parsedLast.minute.toString().padLeft(2, '0')}';

    return Container(
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: theme.dividerColor),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.schedule_rounded, color: Color(0xFF0F766E)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  AppStrings.t(
                    'Scheduled Auto Local Backup',
                    'தானியங்கி உள்ளூர் காப்புப்பிரதி',
                  ),
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 14.5,
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: _isBusy ? null : _runAutoSnapshotNow,
                icon: const Icon(Icons.play_arrow_rounded, size: 17),
                label: Text(AppStrings.t('Run Now', 'இப்போது சேமி')),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Last Snapshot: $lastLabel • Retains last 5 local snapshots',
            style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            children: [
              ('OFF', 'Off'),
              ('DAILY', 'Daily'),
              ('WEEKLY', 'Weekly'),
            ].map((item) {
              return ChoiceChip(
                label: Text(item.$2),
                selected: _autoFreq == item.$1,
                onSelected: (_) => _setAutoFrequency(item.$1),
              );
            }).toList(),
          ),
          if (_autoBackups.isNotEmpty) ...[
            const Divider(height: 20),
            const Text(
              'Recent Auto Snapshots',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
            ),
            const SizedBox(height: 6),
            ..._autoBackups.map((f) {
              final name = f.uri.pathSegments.last;
              return ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.history_rounded, size: 18),
                title: Text(name, style: const TextStyle(fontSize: 12)),
                trailing: TextButton(
                  onPressed: _isBusy
                      ? null
                      : () async {
                          final ok = await showDialog<bool>(
                            context: context,
                            builder: (ctx) => AlertDialog(
                              title: const Text('Restore Snapshot?'),
                              content: Text('Restore local snapshot $name?'),
                              actions: [
                                TextButton(
                                  onPressed: () => Navigator.pop(ctx, false),
                                  child: const Text('Cancel'),
                                ),
                                ElevatedButton(
                                  onPressed: () => Navigator.pop(ctx, true),
                                  child: const Text('Restore'),
                                ),
                              ],
                            ),
                          );
                          if (ok != true || !mounted) return;
                          setState(() => _isBusy = true);
                          try {
                            final b = await f.readAsBytes();
                            await _applyBackupBytes(b);
                          } catch (e) {
                            _message('Snapshot restore failed: $e');
                          } finally {
                            if (mounted) setState(() => _isBusy = false);
                          }
                        },
                  child: const Text('Restore'),
                ),
              );
            }),
          ],
        ],
      ),
    );
  }

  Widget _actionTile({
    required IconData icon,
    required Color iconColor,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    final theme = Theme.of(context);
    final onSurface = theme.colorScheme.onSurface;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: theme.dividerColor, width: 1.1),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0F172A).withValues(alpha: 0.03),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: _isBusy ? null : onTap,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: iconColor.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: iconColor.withValues(alpha: 0.20),
                    ),
                  ),
                  child: Icon(icon, color: iconColor, size: 24),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: onSurface,
                          letterSpacing: -0.2,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        subtitle,
                        style: TextStyle(
                          fontSize: 12,
                          color: onSurface.withValues(alpha: 0.65),
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.arrow_forward_ios_rounded,
                  size: 15,
                  color: onSurface.withValues(alpha: 0.45),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final onSurface = theme.colorScheme.onSurface;
    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Backup & Restore',
              style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 18,
                letterSpacing: -0.3,
              ),
            ),
            Text(
              'Enterprise Data Vault & Safety Engine',
              style: TextStyle(
                fontSize: 10.5,
                color: onSurface.withValues(alpha: 0.65),
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        backgroundColor: theme.cardColor,
        foregroundColor: onSurface,
        elevation: 0,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Divider(height: 1, color: theme.dividerColor),
        ),
      ),
      body: Stack(
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 920),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 18, 16, 30),
            children: [
              // HERO EXECUTIVE VAULT CARD
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [
                      Color(0xFF090D16), // Deep Obsidian
                      Color(0xFF0F172A), // Midnight Slate
                      Color(0xFF1E293B), // Charcoal Slate
                    ],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(
                    color: const Color(0xFF334155),
                    width: 1.3,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFF0F172A).withValues(alpha: 0.22),
                      blurRadius: 18,
                      offset: const Offset(0, 7),
                    ),
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: Colors.white.withValues(alpha: 0.2)),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.lock_rounded, color: Colors.white, size: 12),
                              SizedBox(width: 5),
                              Text(
                                'OFFLINE DATA VAULT',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: Colors.white.withValues(alpha: 0.25)),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.shield_rounded, color: Colors.white, size: 12),
                              SizedBox(width: 4),
                              Text(
                                'VERIFIED SNAPSHOT',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'Protect Your Business Data',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 20,
                        fontWeight: FontWeight.w900,
                        letterSpacing: -0.3,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Create single-file full backups containing customers, tax invoices, ledger items, settlements and office preferences.',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.75),
                        fontSize: 12.5,
                        height: 1.45,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 22),

              // ACTION BUTTON CARDS
              _actionTile(
                icon: Icons.cloud_upload_rounded,
                iconColor: const Color(0xFF0F172A),
                title: 'Create Full Database Backup',
                subtitle: 'Export a verified .pstcbackup snapshot file to your device or Google Drive.',
                onTap: _createBackup,
              ),
              _actionTile(
                icon: Icons.settings_backup_restore_rounded,
                iconColor: const Color(0xFF334155),
                title: 'Restore Database Backup',
                subtitle: 'Import a valid .pstcbackup file to restore accounting records.',
                onTap: _restoreBackup,
              ),
              if (!kIsWeb) ...[
                const SizedBox(height: 8),
                _buildAutoBackupCard(),
              ],
              const SizedBox(height: 10),

              // IMPORTANT NOTICE CARD
              Container(
                decoration: BoxDecoration(
                  color: theme.cardColor,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: theme.dividerColor),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFF0F172A).withValues(alpha: 0.02),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: theme.scaffoldBackgroundColor,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Icon(
                            Icons.info_outline_rounded,
                            size: 18,
                            color: onSurface,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          'Enterprise Safety Protocols',
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w800,
                            color: onSurface,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      '• Export periodic backups before major tax filing deadlines.\n'
                      '• Store your .pstcbackup file securely in Google Drive or encrypted storage.\n'
                      '• Database restore replaces active SQLite records with the backup snapshot.\n'
                      '• Cloud Firestore sync automatically mirrors data when internet is available.',
                      style: TextStyle(
                        fontSize: 12,
                        color: onSurface.withValues(alpha: 0.68),
                        height: 1.6,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
          if (_isBusy)
            Container(
              color: Colors.black45,
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 22),
                  decoration: BoxDecoration(
                    color: theme.cardColor,
                    borderRadius: BorderRadius.circular(18),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.18),
                        blurRadius: 20,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircularProgressIndicator(
                        color: theme.colorScheme.primary,
                        strokeWidth: 2.8,
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'Processing Enterprise Backup...',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: onSurface,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
