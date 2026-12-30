import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'account_settings_screen.dart';
import 'backup_restore_screen.dart';
import 'cloud_sync_settings_screen.dart';
import 'bank_details_screen.dart';
import 'business_profile_screen.dart';
import 'data_management_screen.dart';
import 'invoice_settings_screen.dart';
import 'login_screen.dart';
import 'notification_settings_screen.dart';
import 'payment_settings_screen.dart';
import 'pdf_invoice_design_settings_screen.dart';
import 'security_settings_screen.dart';
import 'service_settings_screen.dart';
import 'staff_audit_screen.dart';
import 'terms_conditions_settings_screen.dart';
import '../database/database_helper.dart';
import '../services/app_update_service.dart';
import '../services/firestore_sync_service.dart';
import '../utils/app_strings.dart';
import '../widgets/app_lock_gate.dart';
import '../theme/app_theme.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  // Monochrome MNC Executive Palette
  static const Color primaryRed = Color(0xFF0F172A); // Obsidian Midnight
  static const Color darkSlate = Color(0xFF0F172A); // Midnight Slate
  static const Color goldAccent = AppColors.champagneGold; // Champagne Gold Accent

  String businessName = 'PS Tax Consultancy';
  String ownerName = '';
  String mobile = '';
  String email = '';
  String address = '';
  String gstin = '';
  String pan = '';

  bool isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadBusinessDetails();
    FirestoreSyncService.instance.syncEventNotifier.addListener(_onRemoteSync);
  }

  void _onRemoteSync() {
    if (mounted) _loadBusinessDetails();
  }

  @override
  void dispose() {
    FirestoreSyncService.instance.syncEventNotifier
        .removeListener(_onRemoteSync);
    super.dispose();
  }

  Future<void> _loadBusinessDetails() async {
    try {
      final preferences = await SharedPreferences.getInstance();

      if (!mounted) return;

      setState(() {
        businessName =
            preferences.getString('business_name') ?? 'PS Tax Consultancy';
        ownerName = preferences.getString('owner_name') ?? 'Tax Consultant';
        mobile = preferences.getString('business_mobile') ??
            preferences.getString('mobile') ??
            '7339533148';
        email = preferences.getString('business_email') ??
            preferences.getString('email') ??
            'pstaxconsultancyoffice@gmail.com';
        address = preferences.getString('business_address') ??
            preferences.getString('address') ??
            'V.V complex, Sendurai 621714';
        gstin = preferences.getString('business_gstin') ??
            preferences.getString('gstin') ??
            '';
        pan = preferences.getString('business_pan') ??
            preferences.getString('pan') ??
            '';
        isLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => isLoading = false);
    }
  }

  Future<bool> _ensureSettingsEditAllowed() async {
    final ok = await DatabaseHelper.instance.canActiveStaffEditSettings();
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Settings editing is disabled for the current Staff role.'),
          backgroundColor: AppColors.crimson,
        ),
      );
    }
    return ok;
  }

  Future<void> _openAccountSettings() async {
    if (!await _ensureSettingsEditAllowed() || !mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const AccountSettingsScreen()),
    );
    if (!mounted) return;
    await _loadBusinessDetails();
  }

  Future<void> _openBusinessProfile() async {
    if (!await _ensureSettingsEditAllowed() || !mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const BusinessProfileScreen()),
    );
    if (!mounted) return;
    await _loadBusinessDetails();
  }

  Future<void> _openBankDetails() async {
    if (!await _ensureSettingsEditAllowed() || !mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const BankDetailsScreen()),
    );
  }

  Future<void> _openServices() async {
    if (!await _ensureSettingsEditAllowed() || !mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const ServiceSettingsScreen()),
    );
  }

  Future<void> _openInvoiceSettings() async {
    if (!await _ensureSettingsEditAllowed() || !mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const InvoiceSettingsScreen()),
    );
  }

  Future<void> _openSecuritySettings() async {
    if (!await _ensureSettingsEditAllowed() || !mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const SecuritySettingsScreen()),
    );
  }

  Future<void> _openPaymentSettings() async {
    if (!await _ensureSettingsEditAllowed() || !mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const PaymentSettingsScreen()),
    );
  }

  Future<void> _openPdfInvoiceDesignSettings() async {
    if (!await _ensureSettingsEditAllowed() || !mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const PdfInvoiceDesignSettingsScreen()),
    );
  }

  Future<void> _openTermsConditionsSettings() async {
    if (!await _ensureSettingsEditAllowed() || !mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const TermsConditionsSettingsScreen()),
    );
  }

  Future<void> _openBackupRestore() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const BackupRestoreScreen()),
    );
    if (!mounted) return;
    await _loadBusinessDetails();
  }

  Future<void> _openDataManagement() async {
    if (!await _ensureSettingsEditAllowed() || !mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const DataManagementScreen()),
    );
  }

  Future<void> _checkUpdatesManual() async {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Checking for updates...')),
    );
    final info = await AppUpdateService.checkForUpdate(respectDismissed: false);
    if (!mounted) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    if (info == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('You are running the latest version (v${AppUpdateService.currentVersion}).'),
          backgroundColor: AppColors.emerald,
        ),
      );
      return;
    }
    final open = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Update Available (${info.versionTag})'),
        content: Text(
          '${info.releaseTitle}\n\n${info.releaseNotes.isNotEmpty ? info.releaseNotes : 'Tap Download to install the latest release.'}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Later'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.obsidian,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Download Update'),
          ),
        ],
      ),
    );
    if (open == true && mounted) {
      await AppUpdateService.openDownload(context, info);
    }
  }

  Future<void> _openCloudSyncSettings() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const CloudSyncSettingsScreen()),
    );
  }

  Future<void> _logout() async {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final btnBg = isDark ? AppColors.sapphire : primaryRed;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Row(
          children: [
            Icon(
              Icons.logout_rounded,
              color: isDark ? AppColors.crimson : primaryRed,
              size: 24,
            ),
            const SizedBox(width: 10),
            const Text(
              'Sign Out Session',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
            ),
          ],
        ),
        content: const Text(
          'Are you sure you want to sign out from this device? Local records remain safely backed up.',
          style: TextStyle(fontSize: 13.5, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('CANCEL', style: TextStyle(color: Colors.grey)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: btnBg,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            ),
            child: const Text('SIGN OUT', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    try {
      try {
        FirestoreSyncService.instance.cancelListeners();
      } catch (_) {}

      final firebaseReady = Firebase.apps.isNotEmpty;
      if (firebaseReady) {
        await FirebaseAuth.instance.signOut();
      }

      final preferences = await SharedPreferences.getInstance();
      await preferences.setBool('is_offline_mode', false);
      await preferences.setBool('is_logged_in', false);
      await preferences.remove('logged_in_email');
      AppLockGate.setSessionActive(false);

      if (!mounted) return;

      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(
          builder: (_) => LoginScreen(isFirebaseAvailable: firebaseReady),
        ),
        (route) => false,
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to logout: $error'),
          backgroundColor: primaryRed,
        ),
      );
    }
  }

  void _showAbout() {
    showAboutDialog(
      context: context,
      applicationName: 'PS Tax Consultancy Enterprise ERP',
      applicationVersion: 'v${AppUpdateService.currentVersion} (Enterprise Edition)',
      applicationIcon: Container(
        width: 52,
        height: 52,
        decoration: BoxDecoration(
          color: const Color(0xFF1E293B),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: goldAccent.withValues(alpha: 0.65), width: 1.2),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.25),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Image.asset(
            'assets/images/logo.png',
            fit: BoxFit.cover,
            errorBuilder: (context, error, stackTrace) => const Icon(
              Icons.account_balance_rounded,
              color: goldAccent,
              size: 32,
            ),
          ),
        ),
      ),
      children: [
        const Text(
          'MNC Standard Corporate Tax Advisory & Chartered Accounts Platform.',
          style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
        ),
        const SizedBox(height: 8),
        Text(
          'Integrated Invoicing, GSTR-1 Compliance, Digital Signatures (DSC), '
          'Festival Greetings Studio, and Real-Time Cloud Synchronization.',
          style: TextStyle(
            fontSize: 12,
            color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.85),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          '• Office: ${address.isNotEmpty ? address : 'V.V complex, Sendurai 621714'}\n'
          '• Support Phone: ${mobile.isNotEmpty ? mobile : '+91 7339533148'}\n'
          '• Email: ${email.isNotEmpty ? email : 'pstaxconsultancyoffice@gmail.com'}',
          style: TextStyle(
            fontSize: 11,
            color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.65),
            height: 1.5,
          ),
        ),
      ],
    );
  }

  // ============================================================
  // MNC EXECUTIVE PROFILE BANNER
  // ============================================================
  Widget _buildMncExecutiveProfileCard() {
    final displayName =
        businessName.trim().isEmpty ? 'PS Tax Consultancy' : businessName.trim();
    final effectiveOwner =
        ownerName.trim().isEmpty ? 'Tax Consultant & Advisor' : ownerName.trim();

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 24),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF0F172A), Color(0xFF1E293B)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: const Color(0xFF334155), width: 1.2),
        boxShadow: [
          BoxShadow(
            color: darkSlate.withValues(alpha: 0.25),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Stack(
        children: [
          // Background subtle watermarked logo icon
          Positioned(
            right: -15,
            bottom: -20,
            child: Opacity(
              opacity: 0.05,
              child: const Icon(
                Icons.account_balance_rounded,
                size: 150,
                color: Colors.white,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Top Badge Row
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: primaryRed.withValues(alpha: 0.25),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: primaryRed.withValues(alpha: 0.6),
                          width: 1.0,
                        ),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.verified_rounded, color: goldAccent, size: 13),
                          SizedBox(width: 5),
                          Text(
                            'ENTERPRISE ERP PROFILE',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 9.5,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.8,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Spacer(),
                    ValueListenableBuilder<SyncState>(
                      valueListenable: FirestoreSyncService.instance.stateNotifier,
                      builder: (context, syncState, _) {
                        final hasCloudUser = Firebase.apps.isNotEmpty &&
                            FirebaseAuth.instance.currentUser != null;
                        final isSyncing =
                            hasCloudUser && syncState == SyncState.syncing;
                        final isError =
                            hasCloudUser && syncState == SyncState.error;
                        final Color borderColor;
                        final Color dotColor;
                        final String statusLabel;
                        if (!hasCloudUser) {
                          borderColor = Colors.amber.withValues(alpha: 0.45);
                          dotColor = Colors.amberAccent;
                          statusLabel = 'Offline / Local Only';
                        } else if (isSyncing) {
                          borderColor = Colors.blueAccent.withValues(alpha: 0.5);
                          dotColor = Colors.blueAccent;
                          statusLabel = 'Syncing...';
                        } else if (isError) {
                          borderColor = Colors.orange.withValues(alpha: 0.4);
                          dotColor = Colors.orangeAccent;
                          statusLabel = 'Cloud Offline';
                        } else {
                          borderColor = Colors.green.withValues(alpha: 0.4);
                          dotColor = const Color(0xFF10B981);
                          statusLabel = 'Cloud Online';
                        }
                        return Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: borderColor),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 7,
                                height: 7,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: dotColor,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                statusLabel,
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // Main Identity Row
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    // Official Logo Tile
                    Container(
                      width: 62,
                      height: 62,
                      decoration: BoxDecoration(
                        color: const Color(0xFF1E293B),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: goldAccent, width: 1.5),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.35),
                            blurRadius: 10,
                            offset: const Offset(0, 3),
                          ),
                        ],
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(14),
                        child: Image.asset(
                          'assets/images/logo.png',
                          fit: BoxFit.cover,
                          errorBuilder: (context, error, stackTrace) => const Icon(
                            Icons.business_center_rounded,
                            color: goldAccent,
                            size: 32,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 15),

                    // Titles
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 19,
                              fontWeight: FontWeight.w900,
                              letterSpacing: -0.3,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            effectiveOwner,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: goldAccent,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            'GST • Income Tax • Audit • Corporate Accounts',
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.65),
                              fontSize: 10.5,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 16),
                const Divider(color: Color(0xFF334155), height: 1),
                const SizedBox(height: 14),

                // Contact & Reg Metadata Chips
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    if (mobile.isNotEmpty)
                      _profileMetaChip(Icons.phone_rounded, mobile),
                    if (email.isNotEmpty)
                      _profileMetaChip(Icons.mail_outline_rounded, email),
                    if (gstin.isNotEmpty)
                      _profileMetaChip(Icons.verified_user_outlined, 'GSTIN: $gstin'),
                    if (pan.isNotEmpty)
                      _profileMetaChip(Icons.badge_outlined, 'PAN: $pan'),
                  ],
                ),

                const SizedBox(height: 14),

                // Quick Edit Profile Action
                SizedBox(
                  width: double.infinity,
                  height: 38,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: BorderSide(color: Colors.white.withValues(alpha: 0.25)),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                    ),
                    icon: const Icon(Icons.edit_note_rounded, size: 18, color: goldAccent),
                    label: const Text(
                      'Manage Business Profile & Office Details',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                    ),
                    onPressed: _openBusinessProfile,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _profileMetaChip(IconData icon, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4.5),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: Colors.white70),
          const SizedBox(width: 5),
          Text(
            label,
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  // ============================================================
  // CORPORATE GROUP CONTAINER
  // ============================================================
  Widget _buildCorporateGroup({
    required String title,
    required String subtitle,
    required List<Widget> items,
    IconData sectionIcon = Icons.layers_rounded,
    String? badgeLabel,
  }) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 24),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        color: theme.cardColor,
        border: Border.all(
          color: theme.dividerColor,
          width: 1.15,
        ),
        boxShadow: [
          BoxShadow(
            color: darkSlate.withValues(alpha: 0.05),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(19),
        child: Column(
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  colors: [Color(0xFF090D16), Color(0xFF0F172A), Color(0xFF1E293B)],
                  stops: [0.0, 0.6, 1.0],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.18),
                      ),
                    ),
                    child: Icon(sectionIcon, color: Colors.white, size: 19),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                title.toUpperCase(),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w900,
                                  color: Colors.white,
                                  letterSpacing: 0.85,
                                ),
                              ),
                            ),
                            if (badgeLabel != null) ...[
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2.5,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.22),
                                  ),
                                ),
                                child: Text(
                                  badgeLabel,
                                  style: const TextStyle(
                                    fontSize: 9,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFFE2E8F0),
                                    letterSpacing: 0.5,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            color: Colors.white.withValues(alpha: 0.65),
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: items.length,
              separatorBuilder: (context, index) => Divider(
                height: 1,
                thickness: 0.8,
                indent: 72,
                color: theme.dividerColor.withValues(alpha: 0.6),
              ),
              itemBuilder: (_, index) => items[index],
            ),
          ],
        ),
      ),
    );
  }

  Widget _corporateTile({
    required IconData icon,
    required Color iconColor,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
    Widget? trailingWidget,
  }) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final onSurface = theme.colorScheme.onSurface;
    final effectiveIconColor =
        (isDark && iconColor == AppColors.obsidian)
            ? AppColors.sapphireBright
            : iconColor;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13.5),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: effectiveIconColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: effectiveIconColor.withValues(alpha: 0.24),
                  ),
                ),
                child: Icon(icon, color: effectiveIconColor, size: 20),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                        color: onSurface,
                        letterSpacing: -0.2,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: onSurface.withValues(alpha: 0.65),
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              trailingWidget ??
                  Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: theme.scaffoldBackgroundColor,
                      shape: BoxShape.circle,
                      border: Border.all(color: theme.dividerColor),
                    ),
                    child: Icon(
                      Icons.chevron_right_rounded,
                      color: onSurface.withValues(alpha: 0.7),
                      size: 18,
                    ),
                  ),
            ],
          ),
        ),
      ),
    );
  }

  // ============================================================
  // BUILD METHOD
  // ============================================================
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final onSurface = theme.colorScheme.onSurface;
    return ValueListenableBuilder<String>(
      valueListenable: AppStrings.locale,
      builder: (context, _, _) => Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              AppStrings.screenSettings,
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 18,
                letterSpacing: -0.3,
              ),
            ),
            Text(
              AppStrings.t(
                'PS Tax Consultancy • Office & Accounting Engine',
                'PS Tax Consultancy • அலுவலகம் & கணக்கு அமைப்புகள்',
              ),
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
        actions: [
          IconButton(
            tooltip: 'Refresh configuration',
            onPressed: _loadBusinessDetails,
            icon: const Icon(Icons.refresh_rounded, size: 22),
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 960),
            child: RefreshIndicator(
              color: theme.colorScheme.primary,
              onRefresh: _loadBusinessDetails,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 18, 16, 30),
            children: [
              // 1. EXECUTIVE MNC CORPORATE BANNER
              _buildMncExecutiveProfileCard(),

              // 2. CORPORATE IDENTITY & FINANCIAL ACCOUNTS
              _buildCorporateGroup(
                title: 'Corporate Profile & Financials',
                subtitle: 'Tax entity identity, payout accounts & service tariffs',
                sectionIcon: Icons.account_balance_rounded,
                badgeLabel: 'FINANCE',
                items: [
                  _corporateTile(
                    icon: Icons.business_rounded,
                    iconColor: AppColors.obsidian,
                    title: 'Business Profile & Tax Registration',
                    subtitle: 'Legal entity name, GSTIN, PAN, and office address',
                    onTap: _openBusinessProfile,
                  ),
                  _corporateTile(
                    icon: Icons.account_balance_rounded,
                    iconColor: AppColors.sapphire,
                    title: 'Bank Accounts & Settlement Details',
                    subtitle: 'IFSC, account numbers, and customer payout QR codes',
                    onTap: _openBankDetails,
                  ),
                  _corporateTile(
                    icon: Icons.receipt_long_rounded,
                    iconColor: AppColors.emerald,
                    title: 'Service Catalogue & Tariff Pricing',
                    subtitle: 'Consultancy fees, GST filing packages, and custom tariffs',
                    onTap: _openServices,
                  ),
                  _corporateTile(
                    icon: Icons.payments_rounded,
                    iconColor: AppColors.amber,
                    title: 'Payment Modes & Collection Rules',
                    subtitle: 'UPI, bank transfer, cash settlement, and receipt defaults',
                    onTap: _openPaymentSettings,
                  ),
                ],
              ),

              // 3. INVOICING & DOCUMENT STUDIO
              _buildCorporateGroup(
                title: 'Invoicing & Document Engine',
                subtitle: 'MNC letterhead, GST billing numbering & PDF design studio',
                sectionIcon: Icons.description_rounded,
                badgeLabel: 'STUDIO',
                items: [
                  _corporateTile(
                    icon: Icons.confirmation_number_outlined,
                    iconColor: AppColors.sapphire,
                    title: 'Invoice Numbering & Defaults',
                    subtitle: 'Custom prefix (PSTAX/24-25/001), terms, and auto-increment',
                    onTap: _openInvoiceSettings,
                  ),
                  _corporateTile(
                    icon: Icons.picture_as_pdf_rounded,
                    iconColor: AppColors.crimson,
                    title: 'PDF Letterhead & Invoice Studio',
                    subtitle: 'Corporate header styles, official logo, and print layouts',
                    onTap: _openPdfInvoiceDesignSettings,
                  ),
                  _corporateTile(
                    icon: Icons.article_outlined,
                    iconColor: AppColors.slate,
                    title: 'Terms, Conditions & Disclaimers',
                    subtitle: 'Statutory declarations, payment terms, and notes',
                    onTap: _openTermsConditionsSettings,
                  ),
                ],
              ),

              // 4. CLOUD INFRASTRUCTURE & SECURITY
              _buildCorporateGroup(
                title: 'Cloud Infrastructure & Security',
                subtitle: 'Real-time synchronization, PIN authentication & backups',
                sectionIcon: Icons.shield_rounded,
                badgeLabel: 'SECURITY',
                items: [
                  _corporateTile(
                    icon: Icons.cloud_sync_rounded,
                    iconColor: AppColors.emerald,
                    title: 'Real-Time Cloud Synchronization',
                    subtitle: 'Firestore live link, offline queues, and instant sync',
                    onTap: _openCloudSyncSettings,
                  ),
                  _corporateTile(
                    icon: Icons.lock_outline_rounded,
                    iconColor: AppColors.sapphire,
                    title: 'Security & Biometric Access Control',
                    subtitle: 'Passcode protection, biometric login, and security policies',
                    onTap: _openSecuritySettings,
                  ),
                  _corporateTile(
                    icon: Icons.cloud_download_outlined,
                    iconColor: AppColors.obsidian,
                    title: 'Backup, Snapshot & Migration',
                    subtitle: 'Full encrypted SQLite backup and instant restore',
                    onTap: _openBackupRestore,
                  ),
                  _corporateTile(
                    icon: Icons.manage_accounts_rounded,
                    iconColor: AppColors.slate,
                    title: 'User Account Credentials',
                    subtitle: 'Manage administrative login, username, and password',
                    onTap: _openAccountSettings,
                  ),
                ],
              ),

              // 5. SYSTEM COMPLIANCE & ADMINISTRATION
              _buildCorporateGroup(
                title: 'System Administration & Compliance',
                subtitle: 'Filing reminders, database maintenance & diagnostics',
                sectionIcon: Icons.admin_panel_settings_rounded,
                badgeLabel: 'GOVERNANCE',
                items: [
                  _corporateTile(
                    icon: Icons.badge_outlined,
                    iconColor: AppColors.sapphire,
                    title: 'Staff Roles & Audit Activity Log',
                    subtitle: 'Switch active operator/staff and inspect full action history',
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) => const StaffAuditScreen(),
                        ),
                      );
                    },
                  ),
                  _corporateTile(
                    icon: Icons.translate_rounded,
                    iconColor: AppColors.emerald,
                    title: 'App Display Language (English / தமிழ்)',
                    subtitle: AppStrings.isTamil
                        ? 'தற்போதைய மொழி: தமிழ் (மாற்ற தட்டவும்)'
                        : 'Current language: English (Tap to switch)',
                    trailingWidget: ValueListenableBuilder<String>(
                      valueListenable: AppStrings.locale,
                      builder: (_, lang, _) => Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: AppColors.emeraldSoft,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: AppColors.emeraldBorder),
                        ),
                        child: Text(
                          lang == 'ta' ? 'தமிழ்' : 'EN',
                          style: const TextStyle(
                            color: AppColors.emerald,
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                    onTap: () async {
                      await AppStrings.toggleLocale();
                      if (mounted) setState(() {});
                    },
                  ),
                  _corporateTile(
                    icon: Icons.dark_mode_outlined,
                    iconColor: AppColors.obsidian,
                    title: 'App Theme (Light / Dark / System)',
                    subtitle: 'Switch between Light, Executive Dark, or System mode',
                    trailingWidget: ValueListenableBuilder<ThemeMode>(
                      valueListenable: AppTheme.themeModeNotifier,
                      builder: (_, mode, _) => DropdownButtonHideUnderline(
                        child: DropdownButton<ThemeMode>(
                          value: mode,
                          isDense: true,
                          items: const [
                            DropdownMenuItem(value: ThemeMode.light, child: Text('Light')),
                            DropdownMenuItem(value: ThemeMode.dark, child: Text('Dark')),
                            DropdownMenuItem(value: ThemeMode.system, child: Text('System')),
                          ],
                          onChanged: (m) {
                            if (m != null) AppTheme.setThemeMode(m);
                          },
                        ),
                      ),
                    ),
                    onTap: () {
                      final next = AppTheme.themeModeNotifier.value == ThemeMode.dark
                          ? ThemeMode.light
                          : ThemeMode.dark;
                      AppTheme.setThemeMode(next);
                    },
                  ),
                  _corporateTile(
                    icon: Icons.notifications_active_outlined,
                    iconColor: AppColors.amber,
                    title: 'Compliance Notifications & Alerts',
                    subtitle: 'GST filing reminders, DSC renewals, and client wishes',
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) => const NotificationSettingsScreen(),
                        ),
                      );
                    },
                  ),
                  _corporateTile(
                    icon: Icons.inventory_2_outlined,
                    iconColor: AppColors.slate,
                    title: 'Data Management & Records Summary',
                    subtitle: 'Live record counts, billing totals & collection summary',
                    onTap: _openDataManagement,
                  ),
                  _corporateTile(
                    icon: Icons.system_update_rounded,
                    iconColor: AppColors.emerald,
                    title: 'Check for App Updates',
                    subtitle: 'Verify if a newer Windows or Android release is published',
                    onTap: _checkUpdatesManual,
                  ),
                  _corporateTile(
                    icon: Icons.info_outline_rounded,
                    iconColor: AppColors.sapphire,
                    title: 'About PS Tax Enterprise Platform',
                    subtitle:
                        'System v${AppUpdateService.currentVersion}, architecture, and developer support',
                    onTap: _showAbout,
                  ),
                  _corporateTile(
                    icon: Icons.power_settings_new_rounded,
                    iconColor: AppColors.crimson,
                    title: 'Sign Out Session',
                    subtitle: 'Safely disconnect this device from active session',
                    onTap: _logout,
                    trailingWidget: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: AppColors.crimson.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Text(
                        'LOGOUT',
                        style: TextStyle(
                          color: AppColors.crimson,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 10),

              // MNC TRUST FOOTER
              Center(
                child: Column(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                      decoration: BoxDecoration(
                        color: theme.cardColor,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: theme.dividerColor),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.shield_outlined,
                            size: 12,
                            color: onSurface.withValues(alpha: 0.7),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            '256-Bit Encrypted Offline-First ERP Architecture',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: onSurface.withValues(alpha: 0.7),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'PS TAX CONSULTANCY • ENTERPRISE EDITION',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: onSurface.withValues(alpha: 0.65),
                        letterSpacing: 0.8,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'Sendurai, Ariyalur Dt. Tamil Nadu 621714',
                      style: TextStyle(
                        fontSize: 10,
                        color: onSurface.withValues(alpha: 0.55),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
            ],
          ),
        ),
          ),
        ),
      ),
    ),
    );
  }
}
