import 'dart:io';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'firebase_options.dart';
import 'screens/login_screen.dart';
import 'screens/home_screen.dart';
import 'services/notification_service.dart';
import 'services/firestore_sync_service.dart';
import 'widgets/app_lock_gate.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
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

  // Keep the existing daily invoice and payment reminders on mobile devices.
  if (!Platform.isWindows && !Platform.isLinux && !Platform.isMacOS) {
    try {
      final preferences = await SharedPreferences.getInstance();

      final invoiceEnabled =
          preferences.getBool('notification_invoice_reminders') ?? true;

      final paymentEnabled =
          preferences.getBool('notification_payment_reminders') ?? true;

      await NotificationService.instance.scheduleDailyReminders(
        invoiceEnabled: invoiceEnabled,
        paymentEnabled: paymentEnabled,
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
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFFB91C1C),
          primary: const Color(0xFFB91C1C),
          surface: Colors.white,
          brightness: Brightness.light,
        ),
        scaffoldBackgroundColor: const Color(0xFFF8FAFC),
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF0F172A),
          foregroundColor: Colors.white,
          elevation: 0,
          centerTitle: false,
          titleTextStyle: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.bold,
            color: Colors.white,
            letterSpacing: -0.3,
          ),
        ),
        cardTheme: CardThemeData(
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: Color(0xFFE2E8F0)),
          ),
          color: Colors.white,
        ),
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFFB91C1C),
            foregroundColor: Colors.white,
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: Colors.white,
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: Color(0xFFB91C1C), width: 1.5),
          ),
        ),
      ),
      home: !isFirebaseReady
          ? FutureBuilder<bool>(
              future: _isLocallyLoggedIn(),
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Scaffold(
                    backgroundColor: Color(0xFFF8FAFC),
                    body: Center(
                      child: CircularProgressIndicator(
                        color: Color(0xFFB91C1C),
                      ),
                    ),
                  );
                }
                if (snapshot.data == true) {
                  return const AppLockGate(
                    child: HomeScreen(),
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
                        color: Color(0xFFB91C1C),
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
                                color: const Color(0xFFB91C1C).withValues(alpha: 0.1),
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                Icons.cloud_off_rounded,
                                size: 40,
                                color: Color(0xFFB91C1C),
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
                                onPressed: () {
                                  Navigator.pushReplacement(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => const AppLockGate(
                                        child: HomeScreen(),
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
                    child: HomeScreen(),
                  );
                }

                return const LoginScreen(isFirebaseAvailable: true);
              },
            ),
    );
  }
}
