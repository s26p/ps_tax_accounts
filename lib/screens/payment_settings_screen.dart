import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/firestore_sync_service.dart';
import '../widgets/mnc_toggle_switch.dart';

class PaymentSettingsScreen extends StatefulWidget {
  const PaymentSettingsScreen({super.key});

  @override
  State<PaymentSettingsScreen> createState() =>
      _PaymentSettingsScreenState();
}

class _PaymentSettingsScreenState
    extends State<PaymentSettingsScreen> {
  static const Color primaryRed = Color(0xFF0F172A);
  static const Color darkBlack = Color(0xFF0F172A);
  static const Color background = Color(0xFFF8FAFC);

  String defaultPaymentMethod = 'UPI';

  bool cashEnabled = true;
  bool upiEnabled = true;
  bool bankTransferEnabled = true;
  bool cardEnabled = true;

  bool isLoading = true;
  bool isSaving = false;

  final List<String> paymentMethods = [
    'UPI',
    'Cash',
    'Bank Transfer',
    'Card',
  ];

  @override
  void initState() {
    super.initState();
    _loadPaymentSettings();
    FirestoreSyncService.instance.syncEventNotifier.addListener(_onRemoteSync);
  }

  void _onRemoteSync() {
    if (mounted && !isSaving) {
      _loadPaymentSettings();
    }
  }

  @override
  void dispose() {
    FirestoreSyncService.instance.syncEventNotifier
        .removeListener(_onRemoteSync);
    super.dispose();
  }

  Future<void> _loadPaymentSettings() async {
    try {
      final preferences =
          await SharedPreferences.getInstance();

      final rawDefault = preferences.getString('default_payment_method') ?? 'UPI';
      final loadedCash = preferences.getBool('payment_cash_enabled') ?? true;
      final loadedUpi = preferences.getBool('payment_upi_enabled') ?? true;
      final loadedBank = preferences.getBool('payment_bank_enabled') ?? true;
      final loadedCard = preferences.getBool('payment_card_enabled') ?? true;

      if (!mounted) return;

      setState(() {
        cashEnabled = loadedCash;
        upiEnabled = loadedUpi;
        bankTransferEnabled = loadedBank;
        cardEnabled = loadedCard;
        defaultPaymentMethod = paymentMethods.contains(rawDefault)
            ? rawDefault
            : _firstEnabledMethod();
        if (!_isDefaultMethodEnabled()) {
          defaultPaymentMethod = _firstEnabledMethod();
        }
        isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        isLoading = false;
      });

      _showMessage(
        'Unable to load payment settings.',
      );
    }
  }

  Future<void> _savePaymentSettings() async {
    if (!_isDefaultMethodEnabled()) {
      _showMessage(
        'Please select an enabled payment method as default.',
      );
      return;
    }

    setState(() {
      isSaving = true;
    });

    try {
      final preferences =
          await SharedPreferences.getInstance();

      await preferences.setString(
        'default_payment_method',
        defaultPaymentMethod,
      );

      await preferences.setBool(
        'payment_cash_enabled',
        cashEnabled,
      );

      await preferences.setBool(
        'payment_upi_enabled',
        upiEnabled,
      );

      await preferences.setBool(
        'payment_bank_enabled',
        bankTransferEnabled,
      );

      await preferences.setBool(
        'payment_card_enabled',
        cardEnabled,
      );
      FirestoreSyncService.markAppSettingsDirtyAndSync();

      if (!mounted) return;

      setState(() {
        isSaving = false;
      });

      _showMessage(
        'Payment settings saved successfully.',
      );
    } catch (e) {
      if (!mounted) return;

      setState(() {
        isSaving = false;
      });

      _showMessage(
        'Unable to save payment settings.',
      );
    }
  }

  Future<void> _resetPaymentSettings() async {
    if (isSaving) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          title: const Text(
            'Reset Payment Settings',
            style: TextStyle(
              fontWeight: FontWeight.bold,
            ),
          ),
          content: const Text(
            'Reset payment settings to the default values?',
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(
                  dialogContext,
                  false,
                );
              },
              child: const Text('CANCEL'),
            ),
            ElevatedButton(
              onPressed: () {
                Navigator.pop(
                  dialogContext,
                  true,
                );
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: primaryRed,
                foregroundColor: Colors.white,
              ),
              child: const Text('RESET'),
            ),
          ],
        );
      },
    );

    if (confirmed != true || !mounted) return;
    setState(() => isSaving = true);

    try {
      final preferences =
          await SharedPreferences.getInstance();

      await preferences.setString(
        'default_payment_method',
        'UPI',
      );

      await preferences.setBool(
        'payment_cash_enabled',
        true,
      );

      await preferences.setBool(
        'payment_upi_enabled',
        true,
      );

      await preferences.setBool(
        'payment_bank_enabled',
        true,
      );

      await preferences.setBool(
        'payment_card_enabled',
        true,
      );
      FirestoreSyncService.markAppSettingsDirtyAndSync();

      if (!mounted) return;

      setState(() {
        defaultPaymentMethod = 'UPI';
        cashEnabled = true;
        upiEnabled = true;
        bankTransferEnabled = true;
        cardEnabled = true;
      });

      _showMessage(
        'Payment settings reset successfully.',
      );
    } catch (e) {
      if (!mounted) return;

      _showMessage(
        'Unable to reset payment settings.',
      );
    } finally {
      if (mounted) {
        setState(() => isSaving = false);
      }
    }
  }

  String _firstEnabledMethod() {
    if (upiEnabled) return 'UPI';
    if (cashEnabled) return 'Cash';
    if (bankTransferEnabled) return 'Bank Transfer';
    if (cardEnabled) return 'Card';
    return 'UPI';
  }

  bool _isDefaultMethodEnabled() {
    switch (defaultPaymentMethod) {
      case 'Cash':
        return cashEnabled;
      case 'UPI':
        return upiEnabled;
      case 'Bank Transfer':
        return bankTransferEnabled;
      case 'Card':
        return cardEnabled;
      default:
        return false;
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

  Widget _paymentMethodTile({
    required IconData icon,
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return MncSwitchTile(
      icon: icon,
      title: title,
      subtitle: subtitle,
      value: value,
      onChanged: onChanged,
      iconColor: primaryRed,
      badgeText: value ? 'ACTIVE' : 'OFF',
    );
  }

  Widget _defaultMethodCard() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: Colors.grey.shade200,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(
              alpha: 0.035,
            ),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment:
            CrossAxisAlignment.start,
        children: [
          const Text(
            'DEFAULT PAYMENT METHOD',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: Colors.black54,
              letterSpacing: 0.5,
            ),
          ),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            key: ValueKey(defaultPaymentMethod),
            initialValue: paymentMethods.contains(defaultPaymentMethod)
                ? defaultPaymentMethod
                : 'UPI',
            decoration: InputDecoration(
              prefixIcon: const Icon(
                Icons.account_balance_wallet_outlined,
                color: primaryRed,
              ),
              border: OutlineInputBorder(
                borderRadius:
                    BorderRadius.circular(14),
              ),
              enabledBorder:
                  OutlineInputBorder(
                borderRadius:
                    BorderRadius.circular(14),
                borderSide: BorderSide(
                  color: Colors.grey.shade300,
                ),
              ),
              focusedBorder:
                  const OutlineInputBorder(
                borderRadius:
                    BorderRadius.all(
                  Radius.circular(14),
                ),
                borderSide: BorderSide(
                  color: primaryRed,
                  width: 1.5,
                ),
              ),
            ),
            items: paymentMethods
                .map(
                  (method) =>
                      DropdownMenuItem<String>(
                    value: method,
                    child: Text(method),
                  ),
                )
                .toList(),
            onChanged: (value) {
              if (value == null) return;

              setState(() {
                defaultPaymentMethod = value;
              });
            },
          ),
        ],
      ),
    );
  }

  Widget _infoCard() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: const Color(0xFFE2E8F0),
        ),
      ),
      child: const Row(
        crossAxisAlignment:
            CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.info_outline_rounded,
            color: Color(0xFF0F172A),
          ),
          SizedBox(width: 12),
          Expanded(
            child: Text(
              'Payment Settings controls the payment methods available '
              'for customer payment records. The selected default method '
              'can be used as the preferred payment option.',
              style: TextStyle(
                fontSize: 12,
                color: Colors.black87,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: background,
      appBar: AppBar(
        title: const Text(
          'Payment Settings',
          style: TextStyle(
            fontWeight: FontWeight.bold,
          ),
        ),
        backgroundColor: Colors.white,
        foregroundColor: darkBlack,
        elevation: 0,
      ),
      body: SafeArea(
        child: isLoading
            ? const Center(
                child: CircularProgressIndicator(
                  color: primaryRed,
                ),
              )
            : SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius:
                            BorderRadius.circular(22),
                        border: Border.all(
                          color: Colors.grey.shade300,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color:
                                Colors.black.withValues(
                              alpha: 0.05,
                            ),
                            blurRadius: 15,
                            offset:
                                const Offset(0, 6),
                          ),
                        ],
                      ),
                      child: Column(
                        children: [
                          Container(
                            width: 72,
                            height: 72,
                            decoration:
                                BoxDecoration(
                              color: primaryRed
                                  .withValues(
                                alpha: 0.10,
                              ),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons
                                  .payments_rounded,
                              size: 38,
                              color: primaryRed,
                            ),
                          ),
                          const SizedBox(height: 14),
                          const Text(
                            'Payment Settings',
                            style: TextStyle(
                              fontSize: 21,
                              fontWeight:
                                  FontWeight.bold,
                              color: darkBlack,
                            ),
                          ),
                          const SizedBox(height: 6),
                          const Text(
                            'Manage payment method preferences',
                            textAlign:
                                TextAlign.center,
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.black54,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),
                    _defaultMethodCard(),
                    const SizedBox(height: 20),
                    const Align(
                      alignment:
                          Alignment.centerLeft,
                      child: Text(
                        'PAYMENT METHODS',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: Colors.black54,
                          letterSpacing: 0.5,
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    _paymentMethodTile(
                      icon:
                          Icons.currency_rupee_rounded,
                      title: 'Cash',
                      subtitle:
                          'Allow cash payment records',
                      value: cashEnabled,
                      onChanged: (value) {
                        if (!value &&
                            !_hasAnotherMethod(
                              'Cash',
                            )) {
                          _showMessage(
                            'At least one payment method must remain enabled.',
                          );
                          return;
                        }

                        setState(() {
                          cashEnabled = value;
                          if (!value && defaultPaymentMethod == 'Cash') {
                            defaultPaymentMethod = _firstEnabledMethod();
                          }
                        });
                      },
                    ),
                    _paymentMethodTile(
                      icon:
                          Icons.qr_code_2_rounded,
                      title: 'UPI',
                      subtitle:
                          'Allow UPI payment records',
                      value: upiEnabled,
                      onChanged: (value) {
                        if (!value &&
                            !_hasAnotherMethod(
                              'UPI',
                            )) {
                          _showMessage(
                            'At least one payment method must remain enabled.',
                          );
                          return;
                        }

                        setState(() {
                          upiEnabled = value;
                          if (!value && defaultPaymentMethod == 'UPI') {
                            defaultPaymentMethod = _firstEnabledMethod();
                          }
                        });
                      },
                    ),
                    _paymentMethodTile(
                      icon:
                          Icons.account_balance_rounded,
                      title: 'Bank Transfer',
                      subtitle:
                          'Allow bank transfer payment records',
                      value: bankTransferEnabled,
                      onChanged: (value) {
                        if (!value &&
                            !_hasAnotherMethod(
                              'Bank Transfer',
                            )) {
                          _showMessage(
                            'At least one payment method must remain enabled.',
                          );
                          return;
                        }

                        setState(() {
                          bankTransferEnabled = value;
                          if (!value && defaultPaymentMethod == 'Bank Transfer') {
                            defaultPaymentMethod = _firstEnabledMethod();
                          }
                        });
                      },
                    ),
                    _paymentMethodTile(
                      icon:
                          Icons.credit_card_rounded,
                      title: 'Card',
                      subtitle:
                          'Allow card payment records',
                      value: cardEnabled,
                      onChanged: (value) {
                        if (!value &&
                            !_hasAnotherMethod(
                              'Card',
                            )) {
                          _showMessage(
                            'At least one payment method must remain enabled.',
                          );
                          return;
                        }

                        setState(() {
                          cardEnabled = value;
                          if (!value && defaultPaymentMethod == 'Card') {
                            defaultPaymentMethod = _firstEnabledMethod();
                          }
                        });
                      },
                    ),
                    const SizedBox(height: 4),
                    _infoCard(),
                    const SizedBox(height: 20),
                    SizedBox(
                      width: double.infinity,
                      height: 52,
                      child: ElevatedButton.icon(
                        onPressed:
                            isSaving
                                ? null
                                : _savePaymentSettings,
                        icon: isSaving
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child:
                                    CircularProgressIndicator(
                                  strokeWidth: 2.3,
                                  color:
                                      Colors.white,
                                ),
                              )
                            : const Icon(
                                Icons.save_rounded,
                              ),
                        label: Text(
                          isSaving
                              ? 'SAVING...'
                              : 'SAVE PAYMENT SETTINGS',
                          style: const TextStyle(
                            fontWeight:
                                FontWeight.bold,
                          ),
                        ),
                        style:
                            ElevatedButton.styleFrom(
                          backgroundColor:
                              primaryRed,
                          foregroundColor:
                              Colors.white,
                          elevation: 0,
                          shape:
                              RoundedRectangleBorder(
                            borderRadius:
                                BorderRadius.circular(
                              15,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: OutlinedButton.icon(
                        onPressed:
                            isSaving ? null : _resetPaymentSettings,
                        icon: const Icon(
                          Icons.restart_alt_rounded,
                        ),
                        label: const Text(
                          'RESET PAYMENT SETTINGS',
                          style: TextStyle(
                            fontWeight:
                                FontWeight.bold,
                          ),
                        ),
                        style:
                            OutlinedButton.styleFrom(
                          foregroundColor:
                              primaryRed,
                          side: const BorderSide(
                            color: primaryRed,
                          ),
                          shape:
                              RoundedRectangleBorder(
                            borderRadius:
                                BorderRadius.circular(
                              14,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                  ],
                ),
              ),
      ),
    );
  }

  bool _hasAnotherMethod(String currentMethod) {
    int enabledCount = 0;

    if (cashEnabled) enabledCount++;
    if (upiEnabled) enabledCount++;
    if (bankTransferEnabled) enabledCount++;
    if (cardEnabled) enabledCount++;

    if (currentMethod == defaultPaymentMethod &&
        enabledCount <= 1) {
      return false;
    }

    return enabledCount > 1;
  }
}

