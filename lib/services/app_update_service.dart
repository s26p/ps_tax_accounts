import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

class AppUpdateInfo {
  final String versionTag;
  final String releaseTitle;
  final String downloadUrl;
  final String releasePageUrl;
  final String releaseNotes;
  final String publishedAt;

  const AppUpdateInfo({
    required this.versionTag,
    required this.releaseTitle,
    required this.downloadUrl,
    required this.releasePageUrl,
    required this.releaseNotes,
    required this.publishedAt,
  });
}

class AppUpdateService {
  static const String currentVersion = '1.2.2';
  // Update cutoff matches this build timestamp so rolling tags like v1.2.2-latest
  // don't prompt on the current build unless a newer release is published later.
  static final DateTime localBuildCutoffUtc = DateTime.utc(2026, 12, 30);

  static const String _latestReleaseEndpoint =
      'https://api.github.com/repos/s26p/ps_tax_accounts/releases/latest';
  static const String _dismissedPrefKey = 'dismissed_app_update_id';

  static List<int> parseSemver(String raw) {
    final clean = raw.trim().replaceFirst(RegExp(r'^[vV]'), '');
    final core = clean.split(RegExp(r'[-+]')).first;
    final parts = core.split('.');
    return List<int>.generate(3, (i) {
      if (i >= parts.length) return 0;
      return int.tryParse(parts[i].replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
    });
  }

  static int _compareSemver(String remoteVersion, String localVersion) {
    final r = parseSemver(remoteVersion);
    final l = parseSemver(localVersion);
    for (int i = 0; i < 3; i++) {
      if (r[i] != l[i]) return r[i].compareTo(l[i]);
    }
    return 0;
  }

  static bool isNewerVersion(String remoteVersion, String localVersion) {
    return _compareSemver(remoteVersion, localVersion) > 0;
  }

  static bool isReleaseNewer({
    required String? tagName,
    String? publishedAt,
    String localVersion = currentVersion,
    DateTime? buildCutoffUtc,
  }) {
    final tag = (tagName ?? '').trim();
    if (tag.isNotEmpty) {
      final cmp = _compareSemver(tag, localVersion);
      if (cmp > 0) return true;
      if (cmp < 0) return false;
    }
    final pub = DateTime.tryParse((publishedAt ?? '').trim())?.toUtc();
    if (pub != null) {
      final cutoff = buildCutoffUtc ?? localBuildCutoffUtc;
      return pub.isAfter(cutoff);
    }
    return false;
  }

  static Future<AppUpdateInfo?> checkForUpdate({
    bool respectDismissed = true,
    http.Client? client,
  }) async {
    final httpClient = client ?? http.Client();
    final shouldClose = client == null;
    try {
      final resp = await httpClient.get(
        Uri.parse(_latestReleaseEndpoint),
        headers: const {'Accept': 'application/vnd.github+json'},
      ).timeout(const Duration(seconds: 6));

      if (resp.statusCode != 200) return null;
      final decoded = jsonDecode(resp.body);
      if (decoded is! Map) return null;

      final tag = (decoded['tag_name'] ?? '').toString().trim();
      final pub = (decoded['published_at'] ?? '').toString().trim();
      if (!isReleaseNewer(tagName: tag, publishedAt: pub)) {
        return null;
      }

      final updateId = '$tag|$pub';
      if (respectDismissed) {
        final prefs = await SharedPreferences.getInstance();
        if (prefs.getString(_dismissedPrefKey) == updateId) {
          return null;
        }
      }

      final assets = (decoded['assets'] as List?)?.cast<Map>() ?? const [];
      final releaseUrl = (decoded['html_url'] ??
              'https://github.com/s26p/ps_tax_accounts/releases/latest')
          .toString();
      String chosenDownload = releaseUrl;

      if (!kIsWeb && Platform.isWindows) {
        String? installerUrl;
        String? zipUrl;
        for (final a in assets) {
          final name = (a['name'] ?? '').toString().toLowerCase();
          final url = (a['browser_download_url'] ?? releaseUrl).toString();
          if (name.endsWith('.msix') || name.endsWith('.exe')) {
            installerUrl ??= url;
          } else if (name.endsWith('.zip')) {
            zipUrl ??= url;
          }
        }
        chosenDownload = installerUrl ?? zipUrl ?? releaseUrl;
      } else if (!kIsWeb && Platform.isAndroid) {
        for (final a in assets) {
          final name = (a['name'] ?? '').toString().toLowerCase();
          if (name == 'app-release.apk' || name.endsWith('.apk')) {
            chosenDownload =
                (a['browser_download_url'] ?? releaseUrl).toString();
            if (name == 'app-release.apk') break;
          }
        }
      }

      return AppUpdateInfo(
        versionTag: tag.isNotEmpty ? tag : 'Latest',
        releaseTitle: (decoded['name'] ?? 'PS Tax Consultancy Update').toString(),
        downloadUrl: chosenDownload,
        releasePageUrl: releaseUrl,
        releaseNotes: (decoded['body'] ?? '').toString().trim(),
        publishedAt: pub,
      );
    } catch (_) {
      return null;
    } finally {
      if (shouldClose) httpClient.close();
    }
  }

  static Future<void> dismissUpdate(AppUpdateInfo info) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _dismissedPrefKey,
      '${info.versionTag}|${info.publishedAt}',
    );
  }

  static Future<void> openDownload(
    BuildContext context,
    AppUpdateInfo info,
  ) async {
    final uri = Uri.tryParse(info.downloadUrl) ?? Uri.parse(info.releasePageUrl);
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open ${uri.toString()}')),
      );
    }
  }
}
