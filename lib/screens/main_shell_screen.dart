import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';
import '../utils/app_strings.dart';
import '../widgets/global_search_dialog.dart';
import 'advance_tax_cheques_screen.dart';
import 'ais_reconciliation_screen.dart';
import 'audit_checklist_screen.dart';
import 'bank_reconciliation_screen.dart';
import 'client_vault_screen.dart';
import 'cloud_sync_settings_screen.dart';
import 'compliance_retainer_screen.dart';
import 'customer_list_screen.dart';
import 'expenses_cashbook_screen.dart';
import 'festivals_screen.dart';
import 'final_accounts_screen.dart';
import 'fixed_assets_screen.dart';
import 'greeting_studio_screen.dart';
import 'gstr3b_itc_screen.dart';
import 'home_screen.dart';
import 'invoice_list_screen.dart';
import 'item_catalog_screen.dart';
import 'payment_management_screen.dart';
import 'portal_locker_notices_screen.dart';
import 'practice_registers_screen.dart';
import 'purchase_bills_screen.dart';
import 'reports_screen.dart';
import 'service_jobs_screen.dart';
import 'settings_screen.dart';
import 'staff_audit_screen.dart';
import 'staff_payroll_screen.dart';
import 'statutory_calendar_screen.dart';
import 'tax_calculators_screen.dart';
import 'tds_workbench_screen.dart';
import 'time_tracker_screen.dart';
import 'whatsapp_templates_screen.dart';

class MainShellScreen extends StatefulWidget {
  final int initialIndex;

  const MainShellScreen({
    super.key,
    this.initialIndex = 0,
  });

  @override
  State<MainShellScreen> createState() => _MainShellScreenState();
}

class _MainShellScreenState extends State<MainShellScreen> {
  late int _selectedIndex;
  final List<ValueNotifier<int>> _tabRefreshSignals = List.generate(
    4,
    (_) => ValueNotifier<int>(0),
  );
  final ValueNotifier<int> _addExpenseSignal = ValueNotifier<int>(0);
  final ValueNotifier<int> _activeTabNotifier = ValueNotifier<int>(0);
  final FocusNode _shellFocusNode = FocusNode();
  final FocusNode _homeFocusNode = FocusNode();
  bool _isDisposed = false;
  bool _isSearchOpen = false;
  late final List<Widget> _pages;

  static List<({String label, IconData icon, IconData selectedIcon})>
      _getDestinations() => [
            (
              label: AppStrings.navHome,
              icon: Icons.dashboard_outlined,
              selectedIcon: Icons.dashboard_rounded,
            ),
            (
              label: AppStrings.navParties,
              icon: Icons.people_outline_rounded,
              selectedIcon: Icons.people_rounded,
            ),
            (
              label: AppStrings.navBills,
              icon: Icons.receipt_long_outlined,
              selectedIcon: Icons.receipt_long_rounded,
            ),
            (
              label: AppStrings.navCashbook,
              icon: Icons.account_balance_wallet_outlined,
              selectedIcon: Icons.account_balance_wallet_rounded,
            ),
            (
              label: AppStrings.navMore,
              icon: Icons.grid_view_outlined,
              selectedIcon: Icons.grid_view_rounded,
            ),
          ];

