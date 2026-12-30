import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../database/database_helper.dart';

class AutoBackupService {
  static const String backupFormat = 'PS_TAX_CONSULTANCY_BACKUP';
  static const int backupVersion = 1;
  static const String prefFrequencyKey = 'auto_backup_frequency'; // OFF | DAILY | WEEKLY
  static const String prefLastRunKey = 'auto_backup_last_run_at';
  static const int maxRetainedBackups = 5;

  static const Set<String> excludedPreferenceKeys = <String>{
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

  static bool isSupportedPreferenceValue(dynamic value) {
    if (value is String || value is bool || value is int || value is double) {
      return true;
    }
    if (value is List) {
      return value.every((item) => item is String);
    }
    return false;
  }

  static Future<Map<String, dynamic>> readExportablePreferences() async {
    final prefs = await SharedPreferences.getInstance();
    final result = <String, dynamic>{};
    for (final key in prefs.getKeys()) {
      if (excludedPreferenceKeys.contains(key)) continue;
      final value = prefs.get(key);
      if (isSupportedPreferenceValue(value)) {
        result[key] = value;
      }
    }
    return result;
  }

  static Future<Uint8List> buildBackupEnvelopeBytes() async {
    final databaseBytes = await DatabaseHelper.instance.createBackupBytes();
    if (databaseBytes.isEmpty) {
      throw Exception('Database backup returned no data.');
    }
    final preferences = await readExportablePreferences();
    final backup = <String, dynamic>{
      'format': backupFormat,
      'version': backupVersion,
      'created_at': DateTime.now().toIso8601String(),
      'database': base64Encode(databaseBytes),
      'preferences': preferences,
    };
    return Uint8List.fromList(utf8.encode(jsonEncode(backup)));
  }

  static Future<Directory> getAutoBackupDirectory({
    Directory? overrideDir,
  }) async {
    if (overrideDir != null) {
      if (!await overrideDir.exists()) {
        await overrideDir.create(recursive: true);
      }
      return overrideDir;
    }
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}${Platform.pathSeparator}auto_backups');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  static Future<List<File>> listAutoBackups({Directory? overrideDir}) async {
    if (kIsWeb) return [];
    try {
      final dir = await getAutoBackupDirectory(overrideDir: overrideDir);
      final files = await dir
          .list()
          .where((e) => e is File && e.path.endsWith('.pstcbackup'))
          .cast<File>()
          .toList();
      files.sort((a, b) => b.path.compareTo(a.path));
      return files;
    } catch (_) {
      return [];
    }
  }

  static Future<File?> runAutoBackupIfDue({
    bool force = false,
    Directory? overrideDir,
  }) async {
    if (kIsWeb) return null;
    try {
      final prefs = await SharedPreferences.getInstance();
      final freq =
          (prefs.getString(prefFrequencyKey) ?? 'DAILY').trim().toUpperCase();
      if (!force && freq == 'OFF') return null;

      final lastIso = prefs.getString(prefLastRunKey) ?? '';
      final lastDt = DateTime.tryParse(lastIso);
      final now = DateTime.now();

      if (!force && lastDt != null) {
        final minGap = freq == 'WEEKLY'
            ? const Duration(days: 7)
            : const Duration(hours: 20);
        if (now.difference(lastDt) < minGap) {
          return null;
        }
      }

      final bytes = await buildBackupEnvelopeBytes();
      final dir = await getAutoBackupDirectory(overrideDir: overrideDir);
      String two(int n) => n.toString().padLeft(2, '0');
      final stamp =
          '${now.year}${two(now.month)}${two(now.day)}_${two(now.hour)}${two(now.minute)}${two(now.second)}';
      final file = File(
        '${dir.path}${Platform.pathSeparator}PSTC_Auto_$stamp.pstcbackup',
      );
      await file.writeAsBytes(bytes, flush: true);

      // Retain at most [maxRetainedBackups] newest snapshots.
      final all = await listAutoBackups(overrideDir: dir);
      if (all.length > maxRetainedBackups) {
        for (final old in all.sublist(maxRetainedBackups)) {
          try {
            await old.delete();
          } catch (_) {}
        }
      }

      await prefs.setString(prefLastRunKey, now.toIso8601String());
      await DatabaseHelper.instance.logAuditAction(
        action: 'AUTO_BACKUP',
        entityType: 'backup',
        summary: 'Saved local auto-backup (${file.uri.pathSegments.last})',
      );
      return file;
    } catch (_) {
      return null;
    }
  }
}
