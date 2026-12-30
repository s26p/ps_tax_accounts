import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';

import '../database/database_helper.dart';
import '../services/firestore_sync_service.dart';
import '../utils/validators.dart';

class BankDetailsScreen extends StatefulWidget {
  const BankDetailsScreen({super.key});

  @override
  State<BankDetailsScreen> createState() => _BankDetailsScreenState();
}

class _BankDetailsScreenState extends State<BankDetailsScreen> {
  final _formKey = GlobalKey<FormState>();

  final TextEditingController _bankNameController = TextEditingController();
  final TextEditingController _accountHolderController = TextEditingController();
  final TextEditingController _accountNumberController = TextEditingController();
  final TextEditingController _ifscController = TextEditingController();
  final TextEditingController _branchController = TextEditingController();
  final TextEditingController _upiController = TextEditingController();

  bool _isLoading = true;
  bool _isSaving = false;
  bool _isClearing = false;
  bool _hasUnsavedChanges = false;
  int _loadSeq = 0;
  String _defaultHolderName = 'PS TAX CONSULTANCY';

  static const Color primaryRed = Color(0xFF0F172A);
  static const Color darkBlack = Color(0xFF0F172A);

  @override
  void initState() {
    super.initState();
    _loadBankDetails();
    FirestoreSyncService.instance.syncEventNotifier.addListener(_onRemoteSync);
  }

  void _onRemoteSync() {
    if (mounted && !_isSaving && !_isClearing && !_hasUnsavedChanges) {
      _loadBankDetails();
    }
  }

  @override
  void dispose() {
    FirestoreSyncService.instance.syncEventNotifier
        .removeListener(_onRemoteSync);
    _bankNameController.dispose();
    _accountHolderController.dispose();
    _accountNumberController.dispose();
    _ifscController.dispose();
    _branchController.dispose();
    _upiController.dispose();
    super.dispose();
  }

