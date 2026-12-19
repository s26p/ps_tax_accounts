import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';
import '../utils/app_strings.dart';
import '../widgets/global_search_dialog.dart';
import 'cloud_sync_settings_screen.dart';
import 'compliance_retainer_screen.dart';
import 'customer_list_screen.dart';
import 'expenses_cashbook_screen.dart';
import 'festivals_screen.dart';
import 'greeting_studio_screen.dart';
import 'gstr3b_itc_screen.dart';
import 'home_screen.dart';
import 'invoice_list_screen.dart';
import 'item_catalog_screen.dart';
import 'payment_management_screen.dart';
import 'reports_screen.dart';
import 'settings_screen.dart';
import 'staff_audit_screen.dart';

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

          return Scaffold(
            body: activeBody,
            bottomNavigationBar: Container(
              decoration: const BoxDecoration(
                color: Colors.white,
                border: Border(
                  top: BorderSide(color: AppColors.border),
                ),
              ),
              child: NavigationBar(
                height: 66,
                backgroundColor: Colors.white,
                surfaceTintColor: Colors.transparent,
                indicatorColor: AppColors.obsidian.withValues(alpha: 0.1),
                selectedIndex: _selectedIndex,
                onDestinationSelected: _setTab,
                destinations: destinations
                    .map(
                      (d) => NavigationDestination(
                        icon: Icon(d.icon, color: AppColors.textSecondary),
                        selectedIcon:
                            Icon(d.selectedIcon, color: AppColors.obsidian),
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

class _MoreHubTab extends StatelessWidget {
  final ValueChanged<int> onNavigateTab;
  final VoidCallback onTriggerRefresh;

  const _MoreHubTab({
    required this.onNavigateTab,
    required this.onTriggerRefresh,
  });

  Future<void> _push(BuildContext context, Widget screen) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => screen),
    );
    if (!context.mounted) return;
    onTriggerRefresh();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: AppStrings.locale,
      builder: (context, _, _) => Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: AppBar(
        automaticallyImplyLeading: false,
        backgroundColor: AppColors.obsidian,
        foregroundColor: Colors.white,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              AppStrings.t('Business & Advisory Hub', 'வணிகம் & வரி மையம்'),
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
            Text(
              AppStrings.t(
                'Compliance, GSTR-3B ITC, Catalog, Retainers & Reports',
                'வரி கண்காணிப்பு, GSTR-3B ITC, சேவை பட்டியல் & அறிக்கைகள்',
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
                onTriggerRefresh();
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
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
            children: [
              _sectionCard(
                context,
                title: AppStrings.t(
                    'Billing, Catalog & Vouchers', 'பில்லிங் & சேவைகள்'),
                items: [
                  _HubTileData(
                    title: AppStrings.t(
                      'Item & Service Master',
                      'சேவை & பொருள் பட்டியல்',
                    ),
                    subtitle: AppStrings.t(
                      'Manage GST rates, HSN/SAC codes & default fees',
                      'GST விகிதம், HSN/SAC குறியீடு & கட்டணங்களை நிர்வகிக்க',
                    ),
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
                    icon: Icons.payments_rounded,
                    color: AppColors.emerald,
                    onTap: () =>
                        _push(context, const PaymentManagementScreen()),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              _sectionCard(
                context,
                title: AppStrings.t(
                    'Tax Compliance, GSTR-3B & Retainers',
                    'வரி கண்காணிப்பு & மாதாந்திர Retainers'),
                items: [
                  _HubTileData(
                    title: AppStrings.t(
                      'Tax Compliance & Filing Tracker',
                      'GST / ITR / TDS / Audit கண்காணிப்பு',
                    ),
                    subtitle: AppStrings.t(
                      'Monthly GSTR-1/3B checklists, ARN tracking & WhatsApp Docs request',
                      'மாதாந்திர GSTR-1/3B பட்டியல், ARN & ஆவணக் கோரிக்கை',
                    ),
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
                    icon: Icons.autorenew_rounded,
                    color: AppColors.sapphire,
                    onTap: () => _push(
                        context, const ComplianceRetainerScreen(initialTab: 1)),
                  ),
                  _HubTileData(
                    title: AppStrings.t(
                      'GSTR-3B & ITC Tax Estimator',
                      'GSTR-3B வரி & ITC கணக்கீடு',
                    ),
                    subtitle: AppStrings.t(
                      'Output GST minus Credit Notes & Expense ITC Payable summary',
                      'வெளியீட்டு GST கழிவு & உள்ளீட்டு ITC வரிச் சுருக்கம்',
                    ),
                    icon: Icons.calculate_rounded,
                    color: const Color(0xFF0F766E),
                    onTap: () => _push(context, const Gstr3bItcScreen()),
                  ),
                  _HubTileData(
                    title: AppStrings.t(
                      'GST & GSTR-1 Tax Reports',
                      'GST & GSTR-1 வரி அறிக்கைகள்',
                    ),
                    subtitle: AppStrings.t(
                      'Tax summaries, GSTR-1 CSV/PDF & client ledgers PDF',
                      'வரி சுருக்கம், GSTR-1 CSV/PDF & கிளையன்ட் பேரேடு',
                    ),
                    icon: Icons.analytics_rounded,
                    color: const Color(0xFF0F766E),
                    onTap: () => _push(context, const ReportsScreen()),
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
                    icon: Icons.account_balance_wallet_rounded,
                    color: AppColors.crimson,
                    onTap: () => onNavigateTab(3),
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
                    icon: Icons.cloud_done_rounded,
                    color: AppColors.obsidian,
                    onTap: () =>
                        _push(context, const CloudSyncSettingsScreen()),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              _sectionCard(
                context,
                title: AppStrings.t(
                  'Client Engagement & Governance',
                  'கிளையன்ட் தொடர்பு & நிர்வாகம்',
                ),
                items: [
                  _HubTileData(
                    title: AppStrings.t(
                      'Greetings & Wishes Studio',
                      'வாழ்த்துப் பட வடிவமைப்பகம்',
                    ),
                    subtitle: AppStrings.t(
                      'Create & share branded festival posters to clients',
                      'கிளையன்ட்களுக்குப் பண்டிகை வாழ்த்து போஸ்டர்களைப் பகிர',
                    ),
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
                    icon: Icons.calendar_month_rounded,
                    color: const Color(0xFFD97706),
                    onTap: () => _push(context, const FestivalsScreen()),
                  ),
                  _HubTileData(
                    title: AppStrings.t(
                      'Office Profile & Settings',
                      'அலுவலக சுயவிவரம் & அமைப்புகள்',
                    ),
                    subtitle: AppStrings.t(
                      'GSTIN, UPI QR, bank details, backup & PIN lock',
                      'GSTIN, UPI QR, வங்கி விவரம், Backup & App Lock',
                    ),
                    icon: Icons.settings_rounded,
                    color: AppColors.slate,
                    onTap: () => _push(context, const SettingsScreen()),
                  ),
                  _HubTileData(
                    title: AppStrings.t(
                      'Staff Roles & Audit Log',
                      'பணியாளர்கள் & செயல் பதிவேடு',
                    ),
                    subtitle: AppStrings.t(
                      'Switch operator, set staff PIN & audit transaction history',
                      'பணியாளர் மாற்றம், PIN & செயல் வரலாற்றைப் பார்க்க',
                    ),
                    icon: Icons.badge_outlined,
                    color: AppColors.sapphire,
                    onTap: () => _push(context, const StaffAuditScreen()),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      ),
    );
  }

  Widget _sectionCard(
    BuildContext context, {
    required String title,
    required List<_HubTileData> items,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.border),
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
            child: Text(
              title.toUpperCase(),
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.8,
                color: AppColors.textMuted,
              ),
            ),
          ),
          for (int i = 0; i < items.length; i++) ...[
            if (i > 0)
              const Divider(height: 1, indent: 64, color: AppColors.divider),
            ListTile(
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              leading: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: items[i].color.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(items[i].icon, color: items[i].color, size: 21),
              ),
              title: Text(
                items[i].title,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
              subtitle: Text(
                items[i].subtitle,
                style: const TextStyle(
                  fontSize: 11.5,
                  color: AppColors.textSecondary,
                ),
              ),
              trailing: const Icon(
                Icons.chevron_right_rounded,
                color: AppColors.textMuted,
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
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  const _HubTileData({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.color,
    required this.onTap,
  });
}
