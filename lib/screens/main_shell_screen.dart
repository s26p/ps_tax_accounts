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
  final ValueNotifier<int> _refreshSignal = ValueNotifier<int>(0);
  final ValueNotifier<int> _addExpenseSignal = ValueNotifier<int>(0);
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
    _pages = [
      HomeScreen(
        embeddedInShell: true,
        onNavigateTab: _setTab,
        refreshSignal: _refreshSignal,
        onQuickExpense: () {
          _setTab(3);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _addExpenseSignal.value++;
          });
        },
      ),
      CustomerListScreen(
        embeddedInShell: true,
        refreshSignal: _refreshSignal,
      ),
      InvoiceListScreen(
        embeddedInShell: true,
        refreshSignal: _refreshSignal,
      ),
      ExpensesCashbookScreen(
        embeddedInShell: true,
        refreshSignal: _refreshSignal,
        addExpenseSignal: _addExpenseSignal,
      ),
      _MoreHubTab(
        onNavigateTab: _setTab,
        refreshSignal: _refreshSignal,
      ),
    ];
  }

  @override
  void dispose() {
    _refreshSignal.dispose();
    _addExpenseSignal.dispose();
    super.dispose();
  }

  void _setTab(int index) {
    if (index < 0 || index >= 5) return;
    if (_selectedIndex == index) {
      _refreshSignal.value++;
      return;
    }
    setState(() {
      _selectedIndex = index;
    });
    _refreshSignal.value++;
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: AppStrings.locale,
      builder: (context, _, _) {
        final destinations = _getDestinations();
        return CallbackShortcuts(
          bindings: <ShortcutActivator, VoidCallback>{
            const SingleActivator(LogicalKeyboardKey.keyK, control: true): () async {
              if (await GlobalSearchDialog.open(context) && mounted) {
                _refreshSignal.value++;
              }
            },
            const SingleActivator(LogicalKeyboardKey.digit1, control: true):
                () => _setTab(0),
            const SingleActivator(LogicalKeyboardKey.digit2, control: true):
                () => _setTab(1),
            const SingleActivator(LogicalKeyboardKey.digit3, control: true):
                () => _setTab(2),
            const SingleActivator(LogicalKeyboardKey.digit4, control: true):
                () => _setTab(3),
            const SingleActivator(LogicalKeyboardKey.digit5, control: true):
                () => _setTab(4),
          },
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
    );
      },
    );
  }
}

class _MoreHubTab extends StatelessWidget {
  final ValueChanged<int> onNavigateTab;
  final ValueNotifier<int> refreshSignal;

  const _MoreHubTab({
    required this.onNavigateTab,
    required this.refreshSignal,
  });

  Future<void> _push(BuildContext context, Widget screen) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => screen),
    );
    refreshSignal.value++;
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
            const Text(
              'Compliance, GSTR-3B ITC, Catalog, Retainers & Reports',
              style: TextStyle(fontSize: 11, color: Colors.white70),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Quick Search (Ctrl+K)',
            icon: const Icon(Icons.search_rounded),
            onPressed: () async {
              if (await GlobalSearchDialog.open(context)) {
                refreshSignal.value++;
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
                    title: 'Item & Service Master',
                    subtitle: 'Manage GST rates, HSN/SAC codes & default fees',
                    icon: Icons.inventory_2_rounded,
                    color: AppColors.sapphire,
                    onTap: () => _push(context, const ItemCatalogScreen()),
                  ),
                  _HubTileData(
                    title: 'Quotations & Proforma Bills',
                    subtitle: 'View estimates and convert with 1 tap to Tax Invoice',
                    icon: Icons.request_quote_rounded,
                    color: const Color(0xFF4338CA),
                    onTap: () => _push(
                      context,
                      const InvoiceListScreen(initialDocFilter: 'QUOTATION'),
                    ),
                  ),
                  _HubTileData(
                    title: 'Credit Notes & Adjustments',
                    subtitle: 'View credit notes & GST outward liability adjustments',
                    icon: Icons.assignment_return_rounded,
                    color: const Color(0xFF0369A1),
                    onTap: () => _push(
                      context,
                      const InvoiceListScreen(initialDocFilter: 'CREDIT_NOTE'),
                    ),
                  ),
                  _HubTileData(
                    title: 'Payments & Auto-Settle Ledger',
                    subtitle: 'Track client receipts, modes & pending settlements',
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
                    subtitle: 'Monthly GSTR-1/3B checklists, ARN tracking & WhatsApp Docs request',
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
                    subtitle: '1-Tap invoice generation for monthly/quarterly/yearly clients',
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
                    subtitle: 'Output GST minus Credit Notes & Expense ITC Payable summary',
                    icon: Icons.calculate_rounded,
                    color: const Color(0xFF0F766E),
                    onTap: () => _push(context, const Gstr3bItcScreen()),
                  ),
                  _HubTileData(
                    title: 'GST & GSTR-1 Tax Reports',
                    subtitle: 'Tax summaries, GSTR-1 CSV/PDF & client ledgers PDF',
                    icon: Icons.analytics_rounded,
                    color: const Color(0xFF0F766E),
                    onTap: () => _push(context, const ReportsScreen()),
                  ),
                  _HubTileData(
                    title: 'Cashbook, Expenses & P&L',
                    subtitle: 'Daily IN/OUT register, business costs & profit view',
                    icon: Icons.account_balance_wallet_rounded,
                    color: AppColors.crimson,
                    onTap: () => onNavigateTab(3),
                  ),
                  _HubTileData(
                    title: 'Cloud Sync & Diagnostics',
                    subtitle: 'Verify Firestore real-time backup & sync health',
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
                title: 'Client Engagement & Governance',
                items: [
                  _HubTileData(
                    title: 'Greetings & Wishes Studio',
                    subtitle: 'Create & share branded festival posters to clients',
                    icon: Icons.celebration_rounded,
                    color: AppColors.amber,
                    onTap: () => _push(
                      context,
                      GreetingStudioScreen(initialDate: DateTime.now()),
                    ),
                  ),
                  _HubTileData(
                    title: '365-Day Festivals Calendar',
                    subtitle: 'Browse upcoming Indian festivals & client wishes',
                    icon: Icons.calendar_month_rounded,
                    color: const Color(0xFFD97706),
                    onTap: () => _push(context, const FestivalsScreen()),
                  ),
                  _HubTileData(
                    title: 'Office Profile & Settings',
                    subtitle: 'GSTIN, UPI QR, bank details, backup & PIN lock',
                    icon: Icons.settings_rounded,
                    color: AppColors.slate,
                    onTap: () => _push(context, const SettingsScreen()),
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