  Future<void> _loadBankDetails() async {
    final seq = ++_loadSeq;
    try {
      final prefs = await SharedPreferences.getInstance();

      // Read with full backwards compatibility across all stored keys
      final bizName = (prefs.getString('business_name') ?? '').trim();
      if (bizName.isNotEmpty) {
        _defaultHolderName = bizName;
      }
      final isBankDirty = prefs.getBool('bank_details_dirty') ?? false;
      String bankName = prefs.getString('bank_name') ?? '';
      String holderName = prefs.getString('bank_account_holder') ?? bizName;
      String accNumber = prefs.getString('bank_account_number') ??
          prefs.getString('account_number') ??
          '';
      String ifsc = prefs.getString('bank_ifsc') ??
          prefs.getString('ifsc_code') ??
          '';
      String branch = prefs.getString('bank_branch') ??
          prefs.getString('branch') ??
          '';
      String upi = prefs.getString('bank_upi') ??
          prefs.getString('upi_id') ??
          '';

      // If local is completely empty and not dirty, attempt to pull from Firestore company profile
      if (!isBankDirty &&
          accNumber.isEmpty &&
          bankName.isEmpty &&
          Firebase.apps.isNotEmpty &&
          FirebaseAuth.instance.currentUser != null) {
        try {
          final doc = await FirebaseFirestore.instance
              .collection('pstc_company_profile')
              .doc('bank_details')
              .get()
              .timeout(const Duration(seconds: 8));
          if (doc.exists && doc.data() != null) {
            final data = doc.data()!;
            bankName = data['bank_name']?.toString() ?? bankName;
            holderName = data['bank_account_holder']?.toString() ?? holderName;
            accNumber = data['bank_account_number']?.toString() ?? accNumber;
            ifsc = data['bank_ifsc']?.toString() ?? ifsc;
            branch = data['bank_branch']?.toString() ?? branch;
            upi = data['bank_upi']?.toString() ?? upi;

            // Save to local prefs
            await _persistToPrefs(
              prefs,
              bankName: bankName,
              holderName: holderName,
              accNumber: accNumber,
              ifsc: ifsc,
              branch: branch,
              upi: upi,
            );
          }
        } catch (_) {}
      }

      if (!mounted || seq != _loadSeq) return;

      setState(() {
        _bankNameController.text = bankName;
        _accountHolderController.text =
            holderName.isNotEmpty ? holderName : _defaultHolderName;
        _accountNumberController.text = accNumber;
        _ifscController.text = ifsc;
        _branchController.text = branch;
        _upiController.text = upi;
        _hasUnsavedChanges = false;
        _isLoading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Unable to load bank details: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  Future<void> _persistToPrefs(
    SharedPreferences prefs, {
    required String bankName,
    required String holderName,
    required String accNumber,
    required String ifsc,
    required String branch,
    required String upi,
  }) async {
    await prefs.setString('bank_name', bankName);
    await prefs.setString('bank_account_holder', holderName);
    await prefs.setString('bank_account_number', accNumber);
    await prefs.setString('account_number', accNumber);
    await prefs.setString('bank_ifsc', ifsc);
    await prefs.setString('ifsc_code', ifsc);
    await prefs.setString('bank_branch', branch);
    await prefs.setString('branch', branch);
    await prefs.setString('bank_upi', upi);
    await prefs.setString('upi_id', upi);
  }

  Future<void> _saveBankDetails() async {
    if (!_formKey.currentState!.validate()) {
      return;
    }

    setState(() {
      _isSaving = true;
    });

    final bankName = _bankNameController.text.trim();
    final holderName = _accountHolderController.text.trim();
    final accNumber = _accountNumberController.text.trim();
    final ifsc = _ifscController.text.trim().toUpperCase();
    final branch = _branchController.text.trim();
    final upi = _upiController.text.trim();

    try {
      final prefs = await SharedPreferences.getInstance();
      await _persistToPrefs(
        prefs,
        bankName: bankName,
        holderName: holderName,
        accNumber: accNumber,
        ifsc: ifsc,
        branch: branch,
        upi: upi,
      );

      final firms = await DatabaseHelper.instance.getFirmProfiles();
      if (firms.isNotEmpty) {
        final defFirm = firms.firstWhere(
          (f) => (f['is_default'] as num?)?.toInt() == 1,
          orElse: () => firms.first,
        );
        await DatabaseHelper.instance.saveFirmProfile({
          ...defFirm,
          'bank_name': bankName,
          'bank_account': accNumber,
          'bank_ifsc': ifsc,
          'upi_id': upi,
        });
        FirestoreSyncService.instance.triggerBackgroundSync();
      }
      _hasUnsavedChanges = false;

      await prefs.setBool('bank_details_dirty', true);
      bool cloudSynced = false;
      final user =
          Firebase.apps.isNotEmpty ? FirebaseAuth.instance.currentUser : null;
      if (user != null) {
        try {
          await FirebaseFirestore.instance
              .collection('pstc_company_profile')
              .doc('bank_details')
              .set({
            'bank_name': bankName,
            'bank_account_holder': holderName,
            'bank_account_number': accNumber,
            'bank_ifsc': ifsc,
            'bank_branch': branch,
            'bank_upi': upi,
            'updated_at': DateTime.now().toUtc().toIso8601String(),
            'updated_by': user.email ?? user.phoneNumber ?? user.uid,
          }, SetOptions(merge: true)).timeout(const Duration(seconds: 8));
          await prefs.setBool('bank_details_dirty', false);
          cloudSynced = true;
        } catch (cloudError) {
          debugPrint('Firestore company profile sync error: $cloudError');
        }
      }

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            cloudSynced
                ? 'Bank details saved and synced successfully!'
                : 'Bank details saved locally (Cloud sync unavailable right now).',
          ),
          backgroundColor: cloudSynced ? Colors.green : Colors.orange.shade800,
          duration: const Duration(seconds: 3),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to save bank details: $e'),
          backgroundColor: Colors.red,
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isSaving = false;
        });
      }
    }
  }

