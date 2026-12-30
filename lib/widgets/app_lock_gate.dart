import 'package:flutter/material.dart';
import 'package:local_auth/local_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';

import '../screens/login_screen.dart';
import '../services/firestore_sync_service.dart';
import '../theme/app_theme.dart';

class AppLockGate extends StatefulWidget {
  const AppLockGate({
    super.key,
    required this.child,
    this.navigatorKey,
    this.requireSessionCheck = false,
  });

  final Widget child;
  final GlobalKey<NavigatorState>? navigatorKey;
  final bool requireSessionCheck;

  static final ValueNotifier<bool> sessionActiveNotifier =
      ValueNotifier<bool>(false);
  static bool _skipNextSessionLock = false;
  static int _suppressionDepth = 0;

  static void suppressNextSessionLock() {
    _skipNextSessionLock = true;
  }

  static void setSessionActive(bool active, {bool skipImmediateLock = false}) {
    if (active && skipImmediateLock) {
      _skipNextSessionLock = true;
    }
    if (!active) {
      _skipNextSessionLock = false;
    }
    if (sessionActiveNotifier.value != active) {
      sessionActiveNotifier.value = active;
    }
  }

  /// Temporarily suppresses pause-triggered auto-lock while opening external
  /// OS pickers, share sheets, or dialing intents.
  static Future<T> runWithoutLock<T>(Future<T> Function() action) async {
    _suppressionDepth++;
    try {
      return await action();
    } finally {
      if (_suppressionDepth > 0) {
        _suppressionDepth--;
      }
    }
  }

  @override
  State<AppLockGate> createState() => _AppLockGateState();
}

