import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../database/database_helper.dart';
import '../services/firestore_sync_service.dart';
import '../utils/app_strings.dart';
import '../utils/validators.dart';

class BusinessProfileScreen extends StatefulWidget {
  const BusinessProfileScreen({super.key});

  @override
  State<BusinessProfileScreen> createState() => _BusinessProfileScreenState();
}

class _BusinessProfileScreenState extends State<BusinessProfileScreen> {
  // Ultra-Premium Monochrome MNC Executive Palette
  static const Color primaryRed = Color(0xFF0F172A); // Obsidian Midnight
  static const Color darkSlate = Color(0xFF0F172A); // Midnight Executive Slate
  static const Color goldAccent = Color(0xFFE2E8F0); // Platinum Silver Accent

  // Form Controllers
  final TextEditingController businessNameController = TextEditingController();
  final TextEditingController ownerNameController = TextEditingController();
  final TextEditingController mobileController = TextEditingController();
  final TextEditingController whatsappController = TextEditingController();
  final TextEditingController emailController = TextEditingController();
  final TextEditingController addressController = TextEditingController();
  final TextEditingController gstinController = TextEditingController();
  final TextEditingController panController = TextEditingController();
  final TextEditingController bankNameController = TextEditingController();
  final TextEditingController accountNumberController = TextEditingController();
  final TextEditingController ifscController = TextEditingController();
  final TextEditingController branchController = TextEditingController();
  final TextEditingController invoicePrefixController = TextEditingController();

  bool isLoading = true;
  bool isSaving = false;
  List<Map<String, dynamic>> _firmProfiles = [];
  int? _activeFirmId;

  void _onFieldChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void initState() {
    super.initState();
    _loadBusinessProfile();
    FirestoreSyncService.instance.syncEventNotifier.addListener(_onRemoteSync);
    // Update live banner when business name or owner changes
    businessNameController.addListener(_onFieldChanged);
    ownerNameController.addListener(_onFieldChanged);
    gstinController.addListener(_onFieldChanged);
    panController.addListener(_onFieldChanged);
  }

  void _onRemoteSync() {
    if (mounted && !isSaving) {
      _loadBusinessProfile();
    }
  }

  Future<void> _loadBusinessProfile() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      if (!mounted) return;

      businessNameController.text =
          preferences.getString('business_name') ?? 'PS Tax Consultancy';
      ownerNameController.text =
          preferences.getString('owner_name') ?? 'Tax Consultant';
      mobileController.text =
          preferences.getString('business_mobile') ??
              preferences.getString('business_phone') ??
              '7339533148';
      whatsappController.text =
          preferences.getString('business_whatsapp') ?? '7339533148';
      emailController.text =
          preferences.getString('business_email') ?? 'pstaxconsultancyoffice@gmail.com';
      addressController.text =
          preferences.getString('business_address') ??
              'V.V complex udayarpalayam main road, Sendurai 621714';
      gstinController.text =
          preferences.getString('business_gstin') ?? '';
      panController.text =
          preferences.getString('business_pan') ?? '';
      bankNameController.text =
          preferences.getString('bank_name') ?? '';
      accountNumberController.text =
          preferences.getString('bank_account_number') ??
              preferences.getString('account_number') ??
              '';
      ifscController.text =
          preferences.getString('bank_ifsc') ??
              preferences.getString('ifsc_code') ??
              '';
      branchController.text =
          preferences.getString('bank_branch') ??
              preferences.getString('branch') ??
              '';
      invoicePrefixController.text =
          preferences.getString('invoice_prefix') ?? 'PSTC-INV';

      final firms = await DatabaseHelper.instance.getFirmProfiles();
      final defFirm = firms.cast<Map<String, dynamic>?>().firstWhere(
            (f) => (f?['is_default'] as num?)?.toInt() == 1,
            orElse: () => firms.isNotEmpty ? firms.first : null,
          );