  @override
  void initState() {
    super.initState();
    _selectedIndex = widget.initialIndex.clamp(0, 4);
    _activeTabNotifier.value = _selectedIndex;
    _pages = [
      HomeScreen(
        embeddedInShell: true,
        onNavigateTab: _setTab,
        refreshSignal: _tabRefreshSignals[0],
        activeTabNotifier: _activeTabNotifier,
        focusNode: _homeFocusNode,
        onQuickExpense: () {
          _setTab(3);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || _isDisposed) return;
            _addExpenseSignal.value++;
          });
        },
      ),
      CustomerListScreen(
        embeddedInShell: true,
        refreshSignal: _tabRefreshSignals[1],
      ),
      InvoiceListScreen(
        embeddedInShell: true,
        refreshSignal: _tabRefreshSignals[2],
      ),
      ExpensesCashbookScreen(
        embeddedInShell: true,
        refreshSignal: _tabRefreshSignals[3],
        addExpenseSignal: _addExpenseSignal,
      ),
      _MoreHubTab(
        onNavigateTab: _setTab,
        onTriggerRefresh: _triggerRefresh,
      ),
    ];
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _isDisposed) return;
      if (_selectedIndex == 0) {
        _homeFocusNode.requestFocus();
      } else {
        _shellFocusNode.requestFocus();
      }
    });
  }

  void _triggerRefresh() {
    if (!mounted || _isDisposed) return;
    for (final signal in _tabRefreshSignals) {
      signal.value++;
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    for (final signal in _tabRefreshSignals) {
      signal.dispose();
    }
    _addExpenseSignal.dispose();
    _activeTabNotifier.dispose();
    _shellFocusNode.dispose();
    _homeFocusNode.dispose();
    super.dispose();
  }

  void _setTab(int index) {
    if (!mounted || _isDisposed || index < 0 || index >= 5) return;
    if (_selectedIndex == index) {
      if (index < _tabRefreshSignals.length) {
        _tabRefreshSignals[index].value++;
      }
      return;
    }
    setState(() {
      _selectedIndex = index;
    });
    _activeTabNotifier.value = index;
    if (index < _tabRefreshSignals.length) {
      _tabRefreshSignals[index].value++;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _isDisposed) return;
      if (index == 0) {
        _homeFocusNode.requestFocus();
      } else {
        _shellFocusNode.requestFocus();
      }
    });
  }

  Future<void> _openQuickSearch() async {
    if (_isSearchOpen || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
    _isSearchOpen = true;
    try {
      if (await GlobalSearchDialog.open(context) && mounted) {
        _triggerRefresh();
      }
    } finally {
      _isSearchOpen = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: AppStrings.locale,
      builder: (context, _, _) {
        final destinations = _getDestinations();
        bool isShellCurrent() => ModalRoute.of(context)?.isCurrent ?? true;
        return CallbackShortcuts(
          bindings: <ShortcutActivator, VoidCallback>{
            const SingleActivator(LogicalKeyboardKey.keyK, control: true): () {
              if (isShellCurrent()) _openQuickSearch();
            },
            const SingleActivator(LogicalKeyboardKey.digit1, control: true):
                () {
              if (isShellCurrent()) _setTab(0);
            },
            const SingleActivator(LogicalKeyboardKey.digit2, control: true):
                () {
              if (isShellCurrent()) _setTab(1);
            },
            const SingleActivator(LogicalKeyboardKey.digit3, control: true):
                () {
              if (isShellCurrent()) _setTab(2);
            },
            const SingleActivator(LogicalKeyboardKey.digit4, control: true):
                () {
              if (isShellCurrent()) _setTab(3);
            },
            const SingleActivator(LogicalKeyboardKey.digit5, control: true):
                () {
              if (isShellCurrent()) _setTab(4);
            },
          },
          child: Focus(
            focusNode: _shellFocusNode,
            autofocus: false,
            child: LayoutBuilder(
        builder: (context, constraints) {
          final isDesktop = constraints.maxWidth >= 900;
          final activeBody = IndexedStack(
            index: _selectedIndex,
            children: _pages,
          );

          if (isDesktop) {
            final extended = constraints.maxWidth >= 1180;
            return Scaffold(
              body: Row(
                children: [
                  NavigationRail(
                    selectedIndex: _selectedIndex,
                    onDestinationSelected: _setTab,
                    extended: extended,
                    backgroundColor: AppColors.obsidian,
                    indicatorColor: Colors.white.withValues(alpha: 0.16),
                    selectedIconTheme: const IconThemeData(
                      color: Colors.white,
                      size: 22,
                    ),
                    unselectedIconTheme: const IconThemeData(
                      color: Color(0xFF94A3B8),
                      size: 21,
                    ),
                    selectedLabelTextStyle: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                      fontSize: 13,
                    ),
                    unselectedLabelTextStyle: const TextStyle(
                      color: Color(0xFF94A3B8),
                      fontWeight: FontWeight.w500,
                      fontSize: 12.5,
                    ),
                    leading: Padding(
                      padding: EdgeInsets.fromLTRB(
                          extended ? 16 : 8, 18, extended ? 16 : 8, 16),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: Image.asset(
                              'assets/images/logo.png',
                              width: 36,
                              height: 36,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) => const Icon(
                                Icons.business_rounded,
                                color: Colors.white,
                                size: 28,
                              ),
                            ),
                          ),
                          if (extended) ...[
                            const SizedBox(width: 10),
                            const Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'PS Tax ERP',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w800,
                                    fontSize: 14,
                                  ),
                                ),
                                Text(
                                  'Billing & Advisory',
                                  style: TextStyle(
                                    color: Color(0xFF94A3B8),
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                    destinations: destinations
                        .map(
                          (d) => NavigationRailDestination(
                            icon: Icon(d.icon),
                            selectedIcon: Icon(d.selectedIcon),
                            label: Text(d.label),
                          ),
                        )
                        .toList(),
                  ),
                  const VerticalDivider(width: 1, color: AppColors.border),
                  Expanded(child: activeBody),
                ],
              ),
            );
          }

          final theme = Theme.of(context);
          final isDark = theme.brightness == Brightness.dark;
          return Scaffold(
            body: activeBody,
            bottomNavigationBar: Container(
              decoration: BoxDecoration(
                color: theme.cardColor,
                border: Border(
                  top: BorderSide(color: theme.dividerColor),
                ),
              ),
              child: NavigationBar(
                height: 66,
                backgroundColor: theme.cardColor,
                surfaceTintColor: Colors.transparent,
                indicatorColor: (isDark
                        ? AppColors.sapphireBright
                        : AppColors.obsidian)
                    .withValues(alpha: 0.14),
                selectedIndex: _selectedIndex,
                onDestinationSelected: _setTab,
                destinations: destinations
                    .map(
                      (d) => NavigationDestination(
                        icon: Icon(
                          d.icon,
                          color: isDark
                              ? Colors.white70
                              : AppColors.textSecondary,
                        ),
                        selectedIcon: Icon(
                          d.selectedIcon,
                          color: isDark
                              ? AppColors.sapphireBright
                              : AppColors.obsidian,
                        ),
                        label: d.label,
                      ),
                    )
                    .toList(),
              ),
            ),
          );
        },
      ),
          ),
    );
      },
    );
  }
}

