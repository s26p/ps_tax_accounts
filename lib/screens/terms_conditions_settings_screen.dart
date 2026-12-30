
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/firestore_sync_service.dart';
import '../theme/app_theme.dart';
import '../widgets/mnc_toggle_switch.dart';

class TermsConditionsSettingsScreen extends StatefulWidget {
  const TermsConditionsSettingsScreen({super.key});

  @override
  State<TermsConditionsSettingsScreen> createState() =>
      _TermsConditionsSettingsScreenState();
}

class _TermsConditionsSettingsScreenState
    extends State<TermsConditionsSettingsScreen> {
  static const String _storageKey = 'invoice_terms_conditions';

  final TextEditingController _termsController =
      TextEditingController();

  bool _isLoading = true;
  bool _isSaving = false;
  bool _includeTermsInInvoice = true;

  @override
  void initState() {
    super.initState();
    _loadSettings();
    FirestoreSyncService.instance.syncEventNotifier.addListener(_onRemoteSync);
  }

  void _onRemoteSync() {
    if (mounted && !_isSaving) {
      _loadSettings();
    }
  }

  Future<void> _loadSettings() async {
    try {
      final preferences = await SharedPreferences.getInstance();

      final savedTerms = preferences.getStringList(_storageKey);

      if (!mounted) return;

      _termsController.text = savedTerms?.join('\n') ??
          'Payment terms are as agreed from date of invoice generation.\n'
              'Please mention the invoice number in transaction advice.\n'
              'Any applicable statutory deductions or TDS shall be dealt with as per applicable requirements.';

      setState(() {
        _includeTermsInInvoice =
            preferences.getBool('invoice_include_terms_conditions') ??
                true;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _isLoading = false;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to load settings: $e'),
        ),
      );
    }
  }

  Future<void> _saveSettings() async {
    if (_isSaving) return;

    setState(() {
      _isSaving = true;
    });

    try {
      final preferences = await SharedPreferences.getInstance();

      final terms = _termsController.text
          .split('\n')
          .map((term) => term.trim())
          .where((term) => term.isNotEmpty)
          .toList();

      await preferences.setStringList(_storageKey, terms);
      await preferences.setBool(
        'invoice_include_terms_conditions',
        _includeTermsInInvoice,
      );
      FirestoreSyncService.markAppSettingsDirtyAndSync();

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Terms & Conditions saved successfully'),
          backgroundColor: Colors.green,
        ),
      );
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to save settings: $e'),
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

  @override
  void dispose() {
    FirestoreSyncService.instance.syncEventNotifier
        .removeListener(_onRemoteSync);
    _termsController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final onSurface = theme.colorScheme.onSurface;
    final muted = onSurface.withValues(alpha: 0.65);
    final accent = isDark ? AppColors.sapphireBright : const Color(0xFF0F172A);
    final btnBg = isDark ? AppColors.sapphire : const Color(0xFF0F172A);

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        title: const Text('Terms & Conditions'),
        backgroundColor: const Color(0xFF0F172A),
        foregroundColor: Colors.white,
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : SafeArea(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Card(
                    elevation: 1,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                Icons.description_outlined,
                                color: accent,
                                size: 28,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  'Invoice Terms & Conditions',
                                  style: TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.bold,
                                    color: onSurface,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'Enter one condition per line. '
                            'Saved terms will appear on your generated '
                            'invoice PDFs.',
                            style: TextStyle(
                              color: muted,
                              height: 1.5,
                            ),
                          ),
                          const SizedBox(height: 16),
                          MncSwitchTile(
                            icon: Icons.article_outlined,
                            title: 'Show Terms on Invoice',
                            subtitle: 'Display terms & conditions on the invoice PDF',
                            value: _includeTermsInInvoice,
                            badgeText: _includeTermsInInvoice ? 'SHOWN' : 'HIDDEN',
                            onChanged: (value) {
                              setState(() {
                                _includeTermsInInvoice = value;
                              });
                            },
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            controller: _termsController,
                            minLines: 8,
                            maxLines: 16,
                            textCapitalization:
                                TextCapitalization.sentences,
                            decoration: InputDecoration(
                              labelText: 'Terms & Conditions',
                              hintText:
                                  'Enter each term or condition on a new line',
                              alignLabelWithHint: true,
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: BorderSide(
                                    color: accent,
                                    width: 1.5,
                                  ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 18),
                          SizedBox(
                            width: double.infinity,
                            height: 48,
                            child: ElevatedButton.icon(
                              onPressed:
                                  _isSaving ? null : _saveSettings,
                              icon: _isSaving
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : const Icon(Icons.save_outlined),
                              label: Text(
                                _isSaving ? 'Saving...' : 'Save Terms',
                              ),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: btnBg,
                                foregroundColor: Colors.white,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Note: These terms will automatically appear in the '
                    'Terms & Conditions section of generated invoice PDFs.',
                    style: TextStyle(
                      color: muted,
                      fontSize: 12,
                      height: 1.5,
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}
