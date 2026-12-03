import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ps_tax_accounts/data/daily_calendar_events.dart';
import 'package:ps_tax_accounts/screens/greeting_studio_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('DailyCalendarEvents multi-observance coverage', () {
    test('Nov 18, 2026 includes World COPD Day, Madhavrao Peshwa, Batukeshwar Dutt and more without duplicates', () {
      final events = DailyCalendarEvents.getEventsForDate(DateTime(2026, 11, 18));
      final ids = events.map((e) => e.id).toList();

      expect(ids.toSet().length, ids.length, reason: 'Event IDs must be unique');
      expect(ids, contains('world_copd_day'));
      expect(ids, contains('madhavrao_peshwa'));
      expect(ids, contains('batukeshwar_dutt'));
      expect(ids, contains('naturopathy_day'));
      expect(ids, contains('v_shantaram_jayanti'));
      expect(ids, contains('daily_11-18'));
    });

    test('Every poster background asset referenced in calendar exists on disk', () {
      final allEvents = DailyCalendarEvents.getAllAnnualSpecialDays(year: 2026);
      expect(allEvents, isNotEmpty);

      final assetsToCheck = <String>{
        DailyCalendarEvents.birthdayPoster.backgroundAsset,
        ...allEvents.map((e) => e.value.backgroundAsset),
        ...PosterAssets.gallery
            .map((g) => g['asset'] ?? '')
            .where((a) => a.isNotEmpty),
      };

      for (final assetPath in assetsToCheck) {
        expect(
          File(assetPath).existsSync(),
          isTrue,
          reason: 'Missing poster asset on disk: $assetPath',
        );
      }
    });

    test('Floating weekday observances resolve cleanly for 2026', () {
      // 2026: 2nd Sunday of May = May 10 (Mother's Day)
      final mothers = DailyCalendarEvents.getEventsForDate(DateTime(2026, 5, 10));
      expect(mothers.any((e) => e.id == 'mothers_day'), isTrue);

      // 2026: 3rd Sunday of June = June 21 (Father's Day + Yoga Day)
      final fathers = DailyCalendarEvents.getEventsForDate(DateTime(2026, 6, 21));
      expect(fathers.any((e) => e.id == 'fathers_day'), isTrue);
      expect(fathers.any((e) => e.id == 'yoga_day'), isTrue);
    });

    test('Thematic festival and national posters match their dedicated high-res artworks', () {
      final karthigai = DailyCalendarEvents.getEventsForDate(DateTime(2026, 11, 24))
          .firstWhere((e) => e.id == 'karthigai_deepam');
      expect(karthigai.backgroundAsset, PosterAssets.karthigaiDeepam);
      expect(karthigai.displayAcronym, 'DEEPAM');

      final milkDay = DailyCalendarEvents.getEventsForDate(DateTime(2026, 11, 26))
          .firstWhere((e) => e.id == 'national_milk_day');
      expect(milkDay.backgroundAsset, PosterAssets.milkDay);
      expect(milkDay.displayAcronym, 'MILK DAY');

      final christmas = DailyCalendarEvents.getEventsForDate(DateTime(2026, 12, 25))
          .firstWhere((e) => e.id == 'christmas');
      expect(christmas.backgroundAsset, PosterAssets.christmas);
      expect(christmas.displayAcronym, 'XMAS');

      final pongal = DailyCalendarEvents.getEventsForDate(DateTime(2026, 1, 15))
          .firstWhere((e) => e.id == 'pongal');
      expect(pongal.backgroundAsset, PosterAssets.pongal);
      expect(pongal.displayAcronym, 'PONGAL');

      final farmers = DailyCalendarEvents.getEventsForDate(DateTime(2026, 12, 23))
          .firstWhere((e) => e.id == 'farmers_day');
      expect(farmers.backgroundAsset, PosterAssets.farmersDay);
      expect(farmers.displayAcronym, 'KISAN');

      final vinayagar = DailyCalendarEvents.getEventsForDate(DateTime(2026, 9, 14))
          .firstWhere((e) => e.id == 'vinayagar_chaturthi');
      expect(vinayagar.backgroundAsset, PosterAssets.vinayagar);
      expect(vinayagar.displayAcronym, 'GANESHA');

      final ayudha = DailyCalendarEvents.getEventsForDate(DateTime(2026, 10, 19))
          .firstWhere((e) => e.id == 'ayudha_pooja');
      expect(ayudha.backgroundAsset, PosterAssets.ayudhaPooja);
      expect(ayudha.displayAcronym, 'AYUDHA POOJA');

      final republic = DailyCalendarEvents.getEventsForDate(DateTime(2026, 1, 26))
          .firstWhere((e) => e.id == 'republic_day');
      expect(republic.backgroundAsset, PosterAssets.patrioticIndia);
      expect(republic.displayAcronym, 'REPUBLIC');

      // December dedicated posters verification
      final navy = DailyCalendarEvents.getEventsForDate(DateTime(2026, 12, 4))
          .firstWhere((e) => e.id == 'navy_day');
      expect(navy.backgroundAsset, PosterAssets.navyDay);

      final soil = DailyCalendarEvents.getEventsForDate(DateTime(2026, 12, 5))
          .firstWhere((e) => e.id == 'world_soil_day_12_05');
      expect(soil.backgroundAsset, PosterAssets.soilDay);

      final ambedkar = DailyCalendarEvents.getEventsForDate(DateTime(2026, 12, 6))
          .firstWhere((e) => e.id == 'ambedkar_mahaparinirvan');
      expect(ambedkar.backgroundAsset, PosterAssets.ambedkarNirvan);

      final bharathiyar = DailyCalendarEvents.getEventsForDate(DateTime(2026, 12, 11))
          .firstWhere((e) => e.id == 'bharathiyar_day');
      expect(bharathiyar.backgroundAsset, PosterAssets.bharathiyar);

      final vijayDiwas = DailyCalendarEvents.getEventsForDate(DateTime(2026, 12, 16))
          .firstWhere((e) => e.id == 'vijay_diwas');
      expect(vijayDiwas.backgroundAsset, PosterAssets.vijayDiwas);

      final ramanujan = DailyCalendarEvents.getEventsForDate(DateTime(2026, 12, 22))
          .firstWhere((e) => e.id == 'maths_day');
      expect(ramanujan.backgroundAsset, PosterAssets.ramanujanMaths);

      final consumer = DailyCalendarEvents.getEventsForDate(DateTime(2026, 12, 24))
          .firstWhere((e) => e.id == 'national_consumer_day');
      expect(consumer.backgroundAsset, PosterAssets.consumerRights);
    });

    test('getAllAnnualSpecialDays sorts chronologically starting from fromDate', () {
      final listFromNov25 = DailyCalendarEvents.getAllAnnualSpecialDays(
        year: 2026,
        fromDate: DateTime(2026, 11, 25),
      );
      expect(listFromNov25, isNotEmpty);
      expect(listFromNov25.first.key, '11-25');
      expect(listFromNov25.any((e) => e.key == '11-26'), isTrue);
      expect(listFromNov25.any((e) => e.key == '12-01'), isTrue);

      // Early year dates like Jan 01 should appear after Dec 31
      final lastIndexNov25 = listFromNov25.indexWhere((e) => e.key == '11-25');
      final indexJan01 = listFromNov25.indexWhere((e) => e.key == '01-01');
      expect(lastIndexNov25, lessThan(indexJan01));
    });
  });

  group('GreetingStudioScreen widget tests', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({
        'business_name': 'PS TAX CONSULTANCY',
        'owner_name': 'Tax Consultant',
        'business_mobile': '9876543210',
        'business_email': 'info@pstax.in',
      });
    });

    testWidgets('Renders Nov 18 observances and switches posters without overflow',
        (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: GreetingStudioScreen(
            initialDate: DateTime(2026, 11, 18),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));

      // Nov 18 observances should be present
      expect(find.textContaining('World COPD Day'), findsWidgets);
      expect(find.textContaining('Madhavrao Peshwa'), findsWidgets);

      // Tap Madhavrao Peshwa card and verify poster updates
      await tester.tap(find.textContaining('Madhavrao Peshwa').first);
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.textContaining('HISTORICAL TRIBUTE'), findsOneWidget);

      // Scroll horizontal list to bring Batukeshwar Dutt fully into view and tap
      final duttFinder = find.textContaining('Batukeshwar Dutt');
      await tester.scrollUntilVisible(
        duttFinder,
        150.0,
        scrollable: find.byType(Scrollable).at(1),
      );
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(duttFinder.first);
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.textContaining('FREEDOM FIGHTER JAYANTI'), findsOneWidget);

      expect(tester.takeException(), isNull);
    });
  });
}
