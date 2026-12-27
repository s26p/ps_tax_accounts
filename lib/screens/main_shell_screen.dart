import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../database/database_helper.dart';
import '../services/app_update_service.dart';
import '../services/practice_digest_service.dart';
import '../theme/app_theme.dart';
import '../utils/app_strings.dart';
import '../widgets/executive_ui.dart';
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
    5,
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
        refreshSignal: _tabRefreshSignals[4],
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
            final theme = Theme.of(context);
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
                          Container(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(11),
                              border: Border.all(
                                color: AppColors.champagneGold.withValues(alpha: 0.55),
                                width: 1.2,
                              ),
                            ),
                            child: ClipRRect(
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
                                    fontWeight: FontWeight.w900,
                                    fontSize: 14.5,
                                  ),
                                ),
                                Text(
                                  'Tax Practice Suite',
                                  style: TextStyle(
                                    color: AppColors.champagneGold,
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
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
                    trailing: Expanded(
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(
                            extended ? 12 : 6,
                            8,
                            extended ? 12 : 6,
                            16,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Divider(color: Color(0xFF22304A)),
                              const SizedBox(height: 6),
                              if (extended) ...[
                                InkWell(
                                  onTap: _openQuickSearch,
                                  borderRadius: BorderRadius.circular(10),
                                  child: Container(
                                    width: 176,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 8,
                                    ),
                                    decoration: BoxDecoration(
                                      color: Colors.white.withValues(alpha: 0.08),
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(
                                        color: Colors.white.withValues(alpha: 0.14),
                                      ),
                                    ),
                                    child: const Row(
                                      children: [
                                        Icon(
                                          Icons.search_rounded,
                                          size: 16,
                                          color: Colors.white70,
                                        ),
                                        SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            'Quick Search',
                                            style: TextStyle(
                                              color: Colors.white70,
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                        Text(
                                          'Ctrl+K',
                                          style: TextStyle(
                                            color: AppColors.champagneGold,
                                            fontSize: 9.5,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    ValueListenableBuilder<ThemeMode>(
                                      valueListenable: AppTheme.themeModeNotifier,
                                      builder: (_, mode, _) {
                                        final isDarkMode =
                                            mode == ThemeMode.dark;
                                        return IconButton(
                                          tooltip: isDarkMode
                                              ? 'Switch to Light Mode'
                                              : 'Switch to Dark Mode',
                                          onPressed: () => AppTheme.setThemeMode(
                                            isDarkMode
                                                ? ThemeMode.light
                                                : ThemeMode.dark,
                                          ),
                                          icon: Icon(
                                            isDarkMode
                                                ? Icons.light_mode_rounded
                                                : Icons.dark_mode_rounded,
                                            color: Colors.white70,
                                            size: 19,
                                          ),
                                        );
                                      },
                                    ),
                                    TextButton(
                                      onPressed: AppStrings.toggleLocale,
                                      child: Text(
                                        AppStrings.isTamil ? 'EN' : 'தமிழ்',
                                        style: const TextStyle(
                                          color: AppColors.champagneGold,
                                          fontWeight: FontWeight.w800,
                                          fontSize: 11.5,
                                        ),
                                      ),
                                    ),
                                    const Text(
                                      'v${AppUpdateService.currentVersion}',
                                      style: TextStyle(
                                        color: Color(0xFF64748B),
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ],
                                ),
                              ] else ...[
                                IconButton(
                                  tooltip: 'Quick Search (Ctrl+K)',
                                  onPressed: _openQuickSearch,
                                  icon: const Icon(
                                    Icons.search_rounded,
                                    color: Colors.white70,
                                  ),
                                ),
                                ValueListenableBuilder<ThemeMode>(
                                  valueListenable: AppTheme.themeModeNotifier,
                                  builder: (_, mode, _) {
                                    final isDarkMode = mode == ThemeMode.dark;
                                    return IconButton(
                                      tooltip: 'Toggle Theme',
                                      onPressed: () => AppTheme.setThemeMode(
                                        isDarkMode
                                            ? ThemeMode.light
                                            : ThemeMode.dark,
                                      ),
                                      icon: Icon(
                                        isDarkMode
                                            ? Icons.light_mode_rounded
                                            : Icons.dark_mode_rounded,
                                        color: Colors.white70,
                                      ),
                                    );
                                  },
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  VerticalDivider(width: 1, color: theme.dividerColor),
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
  final ValueListenable<int>? refreshSignal;

  const _MoreHubTab({
    required this.onNavigateTab,
    required this.onTriggerRefresh,
    this.refreshSignal,
  });

  @override
  State<_MoreHubTab> createState() => _MoreHubTabState();
}

class _MoreHubTabState extends State<_MoreHubTab> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _selectedCat = 'ALL';
  Map<String, dynamic> _radarSnap = const {};

  @override
  void initState() {
    super.initState();
    _loadRadar();
    widget.refreshSignal?.addListener(_loadRadar);
  }

  @override
  void dispose() {
    widget.refreshSignal?.removeListener(_loadRadar);
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadRadar() async {
    try {
      final snap = await DatabaseHelper.instance.getPracticeDigestSnapshot();
      if (!mounted) return;
      setState(() => _radarSnap = snap);
    } catch (_) {}
  }

  Future<void> _push(BuildContext context, Widget screen) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => screen),
    );
    if (!context.mounted) return;
    _loadRadar();
    widget.onTriggerRefresh();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final onSurface = theme.colorScheme.onSurface;
    final query = _searchCtrl.text.trim().toLowerCase();

    final overdueCnt = (_radarSnap['overdueCount'] as num?)?.toInt() ?? 0;
    final openTasks = (_radarSnap['openTasksCount'] as num?)?.toInt() ?? 0;
    final openNotices = (_radarSnap['openNoticesCount'] as num?)?.toInt() ?? 0;
    final expLic = (_radarSnap['expiringLicensesCount'] as num?)?.toInt() ?? 0;
    final dscCnt = (_radarSnap['expiringDscCount'] as num?)?.toInt() ?? 0;
    final unbilledMins = (_radarSnap['unbilledMinutes'] as num?)?.toInt() ?? 0;

    return ValueListenableBuilder<String>(
      valueListenable: AppStrings.locale,
      builder: (context, _, _) {
        final categories = <({String key, String label, Color color})>[
          (key: 'ALL', label: AppStrings.t('All 28 Tools', 'அனைத்தும் (28)'), color: AppColors.obsidian),
          (key: 'DESK', label: AppStrings.t('1. Client Desk', '1. கிளையன்ட் மேசை'), color: AppColors.sapphire),
          (key: 'GST', label: AppStrings.t('2. GST & Purchases', '2. GST & கொள்முதல்'), color: const Color(0xFF0D9488)),
          (key: 'ITR', label: AppStrings.t('3. ITR, AIS & TDS', '3. ITR, AIS & TDS'), color: const Color(0xFF6D28D9)),
          (key: 'ACCOUNTS', label: AppStrings.t('4. Billing & Final A/c', '4. பில் & இறுதி கணக்கு'), color: AppColors.emerald),
          (key: 'VAULT', label: AppStrings.t('5. Licenses & Vault', '5. உரிமம் & Vault'), color: AppColors.amber),
          (key: 'TEAM', label: AppStrings.t('6. Team & Setup', '6. குழு & அமைப்புகள்'), color: AppColors.crimson),
        ];

        final sections = <({
          String key,
          String title,
          String subtitle,
          Color color,
          List<_HubTileData> items,
        })>[
          (
            key: 'DESK',
            title: AppStrings.t(
              '1. Client Desk, Onboarding & Retainers',
              '1. கிளையன்ட் சேவைகள், Retainers & Leads',
            ),
            subtitle: AppStrings.t(
              'Service registrations, new client leads, recurring monthly retainers & billable hours',
              'புதிய பதிவுகள், வாடிக்கையாளர் Leads, மாதாந்திர Retainers & நேரப் பதிவு',
            ),
            color: AppColors.sapphire,
            items: [
              _HubTileData(
                title: AppStrings.t(
                  'Service Desk & Leads CRM',
                  'சேவை மேசை & Leads CRM',
                ),
                subtitle: AppStrings.t(
                  'Track New GST, PAN, Udyam, FSSAI jobs, ARN & convert leads',
                  'புதிய GST, PAN, Udyam, FSSAI வேலைகள் & Leads கண்காணிப்பு',
                ),
                badge: 'CRM',
                keywords: 'crm lead enquiry pan udyam fssai gst registration job arn',
                icon: Icons.assignment_turned_in_outlined,
                color: AppColors.sapphire,
                onTap: () => _push(context, const ServiceJobsScreen()),
              ),
              _HubTileData(
                title: AppStrings.t(
                  'Compliance & Filing Tracker',
                  'வரி தாக்கல் கண்காணிப்பு',
                ),
                subtitle: AppStrings.t(
                  'Monthly GSTR-1/3B checklists, ARN tracking & Docs request',
                  'மாதாந்திர GSTR-1/3B பட்டியல், ARN & ஆவணக் கோரிக்கை',
                ),
                badge: 'FILINGS',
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
                  '1-Tap bulk invoice generation for retainer clients',
                  'மாதாந்திர / காலாண்டு கிளையன்ட்களுக்கு விரைவு பில்',
                ),
                badge: 'AUTO',
                keywords: 'retainer recurring monthly quarterly invoice',
                icon: Icons.autorenew_rounded,
                color: AppColors.sapphire,
                onTap: () => _push(
                    context, const ComplianceRetainerScreen(initialTab: 1)),
              ),
              _HubTileData(
                title: AppStrings.t(
                  'Time Tracker & Billable Hours',
                  'பணி நேர கணக்கு & பில்',
                ),
                subtitle: AppStrings.t(
                  'Live consultation timer & 1-tap invoice conversion',
                  'நேரடி டைமர் & ஒரு கிளிக்கில் பில் தயாரிப்பு',
                ),
                badge: 'TIMER',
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
              '2. GST Returns, GSTR-2B Match & Purchases',
              '2. GST தாக்கல், GSTR-2B ஒப்பீடு & கொள்முதல்',
            ),
            subtitle: AppStrings.t(
              'GSTR-3B Rule 88A, GSTR-2B vs Books matcher, CMP-08, PMT-06, RCM & GSTR-1 JSON',
              'GSTR-3B, GSTR-2B ITC ஒப்பீடு, CMP-08 / PMT-06, MSME 43B(h) & GSTR-1 JSON',
            ),
            color: const Color(0xFF0D9488),
            items: [
              _HubTileData(
                title: AppStrings.t(
                  'GSTR-3B, 2B Match & CMP-08',
                  'GSTR-3B, 2B ஒப்பீடு & CMP-08',
                ),
                subtitle: AppStrings.t(
                  'GSTR-2B vs Purchase+Expense ITC, CMP-08 & QRMP PMT-06',
                  'GSTR-2B vs கொள்முதல்+செலவு ITC, CMP-08 & PMT-06 கணக்கீடு',
                ),
                badge: '2B/3B',
                keywords: 'gstr3b gstr2b itc reconcile cmp08 pmt06 qrmp composition',
                icon: Icons.calculate_rounded,
                color: const Color(0xFF0D9488),
                onTap: () => _push(context, const Gstr3bItcScreen()),
              ),
              _HubTileData(
                title: AppStrings.t(
                  'Purchase Bills, Debit Notes & RCM',
                  'கொள்முதல் பில்கள் & RCM',
                ),
                subtitle: AppStrings.t(
                  'Vendor bills, MSME 43B(h) overdue alert & RCM ITC claim',
                  'சப்ளையர் பில்கள், MSME 43B(h), RCM வரி & ITC இணைப்பு',
                ),
                badge: '43B(h)',
                keywords: 'purchase vendor msme 43bh rcm debit note itc',
                icon: Icons.shopping_bag_outlined,
                color: const Color(0xFF0F766E),
                onTap: () => _push(context, const PurchaseBillsScreen()),
              ),
              _HubTileData(
                title: AppStrings.t(
                  'GSTR-1 JSON, HSN, Tally & Aging',
                  'GSTR-1 JSON, Tally & Aging',
                ),
                subtitle: AppStrings.t(
                  'Portal GSTR-1 JSON/CSV, GSTR-9 matrix, Tally XML & Aging PDF',
                  'GSTR-1 JSON, GSTR-9, Tally XML & நிலுவை Aging பேரேடு',
                ),
                badge: 'JSON/XML',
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
            subtitle: AppStrings.t(
              'AIS/TIS matching, 5-Head ITR computation PDF, 24Q/26Q/27Q, 44AB checklists & Assets',
              'AIS/26AS சரிபார்ப்பு, ITR PDF, 24Q/26Q TDS, 44AB ஆடிட் பட்டியல் & WDV தேய்மானம்',
            ),
            color: const Color(0xFF6D28D9),
            items: [
              _HubTileData(
                title: AppStrings.t(
                  'AIS / TIS & Form 26AS Checker',
                  'AIS / TIS & 26AS சரிபார்ப்பு',
                ),
                subtitle: AppStrings.t(
                  'Import IT Portal AIS CSV/JSON, match books & export Diff PDF',
                  'AIS/26AS கோப்பு இறக்குமதி, புத்தக ஒப்பீடு & வித்தியாச PDF',
                ),
                badge: '26AS/PDF',
                keywords: 'ais tis 26as reconciliation mismatch income tax',
                icon: Icons.compare_arrows_rounded,
                color: const Color(0xFF6D28D9),
                onTap: () => _push(context, const AisReconciliationScreen()),
              ),
              _HubTileData(
                title: AppStrings.t(
                  'ITR Computation PDF & Calculators',
                  'ITR கணக்கீடு PDF & கால்குலேட்டர்கள்',
                ),
                subtitle: AppStrings.t(
                  '5-Head ITR PDF, New/Old regime, 44AD/44ADA, 234A/B, HRA, EMI',
                  'ITR PDF, New vs Old, 44AD/44ADA, 234A/B, HRA & EMI கணக்கு',
                ),
                badge: 'ITR PDF',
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
                badge: 'TDS CSV',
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
                badge: '44AB',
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
                badge: 'SEC 32',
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
                badge: 'DATES',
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
            subtitle: AppStrings.t(
              'Trial Balance, P&L & Balance Sheet, Items Master, Auto-Settle Receipts, Bank CSV & PDC',
              'Trial Balance, லாப-நஷ்டம், இருப்புநிலை, வரவுகள், வங்கி ஒப்பீடு & PDC',
            ),
            color: AppColors.emerald,
            items: [
              _HubTileData(
                title: AppStrings.t(
                  'Final Accounts (TB, P&L & B/S)',
                  'இறுதி கணக்குகள் (TB, P&L & B/S)',
                ),
                subtitle: AppStrings.t(
                  'Double-entry Trial Balance, Trading P&L & Balance Sheet PDF/CSV',
                  'Trial Balance, லாப-நஷ்ட கணக்கு & இருப்புநிலை அறிக்கை PDF/CSV',
                ),
                badge: 'PDF/CSV',
                keywords: 'final accounts trial balance trading profit loss balance sheet pdf csv',
                icon: Icons.account_balance_wallet_outlined,
                color: AppColors.emerald,
                onTap: () => _push(context, const FinalAccountsScreen()),
              ),
              _HubTileData(
                title: AppStrings.t(
                  'Item & Service Master',
                  'சேவை & பொருள் பட்டியல்',
                ),
                subtitle: AppStrings.t(
                  'Manage GST rates, HSN/SAC codes & default fee tariffs',
                  'GST விகிதம், HSN/SAC குறியீடு & கட்டணங்களை நிர்வகிக்க',
                ),
                badge: 'HSN/SAC',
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
                  'Estimates & Proforma bills with 1-tap conversion to Invoice',
                  'மதிப்பீடுகளை 1 தட்டலில் வரி பில்லாக மாற்றவும்',
                ),
                badge: 'ESTIMATE',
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
                  'Credit notes & GST outward liability adjustments',
                  'கிரெடிட் நோட்கள் & GST வரி சரிசெய்தல்களைப் பார்க்க',
                ),
                badge: 'CN',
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
                  'Client receipts, TDS entries & pending bill settlements',
                  'கிளையன்ட் வரவுகள், TDS & நிலுவைகளைக் கண்காணிக்க',
                ),
                badge: 'LEDGER',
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
                  'Daily IN/OUT daybook, Contra Cash/Bank & profit breakdown',
                  'தினசரி வரவு/செலவு பதிவேடு, Contra & லாப நிலை',
                ),
                badge: 'CASHBOOK',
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
                badge: 'BANK CSV',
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
                  'PDC deposit alerts, clear -> payment & quarterly tax challans',
                  'PDC நினைவூட்டல் & Advance Tax சலான் கண்காணிப்பு',
                ),
                badge: 'PDC',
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
            subtitle: AppStrings.t(
              'FSSAI/Trade renewals, Rule 33 challans, IT/GST credentials, scrutiny notices & File rack log',
              'உரிமம், Rule 33 சலான்கள், போர்ட்டல் கடவுச்சொல், நோட்டீஸ் & கோப்பு அடுக்கு',
            ),
            color: AppColors.amber,
            items: [
              _HubTileData(
                title: AppStrings.t(
                  'Licenses, Govt Fees & File Rack',
                  'உரிமங்கள், அரசு கட்டணம் & கோப்பு',
                ),
                subtitle: AppStrings.t(
                  'FSSAI/Trade renewals, Rule 33 Challan passbook & Rack log',
                  'உரிமப் புதுப்பிப்பு, அரசு கட்டணப் பதிவேடு & கோப்பு பதிவு',
                ),
                badge: 'RULE 33',
                keywords: 'license fssai trade iec msme govt fee challan rule 33 rack file',
                icon: Icons.folder_special_outlined,
                color: AppColors.amber,
                onTap: () => _push(context, const PracticeRegistersScreen()),
              ),
              _HubTileData(
                title: AppStrings.t(
                  'Portal Passwords & Tax Notices',
                  'போர்ட்டல் கடவுச்சொல் & நோட்டீஸ்',
                ),
                subtitle: AppStrings.t(
                  'Client IT/GST/TRACES logins, DSC PIN & scrutiny notice tracker',
                  'IT/GST Login கடவுச்சொல், DSC PIN & நோட்டீஸ் கண்காணிப்பு',
                ),
                badge: 'VAULT',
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
                badge: 'DOCS',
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
              '6. Team Payroll, Client Connect & Settings',
              '6. குழு சம்பளம், WhatsApp & அமைப்புகள்',
            ),
            subtitle: AppStrings.t(
              'Staff attendance & salary slips, RBAC audit log, Tamil/EN WhatsApp templates, Sync & Backup',
              'பணியாளர் சம்பளம், RBAC பதிவு, தமிழ்/EN WhatsApp வார்ப்புருக்கள் & Cloud Sync',
            ),
            color: AppColors.crimson,
            items: [
              _HubTileData(
                title: AppStrings.t(
                  'Staff Attendance & Salary Slips',
                  'பணியாளர் வருகை & சம்பள ரசீது',
                ),
                subtitle: AppStrings.t(
                  'Payslip PDF, filing commission & 1-tap Expense Cashbook post',
                  'மாதாந்திர சம்பள ரசீது PDF, கமிஷன் & செலவுப் பதிவு',
                ),
                badge: 'PAYSLIP',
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
                  'Task assignment board, RBAC permissions & operator audit log',
                  'பணி ஒதுக்கீடு, அனுமதி கட்டுப்பாடு & செயல் வரலாறு',
                ),
                badge: 'RBAC',
                keywords: 'staff operator role task board audit log pin',
                icon: Icons.badge_outlined,
                color: AppColors.sapphire,
                onTap: () => _push(context, const StaffAuditScreen()),
              ),
              _HubTileData(
                title: AppStrings.t(
                  'WhatsApp Templates & Broadcast',
                  'WhatsApp வார்ப்புருக்கள் & செய்திகள்',
                ),
                subtitle: AppStrings.t(
                  'Bilingual templates & 1-tap queue for QRMP, CMP-08, ITR & DSC',
                  'தமிழ்/ஆங்கில செய்தி வார்ப்புருக்கள் & QRMP/ITR குழு அனுப்புதல்',
                ),
                badge: 'TA / EN',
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
                  'Branded festival & birthday posters with office logo & QR',
                  'கிளையன்ட்களுக்குப் பண்டிகை வாழ்த்து போஸ்டர்களைப் பகிர',
                ),
                badge: 'POSTER',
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
                  'Browse upcoming Indian festivals & send quick greetings',
                  'வரவிருக்கும் பண்டிகைகள் & கிளையன்ட் வாழ்த்துகளைப் பார்க்க',
                ),
                badge: '365 DAYS',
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
                  'Verify Firestore real-time backup & pending sync queue',
                  'Firestore நேரடி காப்புப்பிரதி & Sync நிலையைச் சரிபார்க்க',
                ),
                badge: 'SYNC',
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
                  'Firm GSTIN, UPI QR, bank details, theme, backup & app lock',
                  'GSTIN, UPI QR, வங்கி விவரம், Theme, Backup & App Lock',
                ),
                badge: 'ADMIN',
                keywords: 'settings gstin upi qr theme dark mode backup pin lock',
                icon: Icons.settings_rounded,
                color: AppColors.slate,
                onTap: () => _push(context, const SettingsScreen()),
              ),
            ],
          ),
        ];

        final visibleSections = <({
          String key,
          String title,
          String subtitle,
          Color color,
          List<_HubTileData> items,
        })>[];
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
            visibleSections.add((
              key: s.key,
              title: s.title,
              subtitle: s.subtitle,
              color: s.color,
              items: filteredItems,
            ));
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
                  AppStrings.t('Tax Practice & Office Suite', 'வரி அலுவலகம் & நிர்வாக மையம்'),
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                ),
                Text(
                  AppStrings.t(
                    '28 Categorized Modules • GST, ITR, Audit, Final Accounts & CRM',
                    '6 பிரிவுகள் • GST, ITR, ஆடிட், இறுதி கணக்குகள் & CRM',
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
                    _loadRadar();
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
              constraints: const BoxConstraints(maxWidth: 1160),
              child: Column(
                children: [
                  // Search + Live Practice Radar
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
                    child: Column(
                      children: [
                        TextField(
                          controller: _searchCtrl,
                          onChanged: (_) => setState(() {}),
                          decoration: InputDecoration(
                            hintText: AppStrings.t(
                              'Search any module (e.g. AIS, Final Accounts, CMP-08, Payroll, FSSAI, Vault)...',
                              'எந்த வசதியையும் தேடுங்கள் (உதா: AIS, Final Accounts, Payroll, WhatsApp)...',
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
                        const SizedBox(height: 10),
                        SizedBox(
                          height: 36,
                          child: ListView(
                            scrollDirection: Axis.horizontal,
                            children: [
                              _hubAlertPill(
                                label: AppStrings.t('Overdue: $overdueCnt', 'நிலுவை: $overdueCnt'),
                                color: overdueCnt > 0 ? AppColors.crimson : AppColors.emerald,
                                icon: Icons.alarm_on_rounded,
                                onTap: () => _push(context, const PaymentManagementScreen()),
                              ),
                              const SizedBox(width: 8),
                              _hubAlertPill(
                                label: AppStrings.t('Tasks: $openTasks', 'பணிகள்: $openTasks'),
                                color: AppColors.sapphire,
                                icon: Icons.task_alt_rounded,
                                onTap: () => _push(context, const StaffAuditScreen(initialTab: 1)),
                              ),
                              const SizedBox(width: 8),
                              _hubAlertPill(
                                label: AppStrings.t('Notices: $openNotices', 'நோட்டீஸ்: $openNotices'),
                                color: openNotices > 0 ? AppColors.amber : AppColors.slate,
                                icon: Icons.gavel_rounded,
                                onTap: () => _push(context, const PortalLockerNoticesScreen(initialTab: 1)),
                              ),
                              const SizedBox(width: 8),
                              _hubAlertPill(
                                label: AppStrings.t(
                                  'Renewals: ${expLic + dscCnt}',
                                  'புதுப்பிப்பு: ${expLic + dscCnt}',
                                ),
                                color: (expLic + dscCnt) > 0 ? AppColors.amber : AppColors.slate,
                                icon: Icons.verified_outlined,
                                onTap: () => _push(context, const PracticeRegistersScreen(initialTab: 0)),
                              ),
                              const SizedBox(width: 8),
                              _hubAlertPill(
                                label: 'Unbilled: ${PracticeDigestService.formatHoursMinutes(unbilledMins)}',
                                color: const Color(0xFF0D9488),
                                icon: Icons.timer_outlined,
                                onTap: () => _push(context, const TimeTrackerScreen()),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),

                  // Category Filter Strip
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
                        final chipColor = isDark && cat.color == AppColors.obsidian
                            ? AppColors.sapphireBright
                            : cat.color;
                        return ChoiceChip(
                          avatar: Icon(
                            Icons.circle,
                            size: 10,
                            color: selected ? Colors.white : chipColor,
                          ),
                          label: Text(
                            cat.label,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: selected ? Colors.white : onSurface,
                            ),
                          ),
                          selected: selected,
                          selectedColor: chipColor,
                          backgroundColor: theme.cardColor,
                          showCheckmark: false,
                          onSelected: (_) => setState(() => _selectedCat = cat.key),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 6),

                  // Responsive Categorized Bento Grid
                  Expanded(
                    child: visibleSections.isEmpty
                        ? Center(
                            child: Text(
                              AppStrings.t(
                                'No office tools match "${_searchCtrl.text.trim()}"',
                                '"${_searchCtrl.text.trim()}" க்கான வசதி இல்லை',
                              ),
                              style: TextStyle(
                                color: onSurface.withValues(alpha: 0.6),
                              ),
                            ),
                          )
                        : LayoutBuilder(
                            builder: (context, gridConstraints) {
                              final w = gridConstraints.maxWidth;
                              final cols = w >= 920 ? 3 : (w >= 560 ? 2 : 1);
                              return ListView.separated(
                                padding: const EdgeInsets.fromLTRB(16, 10, 16, 32),
                                itemCount: visibleSections.length,
                                separatorBuilder: (_, _) => const SizedBox(height: 22),
                                itemBuilder: (_, idx) {
                                  final sec = visibleSections[idx];
                                  return Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      AppSectionHeader(
                                        title: sec.title,
                                        subtitle: sec.subtitle,
                                        accentColor: sec.color,
                                        trailing: Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 9,
                                            vertical: 3,
                                          ),
                                          decoration: BoxDecoration(
                                            color: sec.color.withValues(alpha: 0.12),
                                            borderRadius: BorderRadius.circular(999),
                                          ),
                                          child: Text(
                                            '${sec.items.length}',
                                            style: TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w800,
                                              color: sec.color,
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 12),
                                      GridView.builder(
                                        shrinkWrap: true,
                                        physics: const NeverScrollableScrollPhysics(),
                                        itemCount: sec.items.length,
                                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                                          crossAxisCount: cols,
                                          crossAxisSpacing: 12,
                                          mainAxisSpacing: 12,
                                          mainAxisExtent: cols == 1 ? 124 : 136,
                                        ),
                                        itemBuilder: (_, itemIdx) {
                                          final item = sec.items[itemIdx];
                                          return AppPracticeModuleCard(
                                            title: item.title,
                                            subtitle: item.subtitle,
                                            icon: item.icon,
                                            color: item.color,
                                            badgeText: item.badge,
                                            onTap: item.onTap,
                                          );
                                        },
                                      ),
                                    ],
                                  );
                                },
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

  Widget _hubAlertPill({
    required String label,
    required Color color,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final tint = isDark && color == AppColors.slate
        ? const Color(0xFF94A3B8)
        : color;
    return Material(
      color: tint.withValues(alpha: isDark ? 0.15 : 0.08),
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: tint.withValues(alpha: 0.28)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 13.5, color: tint),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                  color: tint,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HubTileData {
  final String title;
  final String subtitle;
  final String badge;
  final String keywords;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  const _HubTileData({
    required this.title,
    required this.subtitle,
    this.badge = '',
    this.keywords = '',
    required this.icon,
    required this.color,
    required this.onTap,
  });
}
