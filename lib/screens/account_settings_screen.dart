import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

class AccountSettingsScreen extends StatefulWidget {
  const AccountSettingsScreen({super.key});

  @override
  State<AccountSettingsScreen> createState() =>
      _AccountSettingsScreenState();
}

class _AccountSettingsScreenState
    extends State<AccountSettingsScreen> {
  static const Color primaryRed = Color(0xFF0F172A);
  static const Color darkBlack = Color(0xFF0F172A);
  static const Color background = Color(0xFFF8FAFC);

  final TextEditingController currentPasswordController =
      TextEditingController();
  final TextEditingController newPasswordController =
      TextEditingController();
  final TextEditingController confirmPasswordController =
      TextEditingController();

  bool obscureCurrentPassword = true;
  bool obscureNewPassword = true;
  bool obscureConfirmPassword = true;
  bool allowPasswordVisibilityToggle = true;
  bool isLoading = true;
  bool isSaving = false;

  String? _cloudEmail;
  String? _cloudUid;
  bool _isFirebaseSignedIn = false;

  @override
  void initState() {
    super.initState();
    _loadAccount();
  }

  @override
  void dispose() {
    currentPasswordController.dispose();
    newPasswordController.dispose();
    confirmPasswordController.dispose();
    super.dispose();
  }

  Future<void> _loadAccount() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      final visibilityEnabled =
          preferences.getBool('security_password_visibility') ?? true;
      final user =
          Firebase.apps.isNotEmpty ? FirebaseAuth.instance.currentUser : null;
      final savedEmail = preferences.getString('logged_in_email');

      if (!mounted) return;

      setState(() {
        _isFirebaseSignedIn = user != null;
        _cloudEmail = user?.email ?? savedEmail;
        _cloudUid = user?.uid;
        allowPasswordVisibilityToggle = visibilityEnabled;
        if (!visibilityEnabled) {
          obscureCurrentPassword = true;
          obscureNewPassword = true;
          obscureConfirmPassword = true;
        }
        isLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => isLoading = false);
    }
  }

  Future<void> _updateCloudPassword() async {
    if (Firebase.apps.isEmpty || FirebaseAuth.instance.currentUser == null) {
      _showMessage(
        'Sign in with your Cloud account online to change your password.',
      );
      return;
    }

    final user = FirebaseAuth.instance.currentUser!;
    final email = user.email ?? _cloudEmail ?? '';
    final currentPassword = currentPasswordController.text;
    final newPassword = newPasswordController.text;
    final confirmPassword = confirmPasswordController.text;

    if (email.isEmpty) {
      _showMessage('No email is linked to this Cloud account.');
      return;
    }
    if (currentPassword.isEmpty) {
      _showMessage('Please enter your current Cloud password.');
      return;
    }
    if (newPassword.length < 6) {
      _showMessage('New password must be at least 6 characters.');
      return;
    }
    if (newPassword != confirmPassword) {
      _showMessage('New password and confirm password do not match.');
      return;
    }

    setState(() => isSaving = true);
    try {
      final cred = EmailAuthProvider.credential(
        email: email,
        password: currentPassword,
      );
      await user.reauthenticateWithCredential(cred);
      await user.updatePassword(newPassword);

      if (!mounted) return;
      currentPasswordController.clear();
      newPasswordController.clear();
      confirmPasswordController.clear();
      _showMessage(
        'Cloud password updated! Use your new password on all Android & Windows devices.',
      );
    } on FirebaseAuthException catch (e) {
      if (!mounted) return;
      switch (e.code) {
        case 'wrong-password':
        case 'invalid-credential':
          _showMessage('Current password is incorrect.');
          break;
        case 'weak-password':
          _showMessage('Choose a stronger password (at least 6 characters).');
          break;
        case 'requires-recent-login':
          _showMessage('Please sign out and sign in again before updating.');
          break;
        default:
          _showMessage('Unable to update password (${e.code}).');
      }
    } catch (e) {
      if (!mounted) return;
      _showMessage('Password update failed: $e');
    } finally {
      if (mounted) {
        setState(() => isSaving = false);
      }
    }
  }

  Future<void> _sendPasswordResetEmail() async {
    final email = _cloudEmail?.trim() ?? '';
    if (Firebase.apps.isEmpty || email.isEmpty) {
      _showMessage('Connect to Cloud with an email address first.');
      return;
    }
    setState(() => isSaving = true);
    try {
      await FirebaseAuth.instance.sendPasswordResetEmail(email: email);
      if (!mounted) return;
      _showMessage('Password reset email sent to $email.');
    } catch (e) {
      if (!mounted) return;
      _showMessage('Unable to send reset email: $e');
    } finally {
      if (mounted) setState(() => isSaving = false);
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  InputDecoration _inputDecoration({
    required String hint,
    required IconData icon,
    Widget? suffixIcon,
  }) {
    return InputDecoration(
      hintText: hint,
      prefixIcon: Icon(icon),
      suffixIcon: suffixIcon,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(
          color: Colors.grey.shade300,
        ),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(
          color: primaryRed,
          width: 1.5,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: background,
      appBar: AppBar(
        title: const Text(
          'Cloud Account Credentials',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        backgroundColor: Colors.white,
        foregroundColor: darkBlack,
        elevation: 0,
      ),
      body: isLoading
          ? const Center(child: CircularProgressIndicator())
          : SafeArea(
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 680),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      children: [
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(20),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(22),
                            border: Border.all(color: Colors.grey.shade300),
                          ),
                          child: Column(
                            children: [
                              Container(
                                width: 68,
                                height: 68,
                                decoration: BoxDecoration(
                                  color: primaryRed.withValues(alpha: 0.10),
                                  shape: BoxShape.circle,
                                ),
                                child: Icon(
                                  _isFirebaseSignedIn
                                      ? Icons.verified_user_rounded
                                      : Icons.cloud_off_rounded,
                                  size: 34,
                                  color: primaryRed,
                                ),
                              ),
                              const SizedBox(height: 12),
                              Text(
                                _cloudEmail?.isNotEmpty == true
                                    ? _cloudEmail!
                                    : 'Not Signed In to Cloud',
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                  color: darkBlack,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                _isFirebaseSignedIn
                                    ? 'Active Multi-Device Cloud Account${_cloudUid != null ? ' • UID: ${_cloudUid!.substring(0, _cloudUid!.length > 8 ? 8 : _cloudUid!.length)}...' : ''}'
                                    : 'Sign in with your Email & Password on Login screen to sync across devices.',
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Colors.black54,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(18),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF1F5F9),
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(color: const Color(0xFFE2E8F0)),
                          ),
                          child: const Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(Icons.devices_rounded, color: primaryRed),
                              SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  'Use the same Email ID and Password when signing in on Windows or another Android phone. Customers, invoices, TDS payments, expenses, catalog items, compliance filings, retainers, firms, profile, bank details, settings, and branding assets sync automatically via Cloud.',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: Colors.black87,
                                    height: 1.45,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (_isFirebaseSignedIn) ...[
                          const SizedBox(height: 18),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(20),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(22),
                              border: Border.all(color: Colors.grey.shade300),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Current Password',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.bold,
                                    color: darkBlack,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                TextField(
                                  controller: currentPasswordController,
                                  obscureText: obscureCurrentPassword,
                                  textInputAction: TextInputAction.next,
                                  decoration: _inputDecoration(
                                    hint: 'Enter current Cloud password',
                                    icon: Icons.lock_outline_rounded,
                                    suffixIcon: allowPasswordVisibilityToggle
                                        ? IconButton(
                                            onPressed: () {
                                              setState(() {
                                                obscureCurrentPassword =
                                                    !obscureCurrentPassword;
                                              });
                                            },
                                            icon: Icon(
                                              obscureCurrentPassword
                                                  ? Icons.visibility_outlined
                                                  : Icons.visibility_off_outlined,
                                            ),
                                          )
                                        : null,
                                  ),
                                ),
                                const SizedBox(height: 18),
                                const Text(
                                  'New Password (min 6 chars)',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.bold,
                                    color: darkBlack,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                TextField(
                                  controller: newPasswordController,
                                  obscureText: obscureNewPassword,
                                  textInputAction: TextInputAction.next,
                                  decoration: _inputDecoration(
                                    hint: 'Enter new password',
                                    icon: Icons.vpn_key_outlined,
                                    suffixIcon: allowPasswordVisibilityToggle
                                        ? IconButton(
                                            onPressed: () {
                                              setState(() {
                                                obscureNewPassword =
                                                    !obscureNewPassword;
                                              });
                                            },
                                            icon: Icon(
                                              obscureNewPassword
                                                  ? Icons.visibility_outlined
                                                  : Icons.visibility_off_outlined,
                                            ),
                                          )
                                        : null,
                                  ),
                                ),
                                const SizedBox(height: 18),
                                const Text(
                                  'Confirm New Password',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.bold,
                                    color: darkBlack,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                TextField(
                                  controller: confirmPasswordController,
                                  obscureText: obscureConfirmPassword,
                                  textInputAction: TextInputAction.done,
                                  decoration: _inputDecoration(
                                    hint: 'Re-enter new password',
                                    icon: Icons.lock_reset_rounded,
                                    suffixIcon: allowPasswordVisibilityToggle
                                        ? IconButton(
                                            onPressed: () {
                                              setState(() {
                                                obscureConfirmPassword =
                                                    !obscureConfirmPassword;
                                              });
                                            },
                                            icon: Icon(
                                              obscureConfirmPassword
                                                  ? Icons.visibility_outlined
                                                  : Icons.visibility_off_outlined,
                                            ),
                                          )
                                        : null,
                                  ),
                                ),
                                const SizedBox(height: 22),
                                SizedBox(
                                  width: double.infinity,
                                  height: 50,
                                  child: ElevatedButton.icon(
                                    onPressed: isSaving ? null : _updateCloudPassword,
                                    icon: isSaving
                                        ? const SizedBox(
                                            width: 20,
                                            height: 20,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2.3,
                                              color: Colors.white,
                                            ),
                                          )
                                        : const Icon(Icons.save_rounded),
                                    label: Text(
                                      isSaving
                                          ? 'UPDATING...'
                                          : 'UPDATE CLOUD PASSWORD',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: primaryRed,
                                      foregroundColor: Colors.white,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(14),
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 12),
                                SizedBox(
                                  width: double.infinity,
                                  height: 46,
                                  child: OutlinedButton.icon(
                                    onPressed:
                                        isSaving ? null : _sendPasswordResetEmail,
                                    icon: const Icon(Icons.email_outlined),
                                    label: const Text(
                                      'SEND PASSWORD RESET EMAIL',
                                      style: TextStyle(fontWeight: FontWeight.bold),
                                    ),
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: primaryRed,
                                      side: const BorderSide(color: primaryRed),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(14),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}
