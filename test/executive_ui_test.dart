import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ps_tax_accounts/services/app_update_service.dart';
import 'package:ps_tax_accounts/theme/app_theme.dart';
import 'package:ps_tax_accounts/widgets/executive_ui.dart';

void main() {
  group('Executive UI Components & Release Metadata v1.2.1', () {
    test('AppUpdateService targets v1.2.1 and upgrades from v1.2.0 cleanly', () {
      expect(AppUpdateService.currentVersion, '1.2.1');
      expect(
        AppUpdateService.isReleaseNewer(
          tagName: 'v1.2.1-latest',
          localVersion: '1.2.0',
        ),
        isTrue,
      );
    });

    testWidgets(
      'Executive cards and semantic pills render without overflow in Light and Dark themes',
      (tester) async {
        int kpiTaps = 0;
        int radarTaps = 0;
        int moduleTaps = 0;

        Widget buildHarness(ThemeData theme) {
          return MaterialApp(
            theme: theme,
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const AppSectionHeader(
                      title: 'GST & Indirect Tax Practice',
                      subtitle: 'Monthly / Quarterly returns & ITC reconciliation',
                      accentColor: AppColors.emerald,
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final tone in SemanticTone.values)
                          AppStatusPill(
                            label: tone.name.toUpperCase(),
                            tone: tone,
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    AppMetricKpiCard(
                      title: 'Realized Revenue',
                      subtitle: 'Collected FY fees',
                      value: '₹1,25,000',
                      badgeText: '85% Recovered',
                      icon: Icons.account_balance_wallet_rounded,
                      accentColor: AppColors.emerald,
                      progressValue: 0.85,
                      onTap: () => kpiTaps++,
                    ),
                    const SizedBox(height: 12),
                    AppRadarStatTile(
                      label: 'Due Today',
                      value: '3 Deadlines',
                      icon: Icons.event_available_rounded,
                      color: AppColors.amber,
                      onTap: () => radarTaps++,
                    ),
                    const SizedBox(height: 12),
                    AppPracticeModuleCard(
                      title: 'GSTR-3B & 2B Reconciliation',
                      subtitle: 'Compare GSTR-2B credits vs Purchases & Expenses',
                      icon: Icons.fact_check_rounded,
                      color: AppColors.sapphire,
                      badgeText: 'GST',
                      onTap: () => moduleTaps++,
                    ),
                  ],
                ),
              ),
            ),
          );
        }

        // Verify narrow mobile layout in Light theme
        await tester.binding.setSurfaceSize(const Size(360, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(buildHarness(AppTheme.lightTheme()));
        await tester.pumpAndSettle();

        expect(find.text('GST & Indirect Tax Practice'), findsOneWidget);
        expect(find.text('INDIGO'), findsOneWidget);
        await tester.tap(find.text('Realized Revenue'));
        await tester.tap(find.text('3 Deadlines'));
        await tester.tap(find.text('GSTR-3B & 2B Reconciliation'));
        expect(kpiTaps, 1);
        expect(radarTaps, 1);
        expect(moduleTaps, 1);

        // Verify wide desktop layout in Dark theme
        await tester.binding.setSurfaceSize(const Size(1280, 800));
        await tester.pumpWidget(buildHarness(AppTheme.darkTheme()));
        await tester.pumpAndSettle();
        expect(find.text('GSTR-3B & 2B Reconciliation'), findsOneWidget);
      },
    );
  });
}