  Future<void> _clearBankDetails() async {
    if (_isClearing || _isSaving) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Clear Bank Details?'),
          content: const Text(
            'Are you sure you want to clear all bank details? Invoice remittance section will remain blank.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              style: TextButton.styleFrom(foregroundColor: primaryRed),
              child: const Text('Clear All'),
            ),
          ],
        );
      },
    );

    if (confirm != true || !mounted) return;
    setState(() => _isClearing = true);

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('bank_name');
      await prefs.remove('bank_account_holder');
      await prefs.remove('bank_account_number');
      await prefs.remove('account_number');
      await prefs.remove('bank_ifsc');
      await prefs.remove('ifsc_code');
      await prefs.remove('bank_branch');
      await prefs.remove('branch');
      await prefs.remove('bank_upi');
      await prefs.remove('upi_id');

      final firms = await DatabaseHelper.instance.getFirmProfiles();
      if (firms.isNotEmpty) {
        final defFirm = firms.firstWhere(
          (f) => (f['is_default'] as num?)?.toInt() == 1,
          orElse: () => firms.first,
        );
        await DatabaseHelper.instance.saveFirmProfile({
          ...defFirm,
          'bank_name': '',
          'bank_account': '',
          'bank_ifsc': '',
          'upi_id': '',
        });
        FirestoreSyncService.instance.triggerBackgroundSync();
      }
      _hasUnsavedChanges = false;

      await prefs.setBool('bank_details_dirty', true);
      final user =
          Firebase.apps.isNotEmpty ? FirebaseAuth.instance.currentUser : null;
      if (user != null) {
        try {
          await FirebaseFirestore.instance
              .collection('pstc_company_profile')
              .doc('bank_details')
              .set({
            'bank_name': '',
            'bank_account_holder': '',
            'bank_account_number': '',
            'bank_ifsc': '',
            'bank_branch': '',
            'bank_upi': '',
            'updated_at': DateTime.now().toUtc().toIso8601String(),
            'updated_by': user.email ?? user.phoneNumber ?? user.uid,
          }, SetOptions(merge: true)).timeout(const Duration(seconds: 8));
          await prefs.setBool('bank_details_dirty', false);
        } catch (cloudError) {
          debugPrint('Firestore clear bank details error: $cloudError');
        }
      }

      if (!mounted) return;
      _bankNameController.clear();
      _accountHolderController.clear();
      _accountNumberController.clear();
      _ifscController.clear();
      _branchController.clear();
      _upiController.clear();
      setState(() {});

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Bank details cleared.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to clear details: $e'),
          backgroundColor: Colors.red,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isClearing = false);
      }
    }
  }

  InputDecoration _inputDecoration({
    required String label,
    required IconData icon,
    String? hint,
  }) {
    final theme = Theme.of(context);
    return InputDecoration(
      labelText: label,
      hintText: hint,
      prefixIcon: Icon(
        icon,
        color: theme.colorScheme.onSurface.withValues(alpha: 0.72),
      ),
      filled: true,
      fillColor: theme.cardColor,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: theme.dividerColor),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: theme.dividerColor),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: theme.colorScheme.primary, width: 1.5),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
    );
  }

  Widget _textField({
    required TextEditingController controller,
    required String label,
    required IconData icon,
    String? hint,
    TextInputType? keyboardType,
    bool requiredField = false,
    TextCapitalization textCapitalization = TextCapitalization.none,
    String? Function(String?)? extraValidator,
  }) {
    return TextFormField(
      controller: controller,
      keyboardType: keyboardType,
      textCapitalization: textCapitalization,
      onChanged: (_) => _hasUnsavedChanges = true,
      decoration: _inputDecoration(
        label: label,
        icon: icon,
        hint: hint,
      ),
      validator: (value) {
        final trimmed = (value ?? '').trim();
        if (requiredField && trimmed.isEmpty) {
          return '$label is required for billing invoices';
        }
        if (extraValidator != null) {
          return extraValidator(trimmed);
        }
        return null;
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: darkBlack,
        foregroundColor: Colors.white,
        elevation: 0,
        title: const Text(
          'Office Bank Account Details',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        actions: [
          IconButton(
            tooltip: 'Clear Details',
            icon: const Icon(Icons.delete_outline),
            onPressed: _clearBankDetails,
          ),
        ],
      ),
      body: _isLoading
          ? Center(
              child: CircularProgressIndicator(color: theme.colorScheme.primary),
            )
          : SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 800),
                  child: Form(
                    key: _formKey,
                    child: ListView(
                      padding: const EdgeInsets.all(16),
                      children: [
                        // Top Info Card
                        Container(
                          padding: const EdgeInsets.all(18),
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              colors: [Color(0xFF090D16), Color(0xFF0F172A), Color(0xFF1E293B)],
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            ),
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(color: const Color(0xFF334155)),
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 50,
                                height: 50,
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(color: Colors.white.withValues(alpha: 0.2)),
                                ),
                                child: const Icon(
                                  Icons.account_balance,
                                  color: Colors.white,
                                  size: 25,
                                ),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Official Remittance Details',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: 16,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    SizedBox(height: 4),
                                    Text(
                                      'These bank credentials and UPI ID appear on all generated client invoice PDFs and payment QR codes.',
                                      style: TextStyle(
                                        color: Colors.white70,
                                        fontSize: 12,
                                        height: 1.3,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),

                        const SizedBox(height: 20),

                        // Form Inputs
                        _textField(
                          controller: _bankNameController,
                          label: 'Bank Name',
                          icon: Icons.account_balance_outlined,
                          hint: 'e.g. State Bank of India / HDFC Bank',
                          requiredField: true,
                          textCapitalization: TextCapitalization.words,
                        ),

                        const SizedBox(height: 14),

                        _textField(
                          controller: _accountHolderController,
                          label: 'Account Holder Name',
                          icon: Icons.person_outline,
                          hint: 'e.g. PS TAX CONSULTANCY',
                          requiredField: true,
                          textCapitalization: TextCapitalization.characters,
                        ),

                        const SizedBox(height: 14),

                        _textField(
                          controller: _accountNumberController,
                          label: 'Bank Account Number',
                          icon: Icons.numbers_rounded,
                          keyboardType: TextInputType.number,
                          requiredField: true,
                        ),

                        const SizedBox(height: 14),

                        _textField(
                          controller: _ifscController,
                          label: 'IFSC Code',
                          icon: Icons.code,
                          hint: 'e.g. SBIN0001234',
                          textCapitalization: TextCapitalization.characters,
                          requiredField: true,
                          extraValidator: (v) =>
                              v != null &&
                                      v.isNotEmpty &&
                                      !AppValidators.isValidIfsc(v)
                                  ? 'Enter a valid 11-character IFSC (e.g. SBIN0001234)'
                                  : null,
                        ),

                        const SizedBox(height: 14),

                        _textField(
                          controller: _branchController,
                          label: 'Branch Name',
                          icon: Icons.location_on_outlined,
                          hint: 'e.g. Main Branch / City Branch',
                          textCapitalization: TextCapitalization.words,
                        ),

                        const SizedBox(height: 14),

                        _textField(
                          controller: _upiController,
                          label: 'UPI ID (For Invoice QR Code)',
                          icon: Icons.qr_code_2_rounded,
                          hint: 'e.g. pstax@okaxis or 9876543210@upi',
                          extraValidator: (v) =>
                              v != null &&
                                      v.isNotEmpty &&
                                      !AppValidators.isValidUpi(v)
                                  ? 'Enter a valid UPI ID (e.g. name@bank)'
                                  : null,
                        ),

                        const SizedBox(height: 20),

                        // Live Invoice Remittance Preview Box
                        ListenableBuilder(
                          listenable: Listenable.merge([
                            _bankNameController,
                            _accountHolderController,
                            _accountNumberController,
                            _ifscController,
                            _branchController,
                            _upiController,
                          ]),
                          builder: (previewCtx, _) {
                            final pTheme = Theme.of(previewCtx);
                            final bodyStyle = TextStyle(
                              fontSize: 12,
                              color: pTheme.colorScheme.onSurface
                                  .withValues(alpha: 0.8),
                            );
                            return Container(
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                color: pTheme.cardColor,
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(color: pTheme.dividerColor),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Icon(
                                        Icons.visibility_outlined,
                                        color: pTheme.colorScheme.primary,
                                        size: 18,
                                      ),
                                      const SizedBox(width: 8),
                                      const Expanded(
                                        child: Text(
                                          'INVOICE PDF REMITTANCE PREVIEW',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontWeight: FontWeight.bold,
                                            fontSize: 12,
                                            letterSpacing: 0.5,
                                          ),
                                        ),
                                      ),
                                      if (_upiController.text.trim().isNotEmpty) ...[
                                        const SizedBox(width: 8),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 3,
                                          ),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFF0F172A),
                                            borderRadius:
                                                BorderRadius.circular(6),
                                          ),
                                          child: const Text(
                                            'QR Code Active',
                                            style: TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.bold,
                                              color: Colors.white,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                  const Divider(height: 16),
                                  Text(
                                    'Account: ${_accountHolderController.text.isEmpty ? _defaultHolderName : _accountHolderController.text}',
                                    style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 13),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    'Bank: ${_bankNameController.text.isEmpty ? "(Not set)" : _bankNameController.text}',
                                    style: bodyStyle,
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    'A/C No: ${_accountNumberController.text.isEmpty ? "(Not set)" : _accountNumberController.text}',
                                    style: bodyStyle,
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    'IFSC / Branch: ${_ifscController.text.isEmpty ? "(Not set)" : _ifscController.text.toUpperCase()}${_branchController.text.isNotEmpty ? " / ${_branchController.text}" : ""}',
                                    style: bodyStyle,
                                  ),
                                  if (_upiController.text.isNotEmpty) ...[
                                    const SizedBox(height: 3),
                                    Text(
                                      'UPI ID: ${_upiController.text}',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: pTheme.colorScheme.primary,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            );
                          },
                        ),

                        const SizedBox(height: 22),

                        // Save Button
                        SizedBox(
                          height: 52,
                          child: ElevatedButton.icon(
                            onPressed: _isSaving ? null : _saveBankDetails,
                            icon: _isSaving
                                ? const SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Icon(Icons.check_circle_outline_rounded),
                            label: Text(
                              _isSaving
                                  ? 'Saving & Syncing...'
                                  : 'Save Office Bank Details',
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: theme.brightness == Brightness.dark
                                  ? const Color(0xFF1E3A8A)
                                  : primaryRed,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                          ),
                        ),

                        const SizedBox(height: 20),
                      ],
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}
