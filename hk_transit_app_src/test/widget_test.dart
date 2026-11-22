import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hk_transit_app/data/mtr_fare_savers.dart';
import 'package:hk_transit_app/main.dart';
import 'package:hk_transit_app/services/transit_database.dart';

void main() {
  testWidgets('HkTransitApp renders refined planner, collapsible filters, and MTR Fare Saver tab',
      (WidgetTester tester) async {
    await tester.runAsync(() => TransitDatabase.instance.ensureLoaded());
    await tester.pumpWidget(const HkTransitApp());
    await tester.pumpAndSettle();

    expect(find.text('香港交通智選'), findsOneWidget);
    expect(find.text('搜尋起點 / 地標 / 車站'), findsOneWidget);
    expect(find.text('搜尋目的地 / 商場 / 屋苑'), findsOneWidget);
    expect(kMtrFareSavers.length, equals(42));

    // Advanced filters start collapsed
    final filterToggle = find.textContaining('篩選條件 ▾');
    expect(filterToggle, findsOneWidget);
    expect(find.byType(Slider), findsNothing);

    // Tapping the filter toggle expands slider & transport mode chips
    await tester.tap(filterToggle);
    await tester.pumpAndSettle();
    expect(find.textContaining('篩選條件 ▴'), findsOneWidget);
    expect(find.byType(Slider), findsOneWidget);

    // Navigate to new MTR Fare Saver (特惠站) tab and verify locations & search
    await tester.tap(find.text('特惠站'));
    await tester.pumpAndSettle();
    expect(find.text('港鐵特惠站'), findsOneWidget);
    expect(find.text('中環至半山自動扶手電梯系統'), findsOneWidget);

    // Search by MTR station name (e.g. 荃灣西 -> 荃新天地)
    await tester.enterText(find.byType(TextField), '荃灣西');
    await tester.pumpAndSettle();
    expect(find.text('荃新天地'), findsOneWidget);
    expect(find.text('中環至半山自動扶手電梯系統'), findsNothing);
  });
}