class _AppLockGateState extends State<AppLockGate>
    with WidgetsBindingObserver {
  final LocalAuthentication _localAuth = LocalAuthentication();

  bool _isLocked = true;
  bool _isChecking = true;
  bool _isAuthenticating = false;
  bool _lockPending = false;
  String? _errorMessage;

  bool get _isSessionActive =>
      !widget.requireSessionCheck || AppLockGate.sessionActiveNotifier.value;

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addObserver(this);
    if (widget.requireSessionCheck) {
      AppLockGate.sessionActiveNotifier.addListener(_onSessionChanged);
      if (!AppLockGate.sessionActiveNotifier.value) {
        _isLocked = false;
        _isChecking = false;
      }
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_isSessionActive) {
        if (widget.requireSessionCheck && AppLockGate._skipNextSessionLock) {
          AppLockGate._skipNextSessionLock = false;
          if (mounted) {
            setState(() {
              _isLocked = false;
              _isChecking = false;
            });
          }
          return;
        }
        _checkProtectionAndAuthenticate();
      }
    });
  }

  @override
  void dispose() {
    if (widget.requireSessionCheck) {
      AppLockGate.sessionActiveNotifier.removeListener(_onSessionChanged);
    }
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _onSessionChanged() {
    if (!mounted) return;
    if (!AppLockGate.sessionActiveNotifier.value) {
      _lockPending = false;
      setState(() {
        _isLocked = false;
        _isChecking = false;
        _errorMessage = null;
      });
      return;
    }
    if (AppLockGate._skipNextSessionLock) {
      AppLockGate._skipNextSessionLock = false;
      setState(() {
        _isLocked = false;
        _isChecking = false;
        _errorMessage = null;
      });
      return;
    }
    _checkProtectionAndAuthenticate();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_isSessionActive) return;

    if (state == AppLifecycleState.paused) {
      if (!_isAuthenticating && AppLockGate._suppressionDepth == 0) {
        _lockPending = true;
      }
      return;
    }

    if (state == AppLifecycleState.resumed && _lockPending) {
      _lockPending = false;
      if (_isAuthenticating || AppLockGate._suppressionDepth > 0) return;

      _checkProtectionAndAuthenticate();
    }
  }

  Future<void> _checkProtectionAndAuthenticate() async {
    if (!mounted || _isAuthenticating || !_isSessionActive) return;

    setState(() {
      _isChecking = true;
      _errorMessage = null;
    });

    try {
      final preferences = await SharedPreferences.getInstance();

      final protectionEnabled =
          preferences.getBool('security_login_protection') ?? true;

      if (!mounted || !_isSessionActive) return;

      if (!protectionEnabled) {
        setState(() {
          _isLocked = false;
          _isChecking = false;
        });
        return;
      }

      setState(() {
        _isLocked = true;
        _isChecking = false;
      });

      await _authenticateDevice();
    } catch (error) {
      if (!mounted) return;

      setState(() {
        _isLocked = true;
        _isChecking = false;
        _errorMessage =
            'Unable to verify security settings. Please try again.';
      });

      debugPrint('App lock settings check failed: $error');
    }
  }

  Future<void> _authenticateDevice() async {
    if (!mounted || _isAuthenticating || !_isSessionActive) return;

    setState(() {
      _isAuthenticating = true;
      _isLocked = true;
      _errorMessage = null;
    });

    try {
      final supported = await _localAuth.isDeviceSupported();

      if (!mounted) return;

      // Unlock gracefully if this device or OS has no screen lock or biometrics
      // configured, avoiding permanent lockout with no route back to Settings.
      if (!supported) {
        setState(() {
          _isLocked = false;
          _isChecking = false;
          _errorMessage = null;
        });
        return;
      }

      final authenticated = await _localAuth.authenticate(
        localizedReason:
            'Authenticate to access PS Tax Consultancy',
        biometricOnly: false,
        persistAcrossBackgrounding: true,
      );

      if (!mounted) return;

      final preferences = await SharedPreferences.getInstance();
      final protectionEnabled =
          preferences.getBool('security_login_protection') ?? true;

      if (!mounted) return;

      setState(() {
        _isLocked = _isSessionActive && protectionEnabled && !authenticated;
        _errorMessage = authenticated
            ? null
            : 'Authentication was not completed. Please try again.';
      });
    } catch (error) {
      if (!mounted) return;

      setState(() {
        _isLocked = true;
        _errorMessage =
            'Authentication failed. Check your device security and try again.';
      });

      debugPrint('App lock authentication failed: $error');
    } finally {
      if (mounted) {
        setState(() {
          _isAuthenticating = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final showOverlay = _isSessionActive && _isLocked;
    return Stack(
      children: [
        AbsorbPointer(
          absorbing: showOverlay,
          child: ExcludeFocus(
            excluding: showOverlay,
            child: widget.child,
          ),
        ),
        if (showOverlay)
          Positioned.fill(
            child: _buildLockOverlay(),
          ),
      ],
    );
  }

  Widget _buildLockOverlay() {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final onSurface = theme.colorScheme.onSurface;
    final muted = onSurface.withValues(alpha: 0.65);
    final accent = isDark ? AppColors.sapphireBright : const Color(0xFF0F172A);
    final btnBg = isDark ? AppColors.sapphire : const Color(0xFF0F172A);

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    width: 100,
                    height: 100,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.1),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: theme.dividerColor,
                        width: 1.5,
                      ),
                    ),
                    child: Icon(
                      Icons.lock_rounded,
                      size: 52,
                      color: accent,
                    ),
                  ),
                const SizedBox(height: 24),
                Text(
                  'PS Tax Consultancy',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 23,
                    fontWeight: FontWeight.bold,
                    color: onSurface,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  'Authenticate to unlock the app',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 15,
                    color: muted,
                  ),
                ),
                if (_isChecking || _isAuthenticating) ...[
                  const SizedBox(height: 24),
                  CircularProgressIndicator(
                    color: accent,
                  ),
                ],
                if (_errorMessage != null) ...[
                  const SizedBox(height: 20),
                  Text(
                    _errorMessage!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: AppColors.crimson,
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                    ),
                  ),
                ],
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: ElevatedButton.icon(
                    onPressed: _isChecking || _isAuthenticating
                        ? null
                        : _checkProtectionAndAuthenticate,
                    icon: const Icon(Icons.fingerprint),
                    label: const Text('UNLOCK APP'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: btnBg,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                TextButton.icon(
                  onPressed: () async {
                    try {
                      FirestoreSyncService.instance.cancelListeners();
                      if (Firebase.apps.isNotEmpty) {
                        await FirebaseAuth.instance.signOut();
                      }
                      final preferences = await SharedPreferences.getInstance();
                      await preferences.setBool('is_offline_mode', false);
                      await preferences.setBool('is_logged_in', false);
                      await preferences.remove('logged_in_email');
                      AppLockGate.setSessionActive(false);
                      if (!mounted) return;
                      setState(() {
                        _isLocked = false;
                        _isChecking = false;
                        _errorMessage = null;
                      });
                      final navigator = widget.navigatorKey?.currentState ??
                          (mounted ? Navigator.maybeOf(context) : null);
                      navigator?.pushAndRemoveUntil(
                        MaterialPageRoute(
                          builder: (_) => LoginScreen(
                            isFirebaseAvailable: Firebase.apps.isNotEmpty,
                          ),
                        ),
                        (route) => false,
                      );
                    } catch (e) {
                      if (!mounted) return;
                      setState(() {
                        _errorMessage = 'Sign out failed: $e';
                      });
                    }
                  },
                  icon: const Icon(Icons.logout_rounded, size: 16),
                  label: Text(
                    'Sign Out / Switch Account',
                    style: TextStyle(fontSize: 12, color: muted),
                  ),
                ),
              ],
            ),
            ),
          ),
        ),
      ),
    );
  }
}