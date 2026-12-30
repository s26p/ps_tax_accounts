import 'package:flutter/material.dart';

import '../database/database_helper.dart';
import '../services/firestore_sync_service.dart';
import '../services/gst_lookup_service.dart';
import '../utils/financial_year.dart';
import '../utils/validators.dart';

class AddCustomerScreen extends StatefulWidget {
  final Map<String, dynamic>? customer;

  const AddCustomerScreen({
    super.key,
    this.customer,
  });

  bool get isEditMode => customer != null;

  @override
  State<AddCustomerScreen> createState() => _AddCustomerScreenState();
}

class _AddCustomerScreenState extends State<AddCustomerScreen> {
  // ==========================================================
  // DATABASE
  // ==========================================================

  final DatabaseHelper db = DatabaseHelper.instance;

  // ==========================================================
  // CONTROLLERS
  // ==========================================================

  final nameController = TextEditingController();
  final businessController = TextEditingController();
  final mobileController = TextEditingController();
  final emailController = TextEditingController();
  final addressController = TextEditingController();
  final gstinController = TextEditingController();
  final panController = TextEditingController();
  DateTime? _dscExpiryDate;
  DateTime? _dobDate;
  String _gstScheme = 'REGULAR_MONTHLY';

  bool isSaving = false;
  bool _isFetchingGst = false;
  GstDetails? _gstDetails;

  // ==========================================================
  // INIT
  // ==========================================================

  @override
  void initState() {
    super.initState();

    gstinController.addListener(_handleGstinInput);

    if (widget.customer != null) {
      final customer = widget.customer!;

      nameController.text =
          customer['name']?.toString() ?? '';

      businessController.text =
          customer['business_name']?.toString() ?? '';

      mobileController.text =
          customer['mobile']?.toString() ?? '';

      emailController.text =
          customer['email']?.toString() ?? '';

      addressController.text =
          customer['address']?.toString() ?? '';

      gstinController.text =
          customer['gstin']?.toString() ?? '';

      panController.text =
          customer['pan']?.toString() ?? '';

      final dscStr = customer['dsc_expiry_date']?.toString();
      if (dscStr != null && dscStr.isNotEmpty) {
        _dscExpiryDate = FinancialYear.parseDate(dscStr);
      }

      final dobStr = customer['dob']?.toString();
      if (dobStr != null && dobStr.isNotEmpty) {
        _dobDate = FinancialYear.parseDate(dobStr);
      }

      final schemeStr = (customer['gst_scheme'] ?? '').toString().trim();
      if (const {
        'REGULAR_MONTHLY',
        'QRMP_QUARTERLY',
        'COMPOSITION_CMP08',
        'UNREGISTERED',
      }.contains(schemeStr)) {
        _gstScheme = schemeStr;
      }
    }

    if (gstinController.text.trim().length >= 15) {
      _gstDetails = GstLookupService.parseOffline(gstinController.text);
    }
  }

  // ==========================================================
  // DISPOSE
  // ==========================================================

  @override
  void dispose() {
    gstinController.removeListener(_handleGstinInput);

    nameController.dispose();
    businessController.dispose();
    mobileController.dispose();
    emailController.dispose();
    addressController.dispose();
    gstinController.dispose();
    panController.dispose();

    super.dispose();
  }

  // ==========================================================
  // GST AUTO-FILL LOGIC
  // ==========================================================

  void _handleGstinInput() {
    final clean = GstLookupService.cleanGstin(gstinController.text);
    if (clean.length == 15) {
      final offline = GstLookupService.parseOffline(clean);
      if (panController.text.trim().isEmpty) {
        panController.text = offline.pan;
      }
      if (_gstDetails == null || _gstDetails!.gstin != clean) {
        setState(() {
          _gstDetails = offline;
        });
      }
    } else if (_gstDetails != null && clean.length < 15) {
      setState(() {
        _gstDetails = null;
      });
    }
  }

