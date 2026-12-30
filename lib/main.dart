import 'dart:async' show unawaited;
import 'dart:io';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'firebase_options.dart';
import 'screens/login_screen.dart';
import 'screens/main_shell_screen.dart';
import 'services/auto_backup_service.dart';
import 'services/notification_service.dart';
import 'services/firestore_sync_service.dart';
import 'theme/app_theme.dart';
import 'utils/app_strings.dart';
import 'widgets/app_lock_gate.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppStrings.loadSavedLocale();
  await AppTheme.loadSavedThemeMode();

  if (!kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  }

  bool isFirebaseReady = false;
  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
    isFirebaseReady = true;
  } catch (error) {
    debugPrint('Firebase startup warning: $error');
  }

  // Sync active notification reminder schedules on mobile devices.
  if (!kIsWeb && !Platform.isWindows && !Platform.isLinux && !Platform.isMacOS) {
    try {
      await NotificationService.instance.syncAllPreferencesFromStorage(
        requestPermission: false,
      );
    } catch (error) {
      debugPrint('Reminder startup sync failed: $error');
    }
  }

  // Trigger lightweight local auto-backup rotation on non-web targets.
  if (!kIsWeb) {
    unawaited(AutoBackupService.runAutoBackupIfDue());
  }

  runApp(PSTaxAccountsApp(isFirebaseReady: isFirebaseReady));
}

class PSTaxAccountsApp extends StatefulWidget {
  const PSTaxAccountsApp({
    super.key,
    this.isFirebaseReady = true,
  });

  final bool isFirebaseReady;

  @override
  State<PSTaxAccountsApp> createState() => _PSTaxAccountsAppState();
}

class _PSTaxAccountsAppState extends State<PSTaxAccountsApp> {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  late Future<bool> _localLoginFuture = _isLocallyLoggedIn();
  late Future<bool> _offlineLoginFuture = _isLocallyOfflineLoggedIn();
  String? _lastInitializedUid;
  bool _hadFirebaseUser = false;
  bool _isContinuingOffline = false;