      if (!mounted) return;
      setState(() {
        _firmProfiles = firms;
        _activeFirmId = (defFirm?['id'] as num?)?.toInt();
        isLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => isLoading = false);
    }
  }

  Future<void> _saveBusinessProfile() async {
    final bName = businessNameController.text.trim();
    final oName = ownerNameController.text.trim();
    final mobile = mobileController.text.trim();
    final whatsapp = whatsappController.text.trim();
    final email = emailController.text.trim();
    final address = addressController.text.trim();
    final gstin = gstinController.text.trim().toUpperCase();
    final pan = panController.text.trim().toUpperCase();
    final bankName = bankNameController.text.trim();
    final accNumber = accountNumberController.text.trim();
    final ifsc = ifscController.text.trim().toUpperCase();
    final branch = branchController.text.trim();
    final invoicePrefix = invoicePrefixController.text.trim().toUpperCase();

    if (bName.isEmpty) {
      _showMessage('Business Name is required', isError: true);
      return;
    }
    if (gstin.isNotEmpty && !AppValidators.isValidGstin(gstin)) {
      _showMessage('Please enter a valid 15-character GSTIN', isError: true);
      return;
    }
    if (pan.isNotEmpty && !AppValidators.isValidPan(pan)) {
      _showMessage('Please enter a valid 10-character PAN (e.g. ABCDE1234F)', isError: true);
      return;
    }
    if (mobile.isNotEmpty && !AppValidators.isValidPhone(mobile)) {
      _showMessage('Please enter a valid 10-digit Mobile number', isError: true);
      return;
    }
    if (whatsapp.isNotEmpty && !AppValidators.isValidPhone(whatsapp)) {
      _showMessage('Please enter a valid WhatsApp number', isError: true);
      return;
    }
    if (email.isNotEmpty && !AppValidators.isValidEmail(email)) {
      _showMessage('Please enter a valid Official Email address', isError: true);
      return;
    }
    if (ifsc.isNotEmpty && !AppValidators.isValidIfsc(ifsc)) {
      _showMessage('Please enter a valid 11-character IFSC code (e.g. SBIN0001234)', isError: true);
      return;
    }

    HapticFeedback.mediumImpact();
    setState(() => isSaving = true);

    try {
      final preferences = await SharedPreferences.getInstance();

      await preferences.setString('business_name', bName);
      await preferences.setString('owner_name', oName);
      await preferences.setString('business_mobile', mobile);
      await preferences.setString('business_phone', mobile);
      await preferences.setString('business_whatsapp', whatsapp);
      await preferences.setString('business_email', email);
      await preferences.setString('business_address', address);
      await preferences.setString('business_gstin', gstin);
      await preferences.setString('business_pan', pan);
      await preferences.setString('bank_name', bankName);
      await preferences.setString('bank_account_number', accNumber);
      await preferences.setString('account_number', accNumber);
      await preferences.setString('bank_ifsc', ifsc);
      await preferences.setString('ifsc_code', ifsc);
      await preferences.setString('bank_branch', branch);
      await preferences.setString('branch', branch);
      final cleanedPrefix = invoicePrefix
          .replaceAll(RegExp(r'\s+'), '')
          .replaceAll(RegExp(r'-+$'), '');
      final resolvedPrefix = cleanedPrefix.isEmpty ? 'PSTC-INV' : cleanedPrefix;
      await preferences.setString('invoice_prefix', resolvedPrefix);

      final savedFirmId = await DatabaseHelper.instance.saveFirmProfile({
        if (_activeFirmId != null && _activeFirmId! > 0) 'id': _activeFirmId,
        'firm_name': bName,
        'gstin': gstin,
        'pan': pan,
        'mobile': mobile,
        'email': email,
        'address': address,
        'bank_name': bankName,
        'bank_account': accNumber,
        'bank_ifsc': ifsc,
        'upi_id': preferences.getString('upi_id') ?? '',
        'invoice_prefix': resolvedPrefix,
        'is_default': 1,
      });
      _activeFirmId = savedFirmId;
      _firmProfiles = await DatabaseHelper.instance.getFirmProfiles();

      bool profileSynced = false;
      bool bankSynced = false;
      await preferences.setBool('business_profile_dirty', true);
      await preferences.setBool('bank_details_dirty', true);
      final user = Firebase.apps.isNotEmpty ? FirebaseAuth.instance.currentUser : null;
      if (user != null) {
        final updatedBy = user.email ?? user.phoneNumber ?? user.uid;
        final nowIso = DateTime.now().toUtc().toIso8601String();
        try {
          await FirebaseFirestore.instance
              .collection('pstc_company_profile')
              .doc('business_profile')
              .set({
            'business_name': bName,
            'owner_name': oName,
            'business_mobile': mobile,
            'business_whatsapp': whatsapp,
            'business_email': email,
            'business_address': address,
            'business_gstin': gstin,
            'business_pan': pan,
            'invoice_prefix': resolvedPrefix,
            'updated_at': nowIso,
            'updated_by': updatedBy,
          }, SetOptions(merge: true)).timeout(const Duration(seconds: 8));
          await preferences.setBool('business_profile_dirty', false);
          profileSynced = true;
        } catch (cloudError) {
          debugPrint('Firestore business profile sync notice: $cloudError');
        }

        try {
          await FirebaseFirestore.instance
              .collection('pstc_company_profile')
              .doc('bank_details')
              .set({
            'bank_name': bankName,
            'bank_account_holder':
                (preferences.getString('bank_account_holder') ?? '').trim().isNotEmpty
                    ? preferences.getString('bank_account_holder')!
                    : bName,
            'bank_account_number': accNumber,
            'bank_ifsc': ifsc,
            'bank_branch': branch,
            'bank_upi': preferences.getString('upi_id') ??
                preferences.getString('bank_upi') ??
                '',
            'updated_at': nowIso,
            'updated_by': updatedBy,
          }, SetOptions(merge: true)).timeout(const Duration(seconds: 8));
          await preferences.setBool('bank_details_dirty', false);
          bankSynced = true;
        } catch (cloudError) {
          debugPrint('Firestore bank details sync notice: $cloudError');
        }
        FirestoreSyncService.instance.triggerBackgroundSync();
      }
      final cloudSynced = profileSynced && bankSynced;

      if (!mounted) return;
      setState(() => isSaving = false);
      _showMessage(
        cloudSynced
            ? 'Business Profile updated & synced successfully!'
            : 'Business Profile saved locally (Cloud sync unavailable right now).',
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => isSaving = false);
      _showMessage('Unable to save Business Profile: $e', isError: true);
    }
  }

  Future<void> _switchFirm(Map<String, dynamic> firm) async {
    final firmId = (firm['id'] as num?)?.toInt();
    if (firmId == null || firmId <= 0) return;
    await DatabaseHelper.instance.setDefaultFirmProfile(firmId);
    await DatabaseHelper.instance.logAuditAction(
      action: 'SWITCH_FIRM',
      entityType: 'firm',
      entityId: firmId,
      summary: 'Switched active firm to ${firm['firm_name'] ?? 'Firm'}',
    );
    FirestoreSyncService.instance.triggerBackgroundSync();
    await _loadBusinessProfile();
    if (!mounted) return;
    _showMessage(AppStrings.t(
      'Switched active firm to ${firm['firm_name']}',
      'செயல் நிறுவனம் ${firm['firm_name']} ஆக மாற்றப்பட்டது',
    ));
  }

  Future<void> _openAddFirmDialog() async {
    final nameCtrl = TextEditingController();
    final gstinCtrl = TextEditingController();
    final prefixCtrl = TextEditingController(text: 'FIRM2');
    final addrCtrl = TextEditingController();
    final mobileCtrl = TextEditingController();

    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(AppStrings.t('Add Secondary Firm / Branch', 'புதிய நிறுவனம் / கிளை சேர்க்க')),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  textCapitalization: TextCapitalization.words,
                  decoration: InputDecoration(
                    labelText: AppStrings.t('Firm / Branch Name *', 'நிறுவனம் / கிளை பெயர் *'),
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: gstinCtrl,
                  textCapitalization: TextCapitalization.characters,
                  decoration: InputDecoration(
                    labelText: AppStrings.t('GSTIN (Optional)', 'GSTIN (விருப்பம்)'),
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: prefixCtrl,
                  textCapitalization: TextCapitalization.characters,
                  decoration: InputDecoration(
                    labelText: AppStrings.t('Invoice Prefix (e.g. BR2)', 'பில் முன்னொட்டு'),
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: mobileCtrl,
                  keyboardType: TextInputType.phone,
                  decoration: InputDecoration(
                    labelText: AppStrings.t('Mobile / Phone', 'மொபைல் எண்'),
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: addrCtrl,
                  maxLines: 2,
                  decoration: InputDecoration(
                    labelText: AppStrings.t('Branch Address', 'கிளை முகவரி'),
                    border: const OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(AppStrings.t('Cancel', 'ரத்து')),
            ),
            ElevatedButton(
              onPressed: () {
                if (nameCtrl.text.trim().isEmpty) return;
                Navigator.pop(ctx, true);
              },
              child: Text(AppStrings.t('Create & Switch', 'உருவாக்கி மாற்று')),
            ),
          ],
        ),
      );

      if (ok == true) {
        await DatabaseHelper.instance.saveFirmProfile({
          'firm_name': nameCtrl.text.trim(),
          'gstin': gstinCtrl.text.trim().toUpperCase(),
          'pan': gstinCtrl.text.trim().length >= 12
              ? gstinCtrl.text.trim().substring(2, 12).toUpperCase()
              : '',
          'mobile': mobileCtrl.text.trim(),
          'address': addrCtrl.text.trim(),
          'invoice_prefix': prefixCtrl.text.trim().isNotEmpty
              ? prefixCtrl.text.trim().toUpperCase()
              : 'FIRM',
          'is_default': 1,
        });
        FirestoreSyncService.instance.triggerBackgroundSync();
        await _loadBusinessProfile();
      }
    } finally {
      nameCtrl.dispose();
      gstinCtrl.dispose();
      prefixCtrl.dispose();
      addrCtrl.dispose();
      mobileCtrl.dispose();
    }
  }

  Widget _buildMultiFirmCard() {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: theme.dividerColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.domain_add_rounded, size: 20, color: primaryRed),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  AppStrings.t('Firm / Branch Profiles (${_firmProfiles.length})',
                      'நிறுவன / கிளை சுயவிவரங்கள் (${_firmProfiles.length})'),
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                ),
              ),
              TextButton.icon(
                onPressed: _openAddFirmDialog,
                icon: const Icon(Icons.add_rounded, size: 17),
                label: Text(AppStrings.t('Add Firm', 'சேர்')),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _firmProfiles.map((f) {
              final id = (f['id'] as num?)?.toInt() ?? 0;
              final isDef = (f['is_default'] as num?)?.toInt() == 1 || id == _activeFirmId;
              final name = (f['firm_name'] ?? 'Firm').toString();
              final gstin = (f['gstin'] ?? '').toString();
              return InputChip(
                selected: isDef,
                selectedColor: const Color(0xFFDCFCE7),
                avatar: Icon(
                  isDef ? Icons.check_circle_rounded : Icons.business_outlined,
                  size: 16,
                  color: isDef ? const Color(0xFF15803D) : const Color(0xFF475569),
                ),
                label: Text(
                  gstin.isNotEmpty ? '$name ($gstin)' : name,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: isDef ? FontWeight.w800 : FontWeight.w600,
                  ),
                ),
                onPressed: isDef ? null : () => _switchFirm(f),
                onDeleted: (!isDef && _firmProfiles.length > 1)
                    ? () async {
                        await DatabaseHelper.instance.deleteFirmProfile(id);
                        FirestoreSyncService.instance.triggerBackgroundSync();
                        await _loadBusinessProfile();
                      }
                    : null,
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  void _showMessage(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            Icon(
              isError ? Icons.error_outline_rounded : Icons.check_circle_rounded,
              color: isError ? Colors.white70 : Colors.white,
              size: 20,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                ),
              ),
            ),
          ],
        ),
        backgroundColor: darkSlate,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }

  @override
  void dispose() {
    FirestoreSyncService.instance.syncEventNotifier
        .removeListener(_onRemoteSync);
    businessNameController.removeListener(_onFieldChanged);
    ownerNameController.removeListener(_onFieldChanged);
    gstinController.removeListener(_onFieldChanged);
    panController.removeListener(_onFieldChanged);
    businessNameController.dispose();
    ownerNameController.dispose();
    mobileController.dispose();
    whatsappController.dispose();
    emailController.dispose();
    addressController.dispose();
    gstinController.dispose();
    panController.dispose();
    bankNameController.dispose();
    accountNumberController.dispose();
    ifscController.dispose();
    branchController.dispose();
    invoicePrefixController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final onSurface = theme.colorScheme.onSurface;
    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: theme.cardColor,
        foregroundColor: onSurface,
        elevation: 0,
        centerTitle: false,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Business Profile',
              style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 18,
                letterSpacing: -0.3,
              ),
            ),
            Text(
              'Enterprise Entity & Tax Filing Configuration',
              style: TextStyle(
                fontSize: 10.5,
                color: onSurface.withValues(alpha: 0.65),
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Divider(height: 1, color: theme.dividerColor),
        ),
      ),
      body: isLoading
          ? Center(
              child: CircularProgressIndicator(color: theme.colorScheme.primary),
            )
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 920),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 18, 16, 40),
              children: [
                // 1. EXECUTIVE MNC CORPORATE IDENTITY CARD
                _buildExecutiveIdentityCard(),
                const SizedBox(height: 16),

                // 1B. MULTI-FIRM PROFILES SWITCHER
                _buildMultiFirmCard(),
                const SizedBox(height: 20),

                // 2. GROUP 1: LEGAL ENTITY & TAX IDENTIFIERS
                _buildCardGroup(
                  sectionTitle: 'Legal Entity & Tax Registrations',
                  sectionSubtitle: 'Official business name, consultant identity & tax numbers',
                  sectionIcon: Icons.account_balance_rounded,
                  children: [
                    _premiumField(
                      controller: businessNameController,
                      label: 'Legal Business / Office Name',
                      hint: 'e.g. PS Tax Consultancy',
                      icon: Icons.business_rounded,
                      required: true,
                      capitalization: TextCapitalization.words,
                    ),
                    const SizedBox(height: 12),
                    _premiumField(
                      controller: ownerNameController,
                      label: 'Owner / Consultant Name',
                      hint: 'e.g. S. Sanjai / Tax Consultant',
                      icon: Icons.person_outline_rounded,
                      capitalization: TextCapitalization.words,
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: _premiumField(
                            controller: gstinController,
                            label: 'GSTIN Number',
                            hint: '15-Digit GST Number',
                            icon: Icons.verified_user_outlined,
                            capitalization: TextCapitalization.characters,
                            helperText: gstinController.text.trim().isNotEmpty
                                ? '${gstinController.text.trim().length}/15 Chars'
                                : null,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 2,
                          child: _premiumField(
                            controller: panController,
                            label: 'Income Tax PAN',
                            hint: '10-Digit PAN',
                            icon: Icons.badge_outlined,
                            capitalization: TextCapitalization.characters,
                            helperText: panController.text.trim().isNotEmpty
                                ? '${panController.text.trim().length}/10 Chars'
                                : null,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 20),

                // 3. GROUP 2: CONTACT & OFFICIAL COMMUNICATIONS
                _buildCardGroup(
                  sectionTitle: 'Official Contact & Office Address',
                  sectionSubtitle: 'Client calling line, WhatsApp business & physical office address',
                  sectionIcon: Icons.contact_phone_rounded,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: _premiumField(
                            controller: mobileController,
                            label: 'Official Calling Line',
                            hint: '10-Digit Mobile',
                            icon: Icons.phone_rounded,
                            keyboardType: TextInputType.phone,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _premiumField(
                            controller: whatsappController,
                            label: 'WhatsApp Business',
                            hint: 'WhatsApp Number',
                            icon: Icons.chat_rounded,
                            keyboardType: TextInputType.phone,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    _premiumField(
                      controller: emailController,
                      label: 'Official Email Address',
                      hint: 'e.g. pstaxconsultancyoffice@gmail.com',
                      icon: Icons.alternate_email_rounded,
                      keyboardType: TextInputType.emailAddress,
                    ),
                    const SizedBox(height: 12),
                    _premiumField(
                      controller: addressController,
                      label: 'Registered Office Address',
                      hint: 'Door no, street, landmark, city & pincode',
                      icon: Icons.location_on_outlined,
                      maxLines: 2,
                      capitalization: TextCapitalization.sentences,
                    ),
                  ],
                ),
                const SizedBox(height: 20),

                // 4. GROUP 3: BANKING & INVOICE SETTINGS
                _buildCardGroup(
                  sectionTitle: 'Banking & Invoice Numbering Preferences',
                  sectionSubtitle: 'Bank details for payment QR generation and default invoice code',
                  sectionIcon: Icons.account_balance_wallet_rounded,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: _premiumField(
                            controller: bankNameController,
                            label: 'Bank Name',
                            hint: 'e.g. State Bank of India / HDFC',
                            icon: Icons.account_balance_rounded,
                            capitalization: TextCapitalization.words,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 2,
                          child: _premiumField(
                            controller: branchController,
                            label: 'Bank Branch',
                            hint: 'e.g. Sendurai',
                            icon: Icons.location_city_rounded,
                            capitalization: TextCapitalization.words,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: _premiumField(
                            controller: accountNumberController,
                            label: 'Bank Account Number',
                            hint: 'Account No',
                            icon: Icons.credit_card_rounded,
                            keyboardType: TextInputType.number,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 2,
                          child: _premiumField(
                            controller: ifscController,
                            label: 'IFSC Code',
                            hint: '11-char IFSC',
                            icon: Icons.qr_code_rounded,
                            capitalization: TextCapitalization.characters,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    _premiumField(
                      controller: invoicePrefixController,
                      label: 'Default Invoice Series Prefix',
                      hint: 'e.g. INV, PST, 2026',
                      icon: Icons.tag_rounded,
                      capitalization: TextCapitalization.characters,
                      helperText: 'Prefix used when auto-generating invoice numbers',
                    ),
                  ],
                ),
                const SizedBox(height: 28),

                // 5. ULTRA-PREMIUM MNC SAVE BUTTON
                SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: ElevatedButton(
                    onPressed: isSaving ? null : _saveBusinessProfile,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: primaryRed,
                      foregroundColor: Colors.white,
                      disabledBackgroundColor: primaryRed.withValues(alpha: 0.5),
                      elevation: 2,
                      shadowColor: primaryRed.withValues(alpha: 0.35),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: isSaving
                        ? const SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.4,
                              valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                            ),
                          )
                        : const Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.save_rounded, size: 20),
                              SizedBox(width: 10),
                              Text(
                                'Save Business Profile',
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.3,
                                ),
                              ),
                            ],
                          ),
                  ),
                ),
                const SizedBox(height: 16),

                // Footer
                Center(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.shield_outlined,
                        size: 14,
                        color: onSurface.withValues(alpha: 0.55),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        'Secured & Encrypted • PS Tax Consultancy Engine',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: onSurface.withValues(alpha: 0.65),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
    );
  }

  // ============================================================
  // EXECUTIVE IDENTITY CARD (HERO)
  // ============================================================
  Widget _buildExecutiveIdentityCard() {
    final name = businessNameController.text.trim().isNotEmpty
        ? businessNameController.text.trim()
        : 'PS Tax Consultancy';
    final owner = ownerNameController.text.trim().isNotEmpty
        ? ownerNameController.text.trim()
        : 'Tax Consultant';
    final gstin = gstinController.text.trim().toUpperCase();
    final pan = panController.text.trim().toUpperCase();

    return Container(
      width: double.infinity,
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
            color: darkSlate.withValues(alpha: 0.22),
            blurRadius: 18,
            offset: const Offset(0, 7),
          ),
        ],
      ),
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Top row: Entity Badge + Verified Pill
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.2),
                  ),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.apartment_rounded, color: Colors.white, size: 13),
                    SizedBox(width: 5),
                    Text(
                      'CORPORATE TAX ENTITY',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 9.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.6,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
                decoration: BoxDecoration(
                  color: goldAccent.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: goldAccent.withValues(alpha: 0.45),
                  ),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.verified_rounded, color: goldAccent, size: 13),
                    SizedBox(width: 4),
                    Text(
                      'VERIFIED',
                      style: TextStyle(
                        color: goldAccent,
                        fontSize: 9.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.4,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Middle row: Logo + Business Name + Owner
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // Logo tile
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
              const SizedBox(width: 14),

              // Title & Subtitle
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 18.5,
                        fontWeight: FontWeight.w900,
                        letterSpacing: -0.2,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      owner,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: goldAccent,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'GST • Income Tax • Accounts & Business Filings',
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

          // Bottom pill row: GSTIN & PAN badges
          if (gstin.isNotEmpty || pan.isNotEmpty) ...[
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                if (gstin.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.15)),
                    ),
                    child: Text(
                      'GSTIN: $gstin',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 10,
                        fontFamily: 'monospace',
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                if (pan.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.15)),
                    ),
                    child: Text(
                      'PAN: $pan',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 10,
                        fontFamily: 'monospace',
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  // ============================================================
  // GROUPED CARD CONTAINER
  // ============================================================
  Widget _buildCardGroup({
    required String sectionTitle,
    required String sectionSubtitle,
    required IconData sectionIcon,
    required List<Widget> children,
  }) {
    final theme = Theme.of(context);
    final onSurface = theme.colorScheme.onSurface;
    return Container(
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: theme.dividerColor, width: 1.1),
        boxShadow: [
          BoxShadow(
            color: darkSlate.withValues(alpha: 0.03),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Section header
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: primaryRed.withValues(alpha: 0.09),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: primaryRed.withValues(alpha: 0.18),
                  ),
                ),
                child: Icon(sectionIcon, color: primaryRed, size: 19),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      sectionTitle,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                        color: onSurface,
                        letterSpacing: -0.2,
                      ),
                    ),
                    Text(
                      sectionSubtitle,
                      style: TextStyle(
                        fontSize: 11,
                        color: onSurface.withValues(alpha: 0.65),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Divider(height: 1, color: theme.dividerColor),
          const SizedBox(height: 14),

          // Form fields
          ...children,
        ],
      ),
    );
  }

  // ============================================================
  // PREDICTABLE PREMIUM FORM INPUT
  // ============================================================
  Widget _premiumField({
    required TextEditingController controller,
    required String label,
    required String hint,
    required IconData icon,
    TextInputType? keyboardType,
    int maxLines = 1,
    bool required = false,
    TextCapitalization capitalization = TextCapitalization.none,
    String? helperText,
  }) {
    final theme = Theme.of(context);
    final onSurface = theme.colorScheme.onSurface;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              required ? '$label *' : label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: onSurface.withValues(alpha: 0.85),
              ),
            ),
            if (helperText != null)
              Text(
                helperText,
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  color: onSurface.withValues(alpha: 0.5),
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          keyboardType: keyboardType,
          maxLines: maxLines,
          textCapitalization: capitalization,
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
            color: onSurface,
          ),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w400,
              color: onSurface.withValues(alpha: 0.4),
            ),
            prefixIcon: Icon(
              icon,
              color: onSurface.withValues(alpha: 0.55),
              size: 19,
            ),
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            filled: true,
            fillColor: theme.scaffoldBackgroundColor,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: theme.dividerColor),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: theme.dividerColor),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: theme.colorScheme.primary, width: 1.5),
            ),
          ),
        ),
      ],
    );
  }
}
