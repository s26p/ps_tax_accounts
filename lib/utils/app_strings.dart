import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class AppStrings {
  static final ValueNotifier<String> locale = ValueNotifier<String>('en');

  static bool get isTamil => locale.value == 'ta';

  static Future<void> loadSavedLocale() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString('app_locale') ?? 'en';
      if (saved == 'ta' || saved == 'en') {
        locale.value = saved;
      }
    } catch (_) {}
  }

  static Future<void> setLocale(String lang) async {
    final norm = lang == 'ta' ? 'ta' : 'en';
    locale.value = norm;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('app_locale', norm);
    } catch (_) {}
  }

  static Future<void> toggleLocale() async {
    await setLocale(isTamil ? 'en' : 'ta');
  }

  static String t(String en, String ta) => isTamil ? ta : en;

  // Navigation Tabs
  static String get navHome => t('Home', 'முகப்பு');
  static String get navParties => t('Parties', 'கிளையன்ட்கள்');
  static String get navBills => t('Bills', 'பில்கள்');
  static String get navCashbook => t('Cashbook', 'பணப்பதிவு');
  static String get navMore => t('More', 'மேலும்');

  // Dashboard & Quick Actions
  static String get quickSearchHint => t(
        'Search clients, bills, GSTIN, items, expenses, filings...',
        'கிளையன்ட், பில், GSTIN, சேவை, செலவுகள் தேடுக...',
      );
  static String get totalRevenue => t('Total Revenue', 'மொத்த வருவாய்');
  static String get realizedCollections =>
      t('Realized Collections', 'வசூலான தொகை');
  static String get pendingReceivables =>
      t('Pending Receivables', 'வரவேண்டிய நிலுவை');
  static String get registeredClients =>
      t('Registered Clients', 'பதிவு கிளையன்ட்கள்');
  static String get quickBillingTitle => t(
        'Quick Billing & Advisory Actions',
        'விரைவு பில் & ஆலோசனைச் செயல்கள்',
      );
  static String get actTaxBill => t('+ Tax Bill', '+ வரி பில்');
  static String get actQuotation => t('+ Quotation', '+ மதிப்பீடு');
  static String get actCreditNote => t('+ Credit Note', '+ கிரெடிட் நோட்');
  static String get actPaymentIn => t('+ Payment In', '+ வரவு');
  static String get actExpense => t('+ Expense', '+ செலவு');
  static String get actCompliance => t('Compliance', 'வரி கண்காணிப்பு');
  static String get actGstr3b => t('GSTR-3B ITC', 'GSTR-3B ITC');
  static String get actItems => t('Items Master', 'சேவை பட்டியல்');
  static String get actReports => t('GST Reports', 'GST அறிக்கை');
  static String get actGreetings => t('Greetings', 'வாழ்த்துகள்');
  static String get actBillThemes => t('Bill Themes', 'பில் தீம்கள்');
  static String get toCollect => t('To Collect', 'வரவேண்டிய தொகை');
  static String get expensesOut => t('Expenses', 'செலவுகள்');
  static String get newSaleBill => t('+ New Sale Bill', '+ புதிய பில்');
  static String get hybridOverviewTitle => t(
        'Billing & Tax Command Center',
        'பில்லிங் & வரி மையம்',
      );

  // Compliance Status Labels
  static String complianceStatusLabel(String status) {
    switch (status.toUpperCase()) {
      case 'DOCS_RECEIVED':
        return t('Docs Received', 'ஆவணங்கள் வரவு');
      case 'FILED':
        return t('Filed', 'தாக்கல் முடிந்தது');
      case 'PENDING':
      default:
        return t('Pending', 'நிலுவையில்');
    }
  }
}