  Future<bool> _isLocallyLoggedIn() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool('is_logged_in') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _isLocallyOfflineLoggedIn() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return (prefs.getBool('is_logged_in') ?? false) &&
          (prefs.getBool('is_offline_mode') ?? false);
    } catch (_) {
      return false;
    }
  }

  void _scheduleSessionState(bool active, {String? firebaseUid}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (firebaseUid != null && firebaseUid != _lastInitializedUid) {
        _lastInitializedUid = firebaseUid;
        try {
          FirestoreSyncService.instance.initialize();
        } catch (e) {
          debugPrint('FirestoreSyncService init failed: $e');
        }
      }
      AppLockGate.setSessionActive(active);
    });
  }

  Widget _loadingScaffold(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: Center(
        child: CircularProgressIndicator(
          color: theme.colorScheme.primary,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: AppTheme.themeModeNotifier,
      builder: (context, themeMode, _) {
        return MaterialApp(
          navigatorKey: _navigatorKey,
          debugShowCheckedModeBanner: false,
          title: 'PS Tax Consultancy',
          theme: AppTheme.lightTheme(),
          darkTheme: AppTheme.darkTheme(),
          themeMode: themeMode,
      builder: (context, child) {
        return AppLockGate(
          navigatorKey: _navigatorKey,
          requireSessionCheck: true,
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: !widget.isFirebaseReady
          ? FutureBuilder<bool>(
              future: _localLoginFuture,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return _loadingScaffold(context);
                }
                if (snapshot.data == true) {
                  _scheduleSessionState(true);
                  return const MainShellScreen();
                }
                _scheduleSessionState(false);
                return const LoginScreen(isFirebaseAvailable: false);
              },
            )
          : ValueListenableBuilder<bool>(
              valueListenable: LoginScreen.authFlowInProgress,
              builder: (context, authInProgress, _) => StreamBuilder<User?>(
              stream: FirebaseAuth.instance.authStateChanges(),
              builder: (context, snapshot) {
                if (authInProgress) {
                  return const LoginScreen(isFirebaseAvailable: true);
                }
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return _loadingScaffold(context);
                }

                if (snapshot.hasError) {
                  final errTheme = Theme.of(context);
                  final onSurface = errTheme.colorScheme.onSurface;
                  return ValueListenableBuilder<String>(
                    valueListenable: AppStrings.locale,
                    builder: (context, _, _) => Scaffold(
                      backgroundColor: errTheme.scaffoldBackgroundColor,
                      body: Center(
                        child: Padding(
                          padding: const EdgeInsets.all(28.0),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Container(
                                width: 80,
                                height: 80,
                                decoration: BoxDecoration(
                                  color: errTheme.colorScheme.primary
                                      .withValues(alpha: 0.10),
                                  shape: BoxShape.circle,
                                ),
                                child: Icon(
                                  Icons.cloud_off_rounded,
                                  size: 40,
                                  color: errTheme.colorScheme.primary,
                                ),
                              ),
                              const SizedBox(height: 20),
                              Text(
                                AppStrings.t(
                                  'Cloud Connection Notice',
                                  'மேகக்கணி இணைப்பு தகவல்',
                                ),
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                  color: onSurface,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                AppStrings.t(
                                  'Unable to verify online cloud status. You can continue to your local accounts.',
                                  'இணைய நிலையைச் சரிபார்க்க முடியவில்லை. உங்கள் உள்ளூர் கணக்குகளில் தொடரலாம்.',
                                ),
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: onSurface.withValues(alpha: 0.65),
                                ),
                              ),
                              const SizedBox(height: 24),
                              SizedBox(
                                width: double.infinity,
                                child: ElevatedButton.icon(
                                  onPressed: _isContinuingOffline
                                      ? null
                                      : () async {
                                          setState(() =>
                                              _isContinuingOffline = true);
                                          try {
                                            final prefs = await SharedPreferences
                                                .getInstance();
                                            await prefs.setBool(
                                                'is_offline_mode', true);
                                            await prefs.setBool(
                                                'is_logged_in', true);
                                            AppLockGate.setSessionActive(
                                              true,
                                              skipImmediateLock: true,
                                            );
                                            if (!context.mounted) return;
                                            Navigator.pushReplacement(
                                              context,
                                              MaterialPageRoute(
                                                builder: (_) =>
                                                    const MainShellScreen(),
                                              ),
                                            );
                                          } catch (e) {
                                            if (context.mounted) {
                                              ScaffoldMessenger.of(context)
                                                  .showSnackBar(
                                                SnackBar(
                                                  content: Text(
                                                    'Unable to open offline mode: $e',
                                                  ),
                                                ),
                                              );
                                            }
                                          } finally {
                                            if (mounted) {
                                              setState(() =>
                                                  _isContinuingOffline = false);
                                            }
                                          }
                                        },
                                  icon: _isContinuingOffline
                                      ? const SizedBox(
                                          width: 18,
                                          height: 18,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            color: Colors.white,
                                          ),
                                        )
                                      : const Icon(Icons.storage_rounded),
                                  label: Text(
                                    AppStrings.t(
                                      'CONTINUE OFFLINE',
                                      'ஆஃப்லைனில் தொடரவும்',
                                    ),
                                  ),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: const Color(0xFF0F172A),
                                    foregroundColor: Colors.white,
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 14),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                }

                if (snapshot.hasData && snapshot.data != null) {
                  _hadFirebaseUser = true;
                  _scheduleSessionState(
                    true,
                    firebaseUid: snapshot.data!.uid,
                  );
                  return const MainShellScreen();
                }

                if (_hadFirebaseUser) {
                  _hadFirebaseUser = false;
                  _lastInitializedUid = null;
                  _localLoginFuture = _isLocallyLoggedIn();
                  _offlineLoginFuture = _isLocallyOfflineLoggedIn();
                }

                return FutureBuilder<bool>(
                  future: _offlineLoginFuture,
                  builder: (context, offlineSnap) {
                    if (offlineSnap.connectionState == ConnectionState.waiting) {
                      return _loadingScaffold(context);
                    }
                    if (offlineSnap.data == true) {
                      _scheduleSessionState(true);
                      return const MainShellScreen();
                    }
                    _scheduleSessionState(false);
                    return const LoginScreen(isFirebaseAvailable: true);
                  },
                );
              },
            ),
            ),
        );
      },
    );
  }
}
