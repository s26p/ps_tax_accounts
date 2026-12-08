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
import 'services/notification_service.dart';
import 'services/firestore_sync_service.dart';
import 'theme/app_theme.dart';
import 'utils/app_strings.dart';
import 'widgets/app_lock_gate.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppStrings.loadSavedLocale();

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

  runApp(PSTaxAccountsApp(isFirebaseReady: isFirebaseReady));
}

class PSTaxAccountsApp extends StatelessWidget {
  const PSTaxAccountsApp({
    super.key,
    this.isFirebaseReady = true,
  });

  final bool isFirebaseReady;

  Future<bool> _isLocallyLoggedIn() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool('is_logged_in') ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'PS Tax Consultancy',
      theme: AppTheme.lightTheme(),
      home: !isFirebaseReady
          ? FutureBuilder<bool>(
              future: _isLocallyLoggedIn(),
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Scaffold(
                    backgroundColor: Color(0xFFF8FAFC),
                    body: Center(
                      child: CircularProgressIndicator(
                        color: Color(0xFF0F172A),
                      ),
                    ),
                  );
                }
                if (snapshot.data == true) {
                  return const AppLockGate(
                    child: MainShellScreen(),
                  );
                }
                return const LoginScreen(isFirebaseAvailable: false);
              },
            )
          : StreamBuilder<User?>(
              stream: FirebaseAuth.instance.authStateChanges(),
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Scaffold(
                    backgroundColor: Color(0xFFF8FAFC),
                    body: Center(
                      child: CircularProgressIndicator(
                        color: Color(0xFF0F172A),
                      ),
                    ),
                  );
                }

                if (snapshot.hasError) {
                  return Scaffold(
                    backgroundColor: const Color(0xFFF8FAFC),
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
                                color: const Color(0xFF0F172A).withValues(alpha: 0.08),
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                Icons.cloud_off_rounded,
                                size: 40,
                                color: Color(0xFF0F172A),
                              ),
                            ),
                            const SizedBox(height: 20),
                            const Text(
                              'Cloud Connection Notice',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF0F172A),
                              ),
                            ),
                            const SizedBox(height: 8),
                            const Text(
                              'Unable to verify online cloud status. You can continue to your local accounts.',
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 13, color: Colors.black54),
                            ),
                            const SizedBox(height: 24),
                            SizedBox(
                              width: double.infinity,
                              child: ElevatedButton.icon(
                                onPressed: () async {
                                  final prefs = await SharedPreferences.getInstance();
                                  await prefs.setBool('is_offline_mode', true);
                                  await prefs.setBool('is_logged_in', true);
                                  if (!context.mounted) return;
                                  Navigator.pushReplacement(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => const AppLockGate(
                                        child: MainShellScreen(),
                                      ),
                                    ),
                                  );
                                },
                                icon: const Icon(Icons.storage_rounded),
                                label: const Text('CONTINUE OFFLINE'),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF0F172A),
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(vertical: 14),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }

                if (snapshot.hasData && snapshot.data != null) {
                  try {
                    FirestoreSyncService.instance.initialize();
                  } catch (e) {
                    debugPrint('FirestoreSyncService init failed: $e');
                  }
                  return const AppLockGate(
                    child: MainShellScreen(),
                  );
                }

                return const LoginScreen(isFirebaseAvailable: true);
              },
            ),
    );
  }
}