class _MoreHubTab extends StatefulWidget {
  final ValueChanged<int> onNavigateTab;
  final VoidCallback onTriggerRefresh;

  const _MoreHubTab({
    required this.onNavigateTab,
    required this.onTriggerRefresh,
  });

  @override
  State<_MoreHubTab> createState() => _MoreHubTabState();
}

class _MoreHubTabState extends State<_MoreHubTab> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _selectedCat = 'ALL';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _push(BuildContext context, Widget screen) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => screen),
    );
    if (!context.mounted) return;
    widget.onTriggerRefresh();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final query = _searchCtrl.text.trim().toLowerCase();

    return ValueListenableBuilder<String>(
      valueListenable: AppStrings.locale,
      builder: (context, _, _) {
        final categories = <({String key, String label})>[
          (key: 'ALL', label: AppStrings.t('All Tools', 'அனைத்தும்')),
          (key: 'DESK', label: AppStrings.t('1. Client Desk', '1. கிளையன்ட் மேசை')),
          (key: 'GST', label: AppStrings.t('2. GST & Purchases', '2. GST & கொள்முதல்')),
          (key: 'ITR', label: AppStrings.t('3. ITR, AIS & TDS', '3. ITR, AIS & TDS')),
          (
            key: 'ACCOUNTS',
            label: AppStrings.t('4. Billing & Final A/c', '4. பில் & இறுதி கணக்கு')
          ),
          (key: 'VAULT', label: AppStrings.t('5. Licenses & Vault', '5. உரிமம் & Vault')),
          (key: 'TEAM', label: AppStrings.t('6. Team & Connect', '6. குழு & தொடர்பு')),
        ];

        final sections = <({String key, String title, List<_HubTileData> items})>[
          (
            key: 'DESK',
            title: AppStrings.t(
              '1. Client Onboarding, Retainers & CRM',
              '1. கிளையன்ட் சேவைகள், Retainers & Leads',
            ),
            items: [
              _HubTileData(
                title: AppStrings.t(
                  'Service Desk & Enquiries CRM',
                  'சேவை மேசை & வாடிக்கையாளர் Leads',
                ),
                subtitle: AppStrings.t(
                  'Track New GST, PAN, Udyam, FSSAI jobs & convert enquiries',
                  'புதிய GST, PAN, Udyam, FSSAI வேலைகள் & Leads கண்காணிப்பு',
                ),
                keywords: 'crm lead enquiry pan udyam fssai gst registration job arn',
                icon: Icons.assignment_turned_in_outlined,
                color: AppColors.sapphire,
                onTap: () => _push(context, const ServiceJobsScreen()),
              ),
              _HubTileData(
                title: AppStrings.t(
                  'Tax Compliance & Filing Tracker',
                  'GST / ITR / TDS / Audit கண்காணிப்பு',
                ),
                subtitle: AppStrings.t(
                  'Monthly GSTR-1/3B checklists, ARN tracking & Docs request',
                  'மாதாந்திர GSTR-1/3B பட்டியல், ARN & ஆவணக் கோரிக்கை',
                ),
                keywords: 'compliance filing tracker arn gst itr tds',
                icon: Icons.fact_check_rounded,
                color: AppColors.amber,
                onTap: () => _push(
                    context, const ComplianceRetainerScreen(initialTab: 0)),
              ),
              _HubTileData(
                title: AppStrings.t(
                  'Recurring Monthly Retainers',
                  'மாதாந்திர Retainer பில்கள்',
                ),
                subtitle: AppStrings.t(
                  '1-Tap invoice generation for monthly/quarterly/yearly clients',
                  'மாதாந்திர / காலாண்டு கிளையன்ட்களுக்கு விரைவு பில்',
                ),
                keywords: 'retainer recurring monthly quarterly invoice',
                icon: Icons.autorenew_rounded,
                color: AppColors.sapphire,
                onTap: () => _push(
                    context, const ComplianceRetainerScreen(initialTab: 1)),
              ),
              _HubTileData(
                title: AppStrings.t(
                  'Time Tracker & Billable Hours',
                  'பணி நேர கணக்கு & பில் உருவாக்கம்',
                ),
                subtitle: AppStrings.t(
                  'Live consultation timer & 1-tap invoice conversion',
                  'நேரடி டைமர் & ஒரு கிளிக்கில் பில் தயாரிப்பு',
                ),
                keywords: 'timer billable hours consultation stopwatch',
                icon: Icons.timer_outlined,
                color: const Color(0xFF0369A1),
                onTap: () => _push(context, const TimeTrackerScreen()),
              ),
            ],
          ),
          (
            key: 'GST',
            title: AppStrings.t(
              '2. GST, GSTR-2B Match, Purchases & Indirect Tax',
              '2. GST, GSTR-2B ஒப்பீடு & கொள்முதல்',
            ),
            items: [
              _HubTileData(
                title: AppStrings.t(
                  'GSTR-3B, GSTR-2B, CMP-08 & PMT-06',
                  'GSTR-3B, 2B ஒப்பீடு & CMP-08 / PMT-06',
                ),
                subtitle: AppStrings.t(
                  'Auto-match GSTR-2B vs Purchase+Expense ITC, Composition & QRMP',
                  'GSTR-2B vs கொள்முதல்+செலவு ITC, CMP-08 & PMT-06 கணக்கீடு',
                ),
                keywords: 'gstr3b gstr2b itc reconcile cmp08 pmt06 qrmp composition',
                icon: Icons.calculate_rounded,
                color: const Color(0xFF0F766E),
                onTap: () => _push(context, const Gstr3bItcScreen()),
              ),
              _HubTileData(
                title: AppStrings.t(
                  'Purchase Bills, Debit Notes & RCM',
                  'கொள்முதல் பில்கள் & RCM',
                ),
                subtitle: AppStrings.t(
                  'Vendor bills, MSME 43B(h) overdue alert, RCM & GSTR-3B ITC',
                  'சப்ளையர் பில்கள், MSME 43B(h), RCM வரி & GSTR-3B ITC',
                ),
                keywords: 'purchase vendor msme 43bh rcm debit note itc',
                icon: Icons.shopping_bag_outlined,
                color: const Color(0xFF0F766E),
                onTap: () => _push(context, const PurchaseBillsScreen()),
              ),
              _HubTileData(
                title: AppStrings.t(
                  'GSTR-1 JSON, HSN, Tally XML & Aging',
                  'GSTR-1 JSON, Tally XML & Aging',
                ),
                subtitle: AppStrings.t(
                  'Portal GSTR-1 JSON/CSV, GSTR-9, Tally XML & Aging ledgers PDF',
                  'GSTR-1 JSON, GSTR-9, Tally XML & நிலுவை Aging பேரேடு',
                ),
                keywords: 'gstr1 gstr9 json csv tally xml aging report hsn sac',
                icon: Icons.analytics_rounded,
                color: const Color(0xFF0369A1),
                onTap: () => _push(context, const ReportsScreen()),
              ),
            ],
          ),
          (
            key: 'ITR',
            title: AppStrings.t(
              '3. Direct Tax (ITR, AIS/26AS, TDS & Audit)',
              '3. வருமான வரி (ITR, AIS/26AS, TDS & ஆடிட்)',
            ),
            items: [
              _HubTileData(
                title: AppStrings.t(
                  'AIS / TIS & Form 26AS Checker',
                  'AIS / TIS & 26AS சரிபார்ப்பு',
                ),
                subtitle: AppStrings.t(
                  'Import Income Tax AIS CSV/JSON, match books & export Diff PDF',
                  'AIS/26AS கோப்பு இறக்குமதி, புத்தக ஒப்பீடு & வித்தியாச PDF',
                ),
                keywords: 'ais tis 26as reconciliation mismatch income tax',
                icon: Icons.compare_arrows_rounded,
                color: const Color(0xFF4338CA),
                onTap: () => _push(context, const AisReconciliationScreen()),
              ),
              _HubTileData(
                title: AppStrings.t(
                  'ITR Computation PDF & Tax Calculators',
                  'ITR கணக்கீடு PDF & வரி கால்குலேட்டர்கள்',
                ),
                subtitle: AppStrings.t(
                  '5-Head ITR PDF, New/Old regime, 44AD/44ADA, 234A/B, HRA, EMI',
                  'ITR PDF, New vs Old, 44AD/44ADA, 234A/B, HRA & EMI கணக்கு',
                ),
                keywords: 'itr computation calculator new old regime 44ad 44ada hra capital gains emi 234',
                icon: Icons.calculate_outlined,
                color: AppColors.sapphire,
                onTap: () => _push(context, const TaxCalculatorsScreen()),
              ),
              _HubTileData(
                title: AppStrings.t(
                  'TDS Return Workbench (24Q/26Q/27Q)',
                  'TDS காலாண்டு ரிட்டர்ன் (24Q/26Q/27Q)',
                ),
                subtitle: AppStrings.t(
                  'Quarterly deductee register, ITNS 281 challans & CSV export',
                  'காலாண்டு TDS சலான் பதிவு & CSV ஏற்றுமதி',
                ),
                keywords: 'tds 24q 26q 27q itns 281 challan deductee',
                icon: Icons.receipt_long_outlined,
                color: AppColors.emerald,
                onTap: () => _push(context, const TdsWorkbenchScreen()),
              ),
              _HubTileData(
                title: AppStrings.t(
                  'Audit Checklists & Engagement Letter',
                  'ஆடிட் சரிபார்ப்பு & ஒப்பந்த கடிதம்',
                ),
                subtitle: AppStrings.t(
                  'ITR / 44AB / GST / ROC checklists & client authorization PDF',
                  'ITR / 44AB / GST ஆவண பட்டியல் & PDF ஒப்பந்தம்',
                ),
                keywords: 'audit 44ab roc checklist engagement letter',
                icon: Icons.fact_check_outlined,
                color: AppColors.amber,
                onTap: () => _push(context, const AuditChecklistScreen()),
              ),
              _HubTileData(
                title: AppStrings.t(
                  'Fixed Assets & WDV Depreciation',
                  'சொத்து & தேய்மான அட்டவணை',
                ),
                subtitle: AppStrings.t(
                  'IT Act Sec 32 block WDV schedule, 180-day rule & Audit PDF',
                  'IT Act தேய்மான விகித அட்டவணை & Audit PDF',
                ),
                keywords: 'fixed assets depreciation wdv block sec 32',
                icon: Icons.domain_rounded,
                color: AppColors.amber,
                onTap: () => _push(context, const FixedAssetsScreen()),
              ),
              _HubTileData(
                title: AppStrings.t(
                  'Statutory Tax Due Dates Calendar',
                  'அரசு வரி கடைசி தேதி நாள்காட்டி',
                ),
                subtitle: AppStrings.t(
                  'Monthly GSTR-1/3B, TDS, Adv Tax + live notices & PDC dues',
                  'மாதாந்திர GST, TDS, Adv Tax + நோட்டீஸ் & PDC தேதிகள்',
                ),
                keywords: 'calendar statutory due dates deadline',
                icon: Icons.event_available_rounded,
                color: AppColors.emerald,
                onTap: () => _push(context, const StatutoryCalendarScreen()),
              ),
            ],
          ),
          (
            key: 'ACCOUNTS',
            title: AppStrings.t(
              '4. Billing, Final Accounts & Cash/Bank Books',
              '4. பில்லிங், இறுதி கணக்குகள் & வங்கிப் பதிவு',
            ),
            items: [
              _HubTileData(
                title: AppStrings.t(
                  'Final Accounts (Trial Bal, P&L, B/S PDF)',
                  'இறுதி கணக்குகள் (Trial Bal, P&L, Balance Sheet)',
                ),
                subtitle: AppStrings.t(
                  'Double-entry Trial Balance, Trading & P&L, Balance Sheet PDF/CSV',
                  'Trial Balance, லாப-நஷ்ட கணக்கு & இருப்புநிலை அறிக்கை PDF/CSV',
                ),
                keywords: 'final accounts trial balance trading profit loss balance sheet pdf csv',
                icon: Icons.account_balance_wallet_outlined,
                color: const Color(0xFF0F766E),
                onTap: () => _push(context, const FinalAccountsScreen()),
              ),
              _HubTileData(
                title: AppStrings.t(
                  'Item & Service Master',
                  'சேவை & பொருள் பட்டியல்',
                ),
                subtitle: AppStrings.t(
                  'Manage GST rates, HSN/SAC codes & default fees',
                  'GST விகிதம், HSN/SAC குறியீடு & கட்டணங்களை நிர்வகிக்க',
                ),
                keywords: 'item service catalog hsn sac rate fee',
                icon: Icons.inventory_2_rounded,
                color: AppColors.sapphire,
                onTap: () => _push(context, const ItemCatalogScreen()),
              ),
              _HubTileData(
                title: AppStrings.t(
                  'Quotations & Proforma Bills',
                  'மதிப்பீடுகள் & Proforma பில்கள்',
                ),
                subtitle: AppStrings.t(
                  'View estimates and convert with 1 tap to Tax Invoice',
                  'மதிப்பீடுகளை 1 தட்டலில் வரி பில்லாக மாற்றவும்',
                ),
                keywords: 'quotation estimate proforma invoice',
                icon: Icons.request_quote_rounded,
                color: const Color(0xFF4338CA),
                onTap: () => _push(
                  context,
                  const InvoiceListScreen(initialDocFilter: 'QUOTATION'),
                ),
              ),
              _HubTileData(
                title: AppStrings.t(
                  'Credit Notes & Adjustments',
                  'கிரெடிட் நோட் & வரி சரிசெய்தல்',
                ),
                subtitle: AppStrings.t(
                  'View credit notes & GST outward liability adjustments',
                  'கிரெடிட் நோட்கள் & GST வரி சரிசெய்தல்களைப் பார்க்க',
                ),
                keywords: 'credit note adjustment gst return',
                icon: Icons.assignment_return_rounded,
                color: const Color(0xFF0369A1),
                onTap: () => _push(
                  context,
                  const InvoiceListScreen(initialDocFilter: 'CREDIT_NOTE'),
                ),
              ),
              _HubTileData(
                title: AppStrings.t(
                  'Payments & Auto-Settle Ledger',
                  'வசூல்கள் & கட்டணப் பேரேடு',
                ),
                subtitle: AppStrings.t(
                  'Track client receipts, modes & pending settlements',
                  'கிளையன்ட் வரவுகள், வழிகள் & நிலுவைகளைக் கண்காணிக்க',
                ),
                keywords: 'payments collection auto settle receipts',
                icon: Icons.payments_rounded,
                color: AppColors.emerald,
                onTap: () => _push(context, const PaymentManagementScreen()),
              ),
              _HubTileData(
                title: AppStrings.t(
                  'Cashbook, Expenses & P&L',
                  'பணப்பதிவு, செலவுகள் & லாப நஷ்டம்',
                ),
                subtitle: AppStrings.t(
                  'Daily IN/OUT register, business costs & profit view',
                  'தினசரி வரவு/செலவு பதிவேடு & லாப நிலை',
                ),
                keywords: 'cashbook expense profit loss daybook contra',
                icon: Icons.account_balance_wallet_rounded,
                color: AppColors.crimson,
                onTap: () => widget.onNavigateTab(3),
              ),
              _HubTileData(
                title: AppStrings.t(
                  'Bank Statement Reconciliation',
                  'வங்கி ஸ்டேட்மென்ட் ஒப்பீடு',
                ),
                subtitle: AppStrings.t(
                  'Import bank CSV to auto-match receipts & office expenses',
                  'வங்கி CSV மூலம் வரவு-செலவுகளை தானாக ஒப்பிட',
                ),
                keywords: 'bank reconciliation csv statement match',
                icon: Icons.account_balance_rounded,
                color: const Color(0xFF1E3A8A),
                onTap: () => _push(context, const BankReconciliationScreen()),
              ),
              _HubTileData(
                title: AppStrings.t(
                  'Cheques (PDC) & Advance Tax',
                  'காசோலைகள் & Advance Tax',
                ),
                subtitle: AppStrings.t(
                  'PDC deposit alerts, cheque clear -> payment & quarterly challans',
                  'PDC நினைவூட்டல் & Advance Tax சலான் கண்காணிப்பு',
                ),
                keywords: 'pdc cheque advance tax challan',
                icon: Icons.payments_outlined,
                color: AppColors.emerald,
                onTap: () => _push(context, const AdvanceTaxChequesScreen()),
              ),
            ],
          ),
          (
            key: 'VAULT',
            title: AppStrings.t(
              '5. Licenses, Govt Fees, Notices & File Vault',
              '5. உரிமம், அரசு கட்டணம், நோட்டீஸ் & ஆவண Vault',
            ),
            items: [
              _HubTileData(
                title: AppStrings.t(
                  'Licenses, Govt Fees & File Register',
                  'உரிமங்கள், அரசு கட்டணம் & ஆவணப் பதிவேடு',
                ),
                subtitle: AppStrings.t(
                  'FSSAI/Trade renewals, Rule 33 Challan passbook & Rack/DSC log',
                  'உரிமப் புதுப்பிப்பு, அரசு கட்டணப் பதிவேடு & கோப்பு பதிவு',
                ),
                keywords: 'license fssai trade iec msme govt fee challan rule 33 rack file',
                icon: Icons.folder_special_outlined,
                color: AppColors.emerald,
                onTap: () => _push(context, const PracticeRegistersScreen()),
              ),
              _HubTileData(
                title: AppStrings.t(
                  'Portal Passwords & Tax Notices',
                  'போர்ட்டல் கடவுச்சொல் & நோட்டீஸ்',
                ),
                subtitle: AppStrings.t(
                  'Secure client IT/GST logins, DSC PIN & scrutiny notice tracker',
                  'IT/GST Login கடவுச்சொல், DSC PIN & நோட்டீஸ் கண்காணிப்பு',
                ),
                keywords: 'portal password traces mca dsc pin tax notice scrutiny',
                icon: Icons.vpn_key_rounded,
                color: AppColors.obsidian,
                onTap: () => _push(context, const PortalLockerNoticesScreen()),
              ),
              _HubTileData(
                title: AppStrings.t(
                  'Client Document Vault',
                  'கிளையன்ட் ஆவணக் களஞ்சியம்',
                ),
                subtitle: AppStrings.t(
                  'Store & share PAN, GST Cert, ITR-V Ack & Challans by FY',
                  'PAN, GST, ITR-V & சலான்களை FY வாரியாகச் சேமிக்க',
                ),
                keywords: 'vault documents pan gst itr-v ack challan',
                icon: Icons.folder_shared_rounded,
                color: AppColors.sapphire,
                onTap: () => _push(context, const ClientVaultScreen()),
              ),
            ],
          ),
          (
            key: 'TEAM',
            title: AppStrings.t(
              '6. Team Payroll, WhatsApp Connect & Settings',
              '6. குழு சம்பளம், WhatsApp & அமைப்புகள்',
            ),
            items: [
              _HubTileData(
                title: AppStrings.t(
                  'Staff Attendance, Commission & Payslips',
                  'பணியாளர் வருகை, கமிஷன் & சம்பள ரசீது',
                ),
                subtitle: AppStrings.t(
                  'Salary Slips PDF, filing commission & 1-tap Expense post',
                  'மாதாந்திர சம்பள ரசீது PDF, கமிஷன் & செலவுப் பதிவு',
                ),
                keywords: 'staff payroll salary slip attendance commission payslip',
                icon: Icons.payments_outlined,
                color: AppColors.emerald,
                onTap: () => _push(context, const StaffPayrollScreen()),
              ),
              _HubTileData(
                title: AppStrings.t(
                  'Staff Roles, Tasks & Audit Log',
                  'பணியாளர்கள், பணிகள் & செயல் பதிவு',
                ),
                subtitle: AppStrings.t(
                  'Task assignment board, role permissions & operator audit log',
                  'பணி ஒதுக்கீடு, அனுமதி கட்டுப்பாடு & செயல் வரலாறு',
                ),
                keywords: 'staff operator role task board audit log pin',
                icon: Icons.badge_outlined,
                color: AppColors.sapphire,
                onTap: () => _push(context, const StaffAuditScreen()),
              ),
              _HubTileData(
                title: AppStrings.t(
                  'WhatsApp Templates & Cohort Broadcast',
                  'WhatsApp வார்ப்புருக்கள் & குழு செய்திகள்',
                ),
                subtitle: AppStrings.t(
                  'Bilingual templates & 1-tap queue for QRMP, CMP-08, ITR & DSC',
                  'தமிழ்/ஆங்கில செய்தி வார்ப்புருக்கள் & QRMP/ITR குழு அனுப்புதல்',
                ),
                keywords: 'whatsapp template broadcast cohort message tamil',
                icon: Icons.chat_rounded,
                color: const Color(0xFF16A34A),
                onTap: () => _push(context, const WhatsappTemplatesScreen()),
              ),
              _HubTileData(
                title: AppStrings.t(
                  'Greetings & Wishes Studio',
                  'வாழ்த்துப் பட வடிவமைப்பகம்',
                ),
                subtitle: AppStrings.t(
                  'Create & share branded festival posters to clients',
                  'கிளையன்ட்களுக்குப் பண்டிகை வாழ்த்து போஸ்டர்களைப் பகிர',
                ),
                keywords: 'greeting studio poster birthday festival wish',
                icon: Icons.celebration_rounded,
                color: AppColors.amber,
                onTap: () => _push(
                  context,
                  GreetingStudioScreen(initialDate: DateTime.now()),
                ),
              ),
              _HubTileData(
                title: AppStrings.t(
                  '365-Day Festivals Calendar',
                  '365-நாள் பண்டிகை நாள்காட்டி',
                ),
                subtitle: AppStrings.t(
                  'Browse upcoming Indian festivals & client wishes',
                  'வரவிருக்கும் பண்டிகைகள் & கிளையன்ட் வாழ்த்துகளைப் பார்க்க',
                ),
                keywords: 'festival diwali pongal calendar wishes',
                icon: Icons.calendar_month_rounded,
                color: const Color(0xFFD97706),
                onTap: () => _push(context, const FestivalsScreen()),
              ),
              _HubTileData(
                title: AppStrings.t(
                  'Cloud Sync & Diagnostics',
                  'Cloud Sync & சரிபார்ப்பு',
                ),
                subtitle: AppStrings.t(
                  'Verify Firestore real-time backup & sync health',
                  'Firestore நேரடி காப்புப்பிரதி & Sync நிலையைச் சரிபார்க்க',
                ),
                keywords: 'cloud sync firestore diagnostics backup',
                icon: Icons.cloud_done_rounded,
                color: AppColors.obsidian,
                onTap: () => _push(context, const CloudSyncSettingsScreen()),
              ),
              _HubTileData(
                title: AppStrings.t(
                  'Office Profile & Settings',
                  'அலுவலக சுயவிவரம் & அமைப்புகள்',
                ),
                subtitle: AppStrings.t(
                  'GSTIN, UPI QR, bank details, theme, backup & PIN lock',
                  'GSTIN, UPI QR, வங்கி விவரம், Theme, Backup & App Lock',
                ),
                keywords: 'settings gstin upi qr theme dark mode backup pin lock',
                icon: Icons.settings_rounded,
                color: AppColors.slate,
                onTap: () => _push(context, const SettingsScreen()),
              ),
            ],
          ),
        ];

        final visibleSections = <({String key, String title, List<_HubTileData> items})>[];
        for (final s in sections) {
          if (_selectedCat != 'ALL' && s.key != _selectedCat) continue;
          final filteredItems = query.isEmpty
              ? s.items
              : s.items.where((it) {
                  return it.title.toLowerCase().contains(query) ||
                      it.subtitle.toLowerCase().contains(query) ||
                      it.keywords.toLowerCase().contains(query);
                }).toList();
          if (filteredItems.isNotEmpty) {
            visibleSections.add((key: s.key, title: s.title, items: filteredItems));
          }
        }

        return Scaffold(
          backgroundColor: theme.scaffoldBackgroundColor,
          appBar: AppBar(
            automaticallyImplyLeading: false,
            backgroundColor: AppColors.obsidian,
            foregroundColor: Colors.white,
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  AppStrings.t('Tax Practice & Office Hub', 'வரி அலுவலகம் & நிர்வாக மையம்'),
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                ),
                Text(
                  AppStrings.t(
                    '28 Integrated Modules • Categorized & Searchable',
                    '28 முழுமையான வரி & அலுவலக வசதிகள்',
                  ),
                  style: const TextStyle(fontSize: 11, color: Colors.white70),
                ),
              ],
            ),
            actions: [
              IconButton(
                tooltip: 'Quick Search (Ctrl+K)',
                icon: const Icon(Icons.search_rounded),
                onPressed: () async {
                  if (await GlobalSearchDialog.open(context) && context.mounted) {
                    widget.onTriggerRefresh();
                  }
                },
              ),
              TextButton(
                onPressed: AppStrings.toggleLocale,
                child: Text(
                  AppStrings.isTamil ? 'EN' : 'தமிழ்',
                  style: const TextStyle(
                    color: AppColors.champagneGold,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          body: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 960),
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
                    child: TextField(
                      controller: _searchCtrl,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        hintText: AppStrings.t(
                          'Filter modules (e.g. AIS, Final Accounts, CMP-08, Payroll, FSSAI)...',
                          'தேடுங்கள் (உதா: AIS, Final Accounts, Payroll, WhatsApp)...',
                        ),
                        prefixIcon: const Icon(Icons.search_rounded),
                        suffixIcon: _searchCtrl.text.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.clear_rounded),
                                onPressed: () {
                                  _searchCtrl.clear();
                                  setState(() {});
                                },
                              )
                            : null,
                        isDense: true,
                      ),
                    ),
                  ),
                  SizedBox(
                    height: 44,
                    child: ListView.separated(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      scrollDirection: Axis.horizontal,
                      itemCount: categories.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 8),
                      itemBuilder: (_, idx) {
                        final cat = categories[idx];
                        final selected = _selectedCat == cat.key;
                        return ChoiceChip(
                          label: Text(
                            cat.label,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          selected: selected,
                          onSelected: (_) => setState(() => _selectedCat = cat.key),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 6),
                  Expanded(
                    child: visibleSections.isEmpty
                        ? Center(
                            child: Text(
                              AppStrings.t(
                                'No office tools match "${_searchCtrl.text.trim()}"',
                                '"${_searchCtrl.text.trim()}" க்கான வசதி இல்லை',
                              ),
                              style: TextStyle(
                                color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                              ),
                            ),
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                            itemCount: visibleSections.length,
                            separatorBuilder: (_, _) => const SizedBox(height: 16),
                            itemBuilder: (_, idx) {
                              final sec = visibleSections[idx];
                              return _sectionCard(
                                context,
                                title: sec.title,
                                items: sec.items,
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _sectionCard(
    BuildContext context, {
    required String title,
    required List<_HubTileData> items,
  }) {
    final theme = Theme.of(context);
    final onSurface = theme.colorScheme.onSurface;
    return Container(
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: theme.dividerColor),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    title.toUpperCase(),
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.8,
                      color: onSurface.withValues(alpha: 0.6),
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: AppColors.sapphire.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '${items.length}',
                    style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      color: AppColors.sapphire,
                    ),
                  ),
                ),
              ],
            ),
          ),
          for (int i = 0; i < items.length; i++) ...[
            if (i > 0)
              Divider(height: 1, indent: 64, color: theme.dividerColor),
            ListTile(
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              leading: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: items[i].color.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(items[i].icon, color: items[i].color, size: 21),
              ),
              title: Text(
                items[i].title,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: onSurface,
                ),
              ),
              subtitle: Text(
                items[i].subtitle,
                style: TextStyle(
                  fontSize: 11.5,
                  color: onSurface.withValues(alpha: 0.7),
                ),
              ),
              trailing: Icon(
                Icons.chevron_right_rounded,
                color: onSurface.withValues(alpha: 0.45),
              ),
              onTap: items[i].onTap,
            ),
          ],
          const SizedBox(height: 6),
        ],
      ),
    );
  }
}

class _HubTileData {
  final String title;
  final String subtitle;
  final String keywords;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  const _HubTileData({
    required this.title,
    required this.subtitle,
    this.keywords = '',
    required this.icon,
    required this.color,
    required this.onTap,
  });
}
