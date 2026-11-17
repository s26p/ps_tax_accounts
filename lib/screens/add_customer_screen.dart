import 'package:flutter/material.dart';

import '../database/database_helper.dart';
import '../services/firestore_sync_service.dart';
import '../services/gst_lookup_service.dart';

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
        _dscExpiryDate = DateTime.tryParse(dscStr);
      }

      final dobStr = customer['dob']?.toString();
      if (dobStr != null && dobStr.isNotEmpty) {
        _dobDate = DateTime.tryParse(dobStr);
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

    if (!mounted) return;

    if (currentKey != null) keyController.text = currentKey;
    if (currentClientId != null) clientIdController.text = currentClientId;

    String selectedProvider = currentProvider;

    await showDialog(
      context: context,
      builder: (ctx) {
        bool isDialogSaving = false;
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
                      color: Colors.red.shade50,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.key_rounded,
                      color: Color(0xFFB91C1C),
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
                        color: Colors.grey.shade100,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.grey.shade300),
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

                    const Text(
                      'Select API Provider:',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: Colors.black87,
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
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          '✅ PAN (${details.pan}) & State (${details.state}) auto-filled',
                        ),
                        backgroundColor: Colors.teal.shade700,
                      ),
                    );
                  },
                  child: const Text('Use Offline PAN'),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFB91C1C),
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
                            clientIdController.text.trim(),
                          );
                          if (!ctx.mounted) return;
                          Navigator.pop(ctx);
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
  }

  // ==========================================================
  // SAVE / UPDATE CUSTOMER
  // ==========================================================

  Future<void> saveCustomer() async {
    FocusScope.of(context).unfocus();

    // --------------------------------------------------------
    // VALIDATION
    // --------------------------------------------------------

    if (nameController.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Please enter customer name',
          ),
        ),
      );
      return;
    }

    if (mobileController.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Please enter mobile number',
          ),
        ),
      );
      return;
    }

    setState(() {
      isSaving = true;
    });

    final customer = <String, dynamic>{
      'name': nameController.text.trim(),
      'business_name': businessController.text.trim(),
      'mobile': mobileController.text.trim(),
      'email': emailController.text.trim(),
      'address': addressController.text.trim(),
      'gstin': gstinController.text.trim().toUpperCase(),
      'pan': panController.text.trim().toUpperCase(),
      'dsc_expiry_date':
          _dscExpiryDate?.toIso8601String().split('T').first,
      'dob':
          _dobDate?.toIso8601String().split('T').first,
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
            : int.parse(originalId.toString());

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
      padding: const EdgeInsets.only(bottom: 15),
      child: TextField(
        controller: controller,
        keyboardType: keyboardType,
        maxLines: maxLines,
        textCapitalization: textCapitalization
            ? TextCapitalization.characters
            : TextCapitalization.none,
        onChanged: onChanged,
        decoration: InputDecoration(
          labelText: label,
          helperText: helperText,
          prefixIcon: Icon(
            icon,
            color: Colors.red.shade700,
          ),
          suffix: suffix,
          suffixIcon: suffixIcon,
          filled: true,
          fillColor: Colors.white,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide(
              color: Colors.grey.shade300,
            ),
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
              color: Color(0xFFB91C1C),
              width: 1.5,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildGstDetailsCard() {
    final d = _gstDetails!;
    final isOnline = d.isOnlineVerified;

    return Container(
      margin: const EdgeInsets.only(bottom: 15),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isOnline ? Colors.green.shade400 : Colors.red.shade200,
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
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
                color: isOnline ? Colors.green.shade600 : const Color(0xFFB91C1C),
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
                    color: isOnline ? Colors.green.shade800 : const Color(0xFF0F172A),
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
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: Color(0xFF222222),
            ),
          ),
          if (d.constitution.isNotEmpty)
            Text(
              'Entity: ${d.constitution}',
              style: const TextStyle(fontSize: 11.5, color: Colors.black54),
            ),
          if (isOnline && d.tradeName.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              'Trade: ${d.tradeName}',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: Colors.green.shade900,
              ),
            ),
          ],
          if (!isOnline && d.message != null && d.message!.isNotEmpty) ...[
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.orange.shade50,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: Colors.orange.shade200),
              ),
              child: Text(
                d.message!,
                style: TextStyle(
                  fontSize: 11,
                  color: Colors.orange.shade900,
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
                        backgroundColor: const Color(0xFFB91C1C),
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
                        foregroundColor: const Color(0xFF0F172A),
                        side: BorderSide(color: Colors.grey.shade400),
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

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),

      // ======================================================
      // APP BAR
      // ======================================================

      appBar: AppBar(
        backgroundColor: const Color(0xFF0F172A),
        foregroundColor: Colors.white,
        elevation: 0,
        title: Text(
          editMode
              ? 'Edit Customer'
              : 'Add Customer',
          style: const TextStyle(
            fontWeight: FontWeight.bold,
          ),
        ),
      ),

      // ======================================================
      // BODY
      // ======================================================

      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          16,
          18,
          16,
          30,
        ),
        child: Column(
          crossAxisAlignment:
              CrossAxisAlignment.start,
          children: [

            // =================================================
            // HEADER CARD
            // =================================================

            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [
                    Color(0xFF0F172A),
                    Color(0xFF292929),
                  ],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius:
                    BorderRadius.circular(20),
              ),
              child: Row(
                children: [

                  Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(
                      color:
                          const Color(0xFFB91C1C),
                      borderRadius:
                          BorderRadius.circular(15),
                    ),
                    child: Icon(
                      editMode
                          ? Icons.edit_outlined
                          : Icons.person_add_alt_1_rounded,
                      color: Colors.white,
                      size: 27,
                    ),
                  ),

                  const SizedBox(width: 14),

                  Expanded(
                    child: Column(
                      crossAxisAlignment:
                          CrossAxisAlignment.start,
                      children: [
                        Text(
                          editMode
                              ? 'Edit Customer Details'
                              : 'Customer Details',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 19,
                            fontWeight:
                                FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          editMode
                              ? 'Update customer information'
                              : 'Add a new customer to your database',
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 12,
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
            // GST AUTO-FILL & TAX SECTION
            // =================================================
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.grey.shade300),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: const Color(0xFFB91C1C).withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Icon(
                          Icons.flash_on_rounded,
                          color: Color(0xFFB91C1C),
                          size: 18,
                        ),
                      ),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'GST Auto-Fetch (Quick Registration)',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF0F172A),
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'GST API Key Settings',
                        icon: const Icon(Icons.key_rounded, size: 18, color: Colors.grey),
                        onPressed: () {
                          final dummy = _gstDetails ??
                              GstLookupService.parseOffline(gstinController.text);
                          _showGstApiKeyDialog(dummy);
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Enter customer GSTIN to automatically fetch Legal Name, PAN, and Address.',
                    style: TextStyle(fontSize: 11.5, color: Colors.black54),
                  ),
                  const SizedBox(height: 12),
                  inputField(
                    label: 'GSTIN (15 Digits)',
                    icon: Icons.receipt_long_outlined,
                    controller: gstinController,
                    textCapitalization: true,
                    suffixIcon: Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: gstinController.text.trim().length >= 15
                          ? TextButton.icon(
                              style: TextButton.styleFrom(
                                foregroundColor: const Color(0xFFB91C1C),
                                padding: const EdgeInsets.symmetric(horizontal: 10),
                              ),
                              onPressed: _isFetchingGst ? null : _fetchGstDetails,
                              icon: _isFetchingGst
                                  ? const SizedBox(
                                      width: 14,
                                      height: 14,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Color(0xFFB91C1C),
                                      ),
                                    )
                                  : const Icon(Icons.search_rounded, size: 18),
                              label: Text(_isFetchingGst ? 'Fetching...' : 'Fetch'),
                            )
                          : null,
                    ),
                  ),
                  if (_gstDetails != null && _gstDetails!.gstin.length >= 15) ...[
                    _buildGstDetailsCard(),
                  ],
                  inputField(
                    label: 'PAN (Auto-filled from GSTIN)',
                    icon: Icons.badge_outlined,
                    controller: panController,
                    textCapitalization: true,
                  ),
                ],
              ),
            ),

            const SizedBox(height: 20),

            // =================================================
            // BASIC / CONTACT INFORMATION
            // =================================================
            const Text(
              'Customer & Contact Information',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: Color(0xFF0F172A),
              ),
            ),

            const SizedBox(height: 12),

            inputField(
              label: 'Customer / Proprietor Name *',
              icon: Icons.person_outline_rounded,
              controller: nameController,
            ),

            inputField(
              label: 'Business / Company Name',
              icon: Icons.business_outlined,
              controller: businessController,
            ),

            inputField(
              label: 'Mobile Number *',
              icon: Icons.phone_outlined,
              controller: mobileController,
              keyboardType: TextInputType.phone,
            ),

            inputField(
              label: 'Email Address',
              icon: Icons.email_outlined,
              controller: emailController,
              keyboardType: TextInputType.emailAddress,
            ),

            inputField(
              label: 'Address',
              icon: Icons.location_on_outlined,
              controller: addressController,
              maxLines: 3,
            ),

            const SizedBox(height: 8),

            Container(
              margin: const EdgeInsets.only(bottom: 16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: Colors.grey.shade300),
              ),
              child: ListTile(
                leading: const Icon(
                  Icons.verified_user_outlined,
                  color: Color(0xFFB91C1C),
                ),
                title: Text(
                  _dscExpiryDate != null
                      ? 'DSC Expiry: ${_dscExpiryDate!.day.toString().padLeft(2, '0')}-${_dscExpiryDate!.month.toString().padLeft(2, '0')}-${_dscExpiryDate!.year}'
                      : 'DSC Expiry Date (Optional)',
                  style: TextStyle(
                    fontSize: 14,
                    color: _dscExpiryDate != null
                        ? const Color(0xFF0F172A)
                        : Colors.grey.shade600,
                    fontWeight: _dscExpiryDate != null
                        ? FontWeight.w600
                        : FontWeight.normal,
                  ),
                ),
                subtitle: const Text(
                  'Digital Signature Certificate renewal tracker',
                  style: TextStyle(fontSize: 11, color: Colors.grey),
                ),
                trailing: _dscExpiryDate != null
                    ? IconButton(
                        icon: const Icon(Icons.clear, size: 20),
                        onPressed: () => setState(() => _dscExpiryDate = null),
                      )
                    : const Icon(Icons.calendar_month, color: Colors.grey),
                onTap: () async {
                  final picked = await showDatePicker(
                    context: context,
                    initialDate: _dscExpiryDate ?? DateTime.now(),
                    firstDate: DateTime(2020),
                    lastDate: DateTime(2040),
                    helpText: 'Select DSC Expiry Date',
                  );
                  if (!mounted) return;
                  if (picked != null) {
                    setState(() => _dscExpiryDate = picked);
                  }
                },
              ),
            ),

            const SizedBox(height: 14),

            // DATE OF BIRTH / BIRTHDAY TRACKER
            Container(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(15),
                border: Border.all(color: Colors.grey.shade200),
              ),
              child: ListTile(
                leading: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: Colors.pink.shade50,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    Icons.cake_rounded,
                    color: Colors.pink.shade700,
                    size: 22,
                  ),
                ),
                title: Text(
                  _dobDate != null
                      ? 'Birthday: ${_dobDate!.day.toString().padLeft(2, '0')}-${_dobDate!.month.toString().padLeft(2, '0')}-${_dobDate!.year}'
                      : 'Date of Birth / பிறந்த தேதி (Optional)',
                  style: TextStyle(
                    fontSize: 14,
                    color: _dobDate != null
                        ? const Color(0xFF0F172A)
                        : Colors.grey.shade600,
                    fontWeight: _dobDate != null
                        ? FontWeight.w600
                        : FontWeight.normal,
                  ),
                ),
                subtitle: const Text(
                  'Used for greeting cards and birthday wishes',
                  style: TextStyle(fontSize: 11, color: Colors.grey),
                ),
                trailing: _dobDate != null
                    ? IconButton(
                        icon: const Icon(Icons.clear, size: 20),
                        onPressed: () => setState(() => _dobDate = null),
                      )
                    : const Icon(Icons.calendar_month, color: Colors.grey),
                onTap: () async {
                  final picked = await showDatePicker(
                    context: context,
                    initialDate: _dobDate ?? DateTime(1990, 1, 1),
                    firstDate: DateTime(1940),
                    lastDate: DateTime.now(),
                    helpText: 'Select Date of Birth (பிறந்த தேதி)',
                  );
                  if (!mounted) return;
                  if (picked != null) {
                    setState(() => _dobDate = picked);
                  }
                },
              ),
            ),

            const SizedBox(height: 8),

            // =================================================
            // SAVE / UPDATE BUTTON
            // =================================================

            SizedBox(
              width: double.infinity,
              height: 54,
              child: ElevatedButton.icon(
                onPressed:
                    isSaving ? null : saveCustomer,
                style: ElevatedButton.styleFrom(
                  backgroundColor:
                      const Color(0xFFB91C1C),
                  foregroundColor:
                      Colors.white,
                  disabledBackgroundColor:
                      Colors.grey.shade400,
                  shape:
                      RoundedRectangleBorder(
                    borderRadius:
                        BorderRadius.circular(15),
                  ),
                  elevation: 2,
                ),
                icon: isSaving
                    ? const SizedBox(
                        width: 21,
                        height: 21,
                        child:
                            CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: Colors.white,
                        ),
                      )
                    : Icon(
                        editMode
                            ? Icons
                                .save_as_rounded
                            : Icons.save_rounded,
                      ),
                label: Text(
                  isSaving
                      ? editMode
                          ? 'Updating...'
                          : 'Saving...'
                      : editMode
                          ? 'Update Customer'
                          : 'Save Customer',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight:
                        FontWeight.bold,
                  ),
                ),
              ),
            ),

            const SizedBox(height: 14),

            // =================================================
            // REQUIRED FIELD NOTE
            // =================================================

            const Center(
              child: Text(
                '* Required fields',
                style: TextStyle(
                  color: Colors.black45,
                  fontSize: 11,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}