  Future<void> _fetchGstDetails() async {
    final clean = GstLookupService.cleanGstin(gstinController.text);
    if (clean.length != 15) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Please enter a valid 15-digit GSTIN',
          ),
          backgroundColor: Colors.orange,
        ),
      );
      return;
    }

    setState(() {
      _isFetchingGst = true;
    });

    final result = await GstLookupService.fetchGstDetails(clean);

    if (!mounted) return;

    setState(() {
      _isFetchingGst = false;
      _gstDetails = result;
    });

    if (result.isOnlineVerified) {
      if (result.pan.isNotEmpty) {
        panController.text = result.pan;
      }
      if (result.tradeName.isNotEmpty) {
        businessController.text = result.tradeName;
      }
      if (result.legalName.isNotEmpty) {
        nameController.text = result.legalName;
      } else if (result.tradeName.isNotEmpty && nameController.text.trim().isEmpty) {
        nameController.text = result.tradeName;
      }
      if (businessController.text.trim().isEmpty && result.legalName.isNotEmpty) {
        businessController.text = result.legalName;
      }
      if (result.address.isNotEmpty) {
        addressController.text = result.address;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('✅ GST Verified: ${result.displayName} (${result.status})'),
          backgroundColor: Colors.green.shade700,
          duration: const Duration(seconds: 4),
        ),
      );
    } else {
      if (result.pan.isNotEmpty) {
        panController.text = result.pan;
      }
      if (addressController.text.trim().isEmpty && result.state.isNotEmpty) {
        addressController.text = '${result.state}, India';
      }

      final savedKey = await GstLookupService.getSavedApiKey();
      if (!mounted) return;

      if (savedKey == null || savedKey.isEmpty) {
        _showGstApiKeyDialog(result);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(result.message ?? 'Could not fetch GST details online.'),
            backgroundColor: Colors.orange.shade800,
          ),
        );
      }
    }
  }

  Future<void> _showGstApiKeyDialog(GstDetails details) async {
    final keyController = TextEditingController();
    final clientIdController = TextEditingController();

    final currentKey = await GstLookupService.getSavedApiKey();
    final currentProvider = await GstLookupService.getSavedProvider();
    final currentClientId = await GstLookupService.getSavedClientId();

    if (!mounted) {
      keyController.dispose();
      clientIdController.dispose();
      return;
    }

    if (currentKey != null) keyController.text = currentKey;
    if (currentClientId != null) clientIdController.text = currentClientId;

    String selectedProvider = currentProvider;

    await showDialog(
      context: context,
      builder: (ctx) {
        bool isDialogSaving = false;
        final dTheme = Theme.of(ctx);
        final isDarkDlg = dTheme.brightness == Brightness.dark;
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
              ),
              title: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: dTheme.scaffoldBackgroundColor,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      Icons.key_rounded,
                      color: dTheme.colorScheme.onSurface,
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Text(
                      'GST API Provider & Key',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: dTheme.scaffoldBackgroundColor,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: dTheme.dividerColor),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'GSTIN: ${details.gstin}',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                          Text(
                            'State: ${details.state}  •  PAN: ${details.pan}',
                            style: const TextStyle(fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),

                    Text(
                      'Select API Provider:',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: dTheme.colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 6),
                    DropdownButtonFormField<String>(
                      initialValue: selectedProvider,
                      isExpanded: true,
                      decoration: InputDecoration(
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 10,
                        ),
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: GstLookupService.providerGstinApi,
                          child: Text(
                            'gstinapi.in (75 Free Credits - Recommended)',
                            style: TextStyle(fontSize: 13),
                          ),
                        ),
                        DropdownMenuItem(
                          value: GstLookupService.providerGstinCheck,
                          child: Text(
                            'gstincheck.co.in',
                            style: TextStyle(fontSize: 13),
                          ),
                        ),
                        DropdownMenuItem(
                          value: GstLookupService.providerMastersIndia,
                          child: Text(
                            'Masters India (Token + Client ID)',
                            style: TextStyle(fontSize: 13),
                          ),
                        ),
                      ],
                      onChanged: (val) {
                        if (val != null) {
                          setDialogState(() => selectedProvider = val);
                        }
                      },
                    ),

                    const SizedBox(height: 14),
                    Text(
                      selectedProvider == GstLookupService.providerMastersIndia
                          ? 'Masters India Access Token (Bearer):'
                          : selectedProvider == GstLookupService.providerGstinApi
                              ? 'gstinapi.in API Key (starts with gak_...):'
                              : 'gstincheck.co.in API Key:',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Colors.black87,
                      ),
                    ),
                    const SizedBox(height: 6),
                    TextField(
                      controller: keyController,
                      decoration: InputDecoration(
                        hintText: selectedProvider == GstLookupService.providerGstinApi
                            ? 'gak_your_api_key_here'
                            : 'Enter API Key / Token',
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 10,
                        ),
                      ),
                    ),

                    if (selectedProvider == GstLookupService.providerMastersIndia) ...[
                      const SizedBox(height: 12),
                      const Text(
                        'Masters India Client ID:',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: Colors.black87,
                        ),
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        controller: clientIdController,
                        decoration: InputDecoration(
                          hintText: 'Enter Client ID',
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 10,
                          ),
                        ),
                      ),
                    ],

                    const SizedBox(height: 10),
                    Text(
                      selectedProvider == GstLookupService.providerGstinApi
                          ? '💡 Register for free at gstinapi.in (No credit card) to get 75 permanent free credits.'
                          : selectedProvider == GstLookupService.providerGstinCheck
                              ? '💡 Only sheet.gstincheck.co.in API Key works here.'
                              : '💡 Masters India Bearer Token and Client ID required.',
                      style: const TextStyle(fontSize: 11, color: Colors.grey),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () {
                    // Apply offline details right away
                    if (details.pan.isNotEmpty) panController.text = details.pan;
                    if (addressController.text.trim().isEmpty && details.state.isNotEmpty) {
                      addressController.text = '${details.state}, India';
                    }
                    Navigator.pop(ctx);
                    if (!mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          '✅ PAN (${details.pan}) & State (${details.state}) auto-filled',
                        ),
                        backgroundColor: const Color(0xFF0F172A),
                      ),
                    );
                  },
                  child: const Text('Use Offline PAN'),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: isDarkDlg
                        ? const Color(0xFF1E3A8A)
                        : const Color(0xFF0F172A),
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  onPressed: isDialogSaving
                      ? null
                      : () async {
                          final key = keyController.text.trim();
                          if (key.isEmpty) return;
                          setDialogState(() => isDialogSaving = true);
                          await GstLookupService.saveApiKey(key);
                          await GstLookupService.saveProvider(selectedProvider);
                          await GstLookupService.saveClientId(
                            selectedProvider == GstLookupService.providerMastersIndia
                                ? clientIdController.text.trim()
                                : '',
                          );
                          if (!ctx.mounted) return;
                          Navigator.pop(ctx);
                          if (!mounted) return;
                          _fetchGstDetails();
                        },
                  child: const Text('Save & Fetch'),
                ),
              ],
            );
          },
        );
      },
    );
    Future.delayed(const Duration(milliseconds: 350), () {
      keyController.dispose();
      clientIdController.dispose();
    });
  }

  // ==========================================================
  // SAVE / UPDATE CUSTOMER
  // ==========================================================

  void _showValidationError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> saveCustomer() async {
    if (isSaving) return;
    FocusScope.of(context).unfocus();

    // --------------------------------------------------------
    // VALIDATION
    // --------------------------------------------------------

    final name = nameController.text.trim();
    final mobile = mobileController.text.trim();
    final email = emailController.text.trim();
    final gstin = GstLookupService.cleanGstin(gstinController.text);
    final pan = panController.text.trim().toUpperCase();

    if (name.isEmpty) {
      _showValidationError('Please enter customer name');
      return;
    }

    if (mobile.isEmpty) {
      _showValidationError('Please enter mobile number');
      return;
    }

    if (!AppValidators.isValidPhone(mobile)) {
      _showValidationError('Please enter a valid 10-digit mobile number');
      return;
    }

    if (email.isNotEmpty && !AppValidators.isValidEmail(email)) {
      _showValidationError('Please enter a valid email address');
      return;
    }

    if (gstin.isNotEmpty && !AppValidators.isValidGstin(gstin)) {
      _showValidationError('Please enter a valid 15-character GSTIN');
      return;
    }

    if (pan.isNotEmpty && !AppValidators.isValidPan(pan)) {
      _showValidationError('Please enter a valid 10-character PAN');
      return;
    }

    setState(() {
      isSaving = true;
    });

    final customer = <String, dynamic>{
      'name': name,
      'business_name': businessController.text.trim(),
      'mobile': mobile,
      'email': email,
      'address': addressController.text.trim(),
      'gstin': gstin,
      'pan': pan,
      'dsc_expiry_date':
          _dscExpiryDate?.toIso8601String().split('T').first,
      'dob':
          _dobDate?.toIso8601String().split('T').first,
      'gst_scheme': _gstScheme,
    };

    try {
      // ======================================================
      // EDIT CUSTOMER
      // ======================================================

      if (widget.isEditMode) {
        final originalCustomer = widget.customer!;

        final originalId = originalCustomer['id'];

        final customerId = originalId is int
            ? originalId
            : (int.tryParse(originalId?.toString() ?? '') ?? 0);

        if (customerId <= 0) {
          throw Exception('Invalid customer ID for update.');
        }

        await db.updateCustomer(
          customerId,
          customer,
        );

        FirestoreSyncService.instance.triggerBackgroundSync();

        if (!mounted) return;

        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Customer updated successfully',
            ),
            duration: Duration(seconds: 2),
          ),
        );

        Navigator.pop(context, true);
      }

      // ======================================================
      // ADD NEW CUSTOMER
      // ======================================================

      else {
        await db.insertCustomer(customer);

        FirestoreSyncService.instance.triggerBackgroundSync();

        if (!mounted) return;

        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Customer successfully saved',
            ),
            duration: Duration(seconds: 2),
          ),
        );

        Navigator.pop(context, true);
      }
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            widget.isEditMode
                ? 'Unable to update customer: $e'
                : 'Unable to save customer: $e',
          ),
        ),
      );

      setState(() {
        isSaving = false;
      });
    }
  }

  // ==========================================================
  // INPUT FIELD
  // ==========================================================

  Widget inputField({
    required String label,
    required IconData icon,
    required TextEditingController controller,
    TextInputType? keyboardType,
    int maxLines = 1,
    bool textCapitalization = false,
    Widget? suffix,
    Widget? suffixIcon,
    String? helperText,
    ValueChanged<String>? onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: TextField(
        controller: controller,
        keyboardType: keyboardType,
        maxLines: maxLines,
        textCapitalization: textCapitalization
            ? TextCapitalization.characters
            : TextCapitalization.none,
        onChanged: onChanged,
        style: TextStyle(
          fontSize: 14.5,
          fontWeight: FontWeight.w600,
          color: Theme.of(context).colorScheme.onSurface,
        ),
        decoration: InputDecoration(
          labelText: label,
          labelStyle: TextStyle(
            fontSize: 13,
            color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.68),
            fontWeight: FontWeight.w500,
          ),
          helperText: helperText,
          helperStyle: TextStyle(
            fontSize: 11,
            color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.52),
          ),
          prefixIcon: Icon(
            icon,
            color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.72),
            size: 20,
          ),
          suffix: suffix,
          suffixIcon: suffixIcon,
          filled: true,
          fillColor: Theme.of(context).scaffoldBackgroundColor,
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide(
              color: Theme.of(context).dividerColor,
            ),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide(
              color: Theme.of(context).dividerColor,
            ),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(
              color: Color(0xFF00897B),
              width: 1.8,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildGstDetailsCard() {
    final d = _gstDetails!;
    final isOnline = d.isOnlineVerified;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Container(
      margin: const EdgeInsets.only(bottom: 15),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isOnline ? Colors.green.shade400 : theme.dividerColor,
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.16 : 0.03),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isOnline ? Icons.verified_rounded : Icons.info_outline_rounded,
                color: isOnline
                    ? (isDark ? Colors.green.shade300 : const Color(0xFF0F172A))
                    : theme.colorScheme.onSurface.withValues(alpha: 0.78),
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isOnline
                      ? 'GST Verified (${d.status.isNotEmpty ? d.status : "ACTIVE"})'
                      : 'GST Detected (${d.state})',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                    color: theme.colorScheme.onSurface,
                  ),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.key_rounded, size: 18, color: Colors.grey),
                tooltip: 'Configure GST API Key',
                onPressed: () => _showGstApiKeyDialog(d),
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'State: ${d.state} (${d.stateCode})  •  PAN: ${d.pan}',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: theme.colorScheme.onSurface,
            ),
          ),
          if (d.constitution.isNotEmpty)
            Text(
              'Entity: ${d.constitution}',
              style: TextStyle(
                fontSize: 11.5,
                color: theme.colorScheme.onSurface.withValues(alpha: 0.65),
              ),
            ),
          if (isOnline && d.tradeName.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              'Trade: ${d.tradeName}',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: isDark ? Colors.green.shade300 : Colors.green.shade900,
              ),
            ),
          ],
          if (!isOnline && d.message != null && d.message!.isNotEmpty) ...[
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: isDark
                    ? Colors.orange.withValues(alpha: 0.14)
                    : Colors.orange.shade50,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(
                  color: isDark
                      ? Colors.orange.withValues(alpha: 0.35)
                      : Colors.orange.shade200,
                ),
              ),
              child: Text(
                d.message!,
                style: TextStyle(
                  fontSize: 11,
                  color: isDark ? Colors.orange.shade200 : Colors.orange.shade900,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
          if (!isOnline) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: SizedBox(
                    height: 38,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: isDark
                            ? const Color(0xFF1E3A8A)
                            : const Color(0xFF0F172A),
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        elevation: 0,
                      ),
                      onPressed: _isFetchingGst ? null : _fetchGstDetails,
                      icon: _isFetchingGst
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.cloud_download_outlined, size: 16),
                      label: Text(
                        _isFetchingGst ? 'Fetching...' : 'Fetch Online Details',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: SizedBox(
                    height: 38,
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: theme.colorScheme.onSurface,
                        side: BorderSide(color: theme.dividerColor),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      onPressed: () {
                        if (d.pan.isNotEmpty) panController.text = d.pan;
                        if (addressController.text.trim().isEmpty && d.state.isNotEmpty) {
                          addressController.text = '${d.state}, India';
                        }
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              '✅ Offline PAN (${d.pan}) & State (${d.state}) auto-filled',
                            ),
                            backgroundColor: Colors.teal.shade700,
                            duration: const Duration(seconds: 2),
                          ),
                        );
                      },
                      icon: const Icon(Icons.flash_on_rounded, size: 16, color: Colors.amber),
                      label: const Text(
                        'Apply Offline',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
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

  // ==========================================================
  // BUILD
  // ==========================================================

  @override
  Widget build(BuildContext context) {
    final editMode = widget.isEditMode;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    const allowedSchemes = {
      'REGULAR_MONTHLY',
      'QRMP_QUARTERLY',
      'COMPOSITION_CMP08',
      'UNREGISTERED',
    };

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,

      // ======================================================
      // APP BAR
      // ======================================================

      appBar: AppBar(
        backgroundColor: const Color(0xFF0F172A),
        foregroundColor: Colors.white,
        elevation: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              editMode ? 'Edit Customer Profile' : 'Add New Customer',
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
            ),
            const Text(
              'PS Tax Consultancy • Client Master Setup',
              style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
            ),
          ],
        ),
      ),

      // ======================================================
      // BODY
      // ======================================================

      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 36),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // =================================================
            // EXECUTIVE HEADER CARD
            // =================================================
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [
                    Color(0xFF0F172A),
                    Color(0xFF1E293B),
                  ],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: const Color(0xFF334155), width: 1.2),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.12),
                    blurRadius: 14,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Row(
                children: [
                  Container(
                    width: 52,
                    height: 52,
                    padding: const EdgeInsets.all(2.5),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: const Color(0xFFE2E8F0),
                        width: 1.2,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.2),
                          blurRadius: 6,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(11),
                      child: Image.asset(
                        'assets/images/ps_tax_consultancy_logo.png',
                        fit: BoxFit.contain,
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              editMode
                                  ? 'Update Client Profile'
                                  : 'Client Master Onboarding',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 16.5,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.2,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        const Text(
                          'GSTIN auto-fetch, PAN verification & KYC setup',
                          style: TextStyle(
                            color: Color(0xFF94A3B8),
                            fontSize: 11.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 18),

            // =================================================
            // GST AUTO-FILL & TAX SECTION CARD
            // =================================================
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: theme.cardColor,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: theme.dividerColor),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.16 : 0.03),
                    blurRadius: 10,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(6),
                            decoration: BoxDecoration(
                              color: theme.scaffoldBackgroundColor,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Icon(
                              Icons.verified_user_rounded,
                              color: theme.colorScheme.onSurface,
                              size: 18,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'Tax Identification & GSTIN',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: theme.colorScheme.onSurface,
                            ),
                          ),
                        ],
                      ),
                      IconButton(
                        tooltip: 'Configure GST API Key',
                        icon: Icon(
                          Icons.vpn_key_rounded,
                          size: 18,
                          color: theme.colorScheme.onSurface.withValues(alpha: 0.65),
                        ),
                        onPressed: () {
                          final dummy = _gstDetails ??
                              GstLookupService.parseOffline(gstinController.text);
                          _showGstApiKeyDialog(dummy);
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Enter 15-digit GSTIN to auto-fetch Business Name, PAN, and Registered Address.',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.65),
                    ),
                  ),
                  const SizedBox(height: 14),

                  inputField(
                    label: 'GSTIN (15 Digits)',
                    icon: Icons.receipt_long_rounded,
                    controller: gstinController,
                    textCapitalization: true,
                    suffixIcon: Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: gstinController.text.trim().length >= 15
                          ? ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: isDark
                                    ? const Color(0xFF1E3A8A)
                                    : const Color(0xFF0F172A),
                                foregroundColor: Colors.white,
                                elevation: 0,
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 0),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                              onPressed: _isFetchingGst ? null : _fetchGstDetails,
                              icon: _isFetchingGst
                                  ? const SizedBox(
                                      width: 12,
                                      height: 12,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : const Icon(Icons.cloud_download_rounded, size: 14),
                              label: Text(
                                _isFetchingGst ? 'Fetching...' : 'Auto-Fetch',
                                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                              ),
                            )
                          : null,
                    ),
                  ),

                  if (_gstDetails != null && _gstDetails!.gstin.length >= 15) ...[
                    _buildGstDetailsCard(),
                  ],

                  inputField(
                    label: 'PAN (Auto-filled from GSTIN)',
                    icon: Icons.badge_rounded,
                    controller: panController,
                    textCapitalization: true,
                  ),
                ],
              ),
            ),

            const SizedBox(height: 18),

            // =================================================
            // CLIENT MASTER CONTACT DETAILS CARD
            // =================================================
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: theme.cardColor,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: theme.dividerColor),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.16 : 0.03),
                    blurRadius: 10,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: (isDark
                                  ? const Color(0xFF60A5FA)
                                  : const Color(0xFF1E3A8A))
                              .withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Icon(
                          Icons.contact_mail_rounded,
                          color: isDark
                              ? const Color(0xFF60A5FA)
                              : const Color(0xFF1E3A8A),
                          size: 18,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'Customer & Contact Information',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: theme.colorScheme.onSurface,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),

                  inputField(
                    label: 'Customer / Proprietor Name *',
                    icon: Icons.person_rounded,
                    controller: nameController,
                  ),

                  inputField(
                    label: 'Business / Trade Name',
                    icon: Icons.store_rounded,
                    controller: businessController,
                  ),

                  inputField(
                    label: 'Mobile Number *',
                    icon: Icons.phone_android_rounded,
                    controller: mobileController,
                    keyboardType: TextInputType.phone,
                  ),

                  inputField(
                    label: 'Email Address',
                    icon: Icons.alternate_email_rounded,
                    controller: emailController,
                    keyboardType: TextInputType.emailAddress,
                  ),

                  inputField(
                    label: 'Office / Billing Address',
                    icon: Icons.place_rounded,
                    controller: addressController,
                    maxLines: 3,
                  ),
                ],
              ),
            ),

            const SizedBox(height: 18),

            // =================================================
            // COMPLIANCE EXPIRIES & MILESTONES CARD
            // =================================================
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: theme.cardColor,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: theme.dividerColor),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.16 : 0.03),
                    blurRadius: 10,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: const Color(0xFFD97706).withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Icon(
                          Icons.event_note_rounded,
                          color: Color(0xFFD97706),
                          size: 18,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'Compliance Milestones & Expiries',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: theme.colorScheme.onSurface,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),

                  DropdownButtonFormField<String>(
                    initialValue: allowedSchemes.contains(_gstScheme)
                        ? _gstScheme
                        : 'REGULAR_MONTHLY',
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: 'GST Return Filing Scheme',
                      filled: true,
                      fillColor: theme.scaffoldBackgroundColor,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide(color: theme.dividerColor),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide(color: theme.dividerColor),
                      ),
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: 'REGULAR_MONTHLY',
                        child: Text(
                          'Regular Monthly (GSTR-1 11th / 3B 20th)',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      DropdownMenuItem(
                        value: 'QRMP_QUARTERLY',
                        child: Text(
                          'QRMP Quarterly (IFF 13th / 3B 22nd)',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      DropdownMenuItem(
                        value: 'COMPOSITION_CMP08',
                        child: Text(
                          'Composition Dealer (CMP-08 / GSTR-4)',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      DropdownMenuItem(
                        value: 'UNREGISTERED',
                        child: Text(
                          'Unregistered / Only ITR & Misc',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                    onChanged: (v) {
                      if (v != null) setState(() => _gstScheme = v);
                    },
                  ),

                  const SizedBox(height: 14),

                  // DSC Expiry Picker
                  Container(
                    decoration: BoxDecoration(
                      color: theme.scaffoldBackgroundColor,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: theme.dividerColor),
                    ),
                    child: ListTile(
                      leading: const Icon(
                        Icons.security_rounded,
                        color: Color(0xFF00897B),
                        size: 22,
                      ),
                      title: Text(
                        _dscExpiryDate != null
                            ? 'DSC Expiry: ${_dscExpiryDate!.day.toString().padLeft(2, '0')}-${_dscExpiryDate!.month.toString().padLeft(2, '0')}-${_dscExpiryDate!.year}'
                            : 'Digital Signature (DSC) Expiry Date',
                        style: TextStyle(
                          fontSize: 13.5,
                          color: _dscExpiryDate != null
                              ? theme.colorScheme.onSurface
                              : theme.colorScheme.onSurface.withValues(alpha: 0.65),
                          fontWeight: _dscExpiryDate != null
                              ? FontWeight.w700
                              : FontWeight.normal,
                        ),
                      ),
                      subtitle: Text(
                        'Automatic renewal tracker for tax filings',
                        style: TextStyle(
                          fontSize: 11,
                          color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
                        ),
                      ),
                      trailing: _dscExpiryDate != null
                          ? IconButton(
                              icon: const Icon(Icons.clear, size: 18),
                              onPressed: () => setState(() => _dscExpiryDate = null),
                            )
                          : const Icon(Icons.calendar_month_rounded, color: Color(0xFF64748B)),
                      onTap: () async {
                        final rawInitial = _dscExpiryDate ?? DateTime.now();
                        final dscMin = DateTime(2020);
                        final dscMax = DateTime(2040);
                        final clampedInitial = rawInitial.isBefore(dscMin)
                            ? dscMin
                            : (rawInitial.isAfter(dscMax) ? dscMax : rawInitial);
                        final picked = await showDatePicker(
                          context: context,
                          initialDate: clampedInitial,
                          firstDate: dscMin,
                          lastDate: dscMax,
                          helpText: 'Select DSC Expiry Date',
                        );
                        if (!mounted) return;
                        if (picked != null) {
                          setState(() => _dscExpiryDate = picked);
                        }
                      },
                    ),
                  ),

                  const SizedBox(height: 12),

                  // Date of Birth / Incorporation Picker
                  Container(
                    decoration: BoxDecoration(
                      color: theme.scaffoldBackgroundColor,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: theme.dividerColor),
                    ),
                    child: ListTile(
                      leading: const Icon(
                        Icons.cake_rounded,
                        color: Color(0xFFE11D48),
                        size: 22,
                      ),
                      title: Text(
                        _dobDate != null
                            ? 'Birthday: ${_dobDate!.day.toString().padLeft(2, '0')}-${_dobDate!.month.toString().padLeft(2, '0')}-${_dobDate!.year}'
                            : 'Date of Birth / Anniversary (Optional)',
                        style: TextStyle(
                          fontSize: 13.5,
                          color: _dobDate != null
                              ? theme.colorScheme.onSurface
                              : theme.colorScheme.onSurface.withValues(alpha: 0.65),
                          fontWeight: _dobDate != null
                              ? FontWeight.w700
                              : FontWeight.normal,
                        ),
                      ),
                      subtitle: Text(
                        'Used for annual client greeting posters',
                        style: TextStyle(
                          fontSize: 11,
                          color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
                        ),
                      ),
                      trailing: _dobDate != null
                          ? IconButton(
                              icon: const Icon(Icons.clear, size: 18),
                              onPressed: () => setState(() => _dobDate = null),
                            )
                          : const Icon(Icons.calendar_month_rounded, color: Color(0xFF64748B)),
                      onTap: () async {
                        final dobMin = DateTime(1940);
                        final dobMax = DateTime.now();
                        final rawInitial = _dobDate ?? DateTime(1990, 1, 1);
                        final clampedInitial = rawInitial.isBefore(dobMin)
                            ? dobMin
                            : (rawInitial.isAfter(dobMax) ? dobMax : rawInitial);
                        final picked = await showDatePicker(
                          context: context,
                          initialDate: clampedInitial,
                          firstDate: dobMin,
                          lastDate: dobMax,
                          helpText: 'Select Date of Birth',
                        );
                        if (!mounted) return;
                        if (picked != null) {
                          setState(() => _dobDate = picked);
                        }
                      },
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 24),

            // =================================================
            // EXECUTIVE SAVE / UPDATE BUTTON
            // =================================================
            SizedBox(
              width: double.infinity,
              height: 54,
              child: ElevatedButton.icon(
                onPressed: isSaving ? null : saveCustomer,
                style: ElevatedButton.styleFrom(
                  backgroundColor: isDark
                      ? const Color(0xFF1E3A8A)
                      : const Color(0xFF0F172A),
                  foregroundColor: Colors.white,
                  elevation: 2,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: const BorderSide(
                      color: Color(0xFF334155),
                      width: 1.2,
                    ),
                  ),
                ),
                icon: isSaving
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: Colors.white,
                        ),
                      )
                    : Icon(
                        editMode ? Icons.check_circle_rounded : Icons.how_to_reg_rounded,
                        color: Colors.white,
                      ),
                label: Text(
                  isSaving
                      ? editMode
                          ? 'Updating Client...'
                          : 'Onboarding Client...'
                      : editMode
                          ? 'Update Client Profile'
                          : 'Save & Onboard Client',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.4,
                  ),
                ),
              ),
            ),

            const SizedBox(height: 12),
            const Center(
              child: Text(
                '🔒 Secured & Synced with PS Tax Cloud Database',
                style: TextStyle(
                  color: Color(0xFF94A3B8),
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}