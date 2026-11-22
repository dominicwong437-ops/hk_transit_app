import 'package:flutter_test/flutter_test.dart';
import 'package:hk_transit_app/data/hk_landmarks.dart';
import 'package:hk_transit_app/data/mtr_exits_official.dart';
import 'package:hk_transit_app/data/mtr_guide_data.dart';
import 'package:hk_transit_app/models/transit_models.dart';
import 'package:hk_transit_app/services/app_prefs.dart';
import 'package:hk_transit_app/services/bbi_rule_engine.dart';
import 'package:hk_transit_app/services/fare_calculator.dart';
import 'package:hk_transit_app/services/hk_gov_api.dart';
import 'package:hk_transit_app/services/route_planner.dart';
import 'package:hk_transit_app/services/transit_database.dart';

void _assertLegDurationInvariant(List<RouteOption> routes, String label) {
  for (final r in routes) {
    final sum = r.legs.fold<int>(0, (s, l) => s + l.durationMin);
    expect(
      r.totalTimeMin,
      equals(sum),
      reason: '[$label] Route "${r.title}" totalTimeMin (${r.totalTimeMin}) != sum of legs ($sum)!',
    );
    // No MTR option may lack an actual MTR train leg (e.g. paid-area walk tunnel only!)
    if (r.id.startsWith('mtr-')) {
      expect(
        r.legs.any((l) => l.mode == TransportMode.mtr),
        isTrue,
        reason: '[$label] MTR route "${r.title}" has ZERO MTR train legs!',
      );
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Verifies joint KMB+CTB ETA merging, 1km radius, IFC->Central fix, leg-sum invariant, and English search', () async {
    final db = TransitDatabase.instance;
    await db.ensureLoaded();

    // 1. Verify Joint KMB + CTB ETA merging & chronological sorting
    final merged = HkGovApi.mergeAndSortJointEtas(
      const [
        EtaEntry(minutes: 6, operatorTag: '九巴'),
        EtaEntry(minutes: 15, operatorTag: '九巴'),
        EtaEntry(minutes: 6, operatorTag: '九巴'), // duplicate
      ],
      const [
        EtaEntry(minutes: 2, operatorTag: '城巴'),
        EtaEntry(minutes: 11, operatorTag: '城巴'),
      ],
    );
    expect(merged.map((e) => e.minutes).toList(), [2, 6, 11, 15]);
    expect(merged.map((e) => e.operatorTag).toList(), ['城巴', '九巴', '城巴', '九巴']);
    expect(merged.map((e) => e.formatShort()).toList(), [
      '2分鐘(城巴)',
      '6分鐘(九巴)',
      '11分鐘(城巴)',
      '15分鐘(九巴)',
    ]);

    final sun1400 = DateTime.utc(2026, 11, 22, 14, 0);

    // 2. Verify IFC -> Central Station (and TST -> East TST) NEVER suggests paid-area MTR tunnel walk!
    final ifc = searchHkLandmarks('IFC').first;
    final centralMtr = db.getStopPlaceById('CEN')!;
    final ifcToCen = await RoutePlanner.planRoutes(
      ifc,
      centralMtr,
      searchRadiusMeters: 600,
      departureTimeHk: sun1400,
      fetchLiveEta: false,
    );
    expect(ifcToCen, isNotEmpty);
    _assertLegDurationInvariant(ifcToCen, 'IFC->Central');
    for (final r in ifcToCen) {
      expect(r.legs.any((l) => l.routeDisplay == '站內長隧道'), isFalse,
          reason: 'Must NOT suggest entering MTR paid-area tunnel from IFC to Central!');
    }
    expect(ifcToCen.any((r) => r.id == 'walk-direct'), isTrue);
    // ignore: avoid_print
    print('=== IFC -> 中環站 (${ifcToCen.length} options) ===');
    for (final r in ifcToCen) {
      // ignore: avoid_print
      print('  ${r.title} | \$${r.discountedAdultFare} | ${r.totalTimeMin}m | legs=${r.legs.map((l) => "${l.routeDisplay}(${l.durationMin}m)").join(" + ")}');
    }

    // Also check TST <-> East TST
    final tst = db.getStopPlaceById('TST')!;
    final ets = db.getStopPlaceById('ETS')!;
    final tstToEts = await RoutePlanner.planRoutes(
      tst,
      ets,
      searchRadiusMeters: 600,
      departureTimeHk: sun1400,
      fetchLiveEta: false,
    );
    _assertLegDurationInvariant(tstToEts, 'TST->ETS');
    for (final r in tstToEts) {
      expect(r.legs.any((l) => l.routeDisplay == '站內長隧道'), isFalse);
    }

    // 3. Verify 1km walking search radius & leg-sum invariant on major corridors
    final originEn = db.searchStops('Sha Tin Station').first;
    final destEn = db.searchStops('Times Square').first;
    final enRoutes = await RoutePlanner.planRoutes(
      originEn,
      destEn,
      searchRadiusMeters: 1000,
      departureTimeHk: sun1400,
      fetchLiveEta: false,
    );
    expect(enRoutes, isNotEmpty);
    _assertLegDurationInvariant(enRoutes, 'ShaTin->TimesSquare');

    final taiHing = db.searchStops('大興體育館').first;
    final yauTong = db.getStopPlaceById('YAT')!;
    final sunRoutes = await RoutePlanner.planRoutes(
      taiHing,
      yauTong,
      searchRadiusMeters: 800,
      departureTimeHk: sun1400,
      paymentMethod: PaymentMethod.ePayment,
      fetchLiveEta: false,
    );
    expect(sunRoutes, isNotEmpty);
    _assertLegDurationInvariant(sunRoutes, 'TaiHing->YauTong');
    for (final r in sunRoutes) {
      for (final l in r.legs) {
        expect(l.routeNo, isNot('603P'));
        expect(l.routeNo, isNot('258S'));
        expect(l.routeNo.startsWith('N'), isFalse);
      }
    }
    // ignore: avoid_print
    print('=== Sunday 14:00 大興 -> 油塘 (${sunRoutes.length} routes, all leg sums exact!) ===');
    for (final r in sunRoutes.take(3)) {
      // ignore: avoid_print
      print('  ${r.title} | ${FareCalculator.buildFareFormula(r, PassengerType.adult)} | ${r.totalTimeMin}m');
    }

    // 4. Verify overnight Red Van & leg-sum invariant
    final night0130 = DateTime.utc(2026, 11, 22, 1, 30);
    final mok = db.getStopPlaceById('MOK')!;
    final kwt = db.getStopPlaceById('KWT')!;
    final nightRoutes = await RoutePlanner.planRoutes(
      mok,
      kwt,
      searchRadiusMeters: 600,
      departureTimeHk: night0130,
      includeRedVan: true,
      fetchLiveEta: false,
    );
    _assertLegDurationInvariant(nightRoutes, 'MongKok->KwunTong 01:30');
    expect(nightRoutes.any((r) => r.legs.any((l) => l.mode == TransportMode.redVan)), isTrue);
    expect(nightRoutes.any((r) => r.legs.any((l) => l.mode == TransportMode.mtr)), isFalse);

    // 5. Verify official LandsD 593 MTR exits & closest-exit selection (never picking a far exit!)
    final ntp = searchHkLandmarks('新城市廣場').first;
    final shtExit = MtrGuideData.nearestExitTo('SHT', ntp.lat, ntp.lng)!;
    expect(['A1', 'A2', 'A3', 'A4'], contains(shtExit.$1.code));
    expect(shtExit.$2, lessThan(160));
    final ntpWalk = MtrGuideData.estimateHkWalk(
      fromLat: ntp.lat,
      fromLng: ntp.lng,
      toLat: shtExit.$1.lat,
      toLng: shtExit.$1.lng,
      overrideStraightMeters: shtExit.$2,
      mtrStationCode: 'SHT',
    );
    expect(ntpWalk.minutes, lessThanOrEqualTo(4));
    // ignore: avoid_print
    print('CLOSEST EXIT 新城市廣場 -> 沙田站 ${shtExit.$1.code}出口 (${shtExit.$2.round()}m, ${ntpWalk.minutes}m)');

    final langham = searchHkLandmarks('朗豪坊').first;
    final mokExit = MtrGuideData.nearestExitTo('MOK', langham.lat, langham.lng)!;
    expect(['C3', 'C4', 'E1'], contains(mokExit.$1.code));
    expect(mokExit.$2, lessThan(130));
    // ignore: avoid_print
    print('CLOSEST EXIT 朗豪坊 -> 旺角站 ${mokExit.$1.code}出口 (${mokExit.$2.round()}m)');

    final sogo = searchHkLandmarks('崇光百貨').first;
    final cabExit = MtrGuideData.nearestExitTo('CAB', sogo.lat, sogo.lng)!;
    expect(['D1', 'D2', 'D3', 'D4'], contains(cabExit.$1.code));
    expect(cabExit.$2, lessThan(50));
    // ignore: avoid_print
    print('CLOSEST EXIT 崇光百貨 -> 銅鑼灣站 ${cabExit.$1.code}出口 (${cabExit.$2.round()}m)');

    final landmark = searchHkLandmarks('置地廣場').first;
    final cenExit = MtrGuideData.nearestExitTo('CEN', landmark.lat, landmark.lng)!;
    expect(['G', 'E', 'D1'], contains(cenExit.$1.code));
    expect(cenExit.$2, lessThan(80));
    // ignore: avoid_print
    print('CLOSEST EXIT 置地廣場 -> 中環站 ${cenExit.$1.code}出口 (${cenExit.$2.round()}m)');

    final slopeWalk = MtrGuideData.estimateHkWalk(
      fromLat: 22.2750,
      fromLng: 114.1550,
      toLat: 22.2770,
      toLng: 114.1550,
    );
    expect(slopeWalk.hasSlope, isTrue);

    final prefs = AppPrefs.instance;
    await prefs.clearRecentTrips();
    final lms = kHkLandmarks.take(6).map((e) => e.toTransitPlace()).toList();
    for (int i = 0; i < 5; i++) {
      await prefs.recordRecentTrip(lms[i], lms[i + 1]);
    }
    expect(prefs.recentTrips.length, 4);

    // 6. Verify all landmarks have unique IDs and distant places are NEVER grouped together
    final lmIds = kHkLandmarks.map((l) => l.id).toList();
    expect(lmIds.toSet().length, equals(lmIds.length), reason: 'Duplicate landmark IDs found!');

    final citywalk = searchHkLandmarks('荃新天地').first;
    final dpark = searchHkLandmarks('愉景新城').first;
    final lukYeung = searchHkLandmarks('綠楊坊').first;
    expect({citywalk.id, dpark.id, lukYeung.id}.length, equals(3));
    expect(TransitDatabase.distanceMeters(citywalk.lat, citywalk.lng, dpark.lat, dpark.lng), greaterThan(500));
    expect(TransitDatabase.distanceMeters(citywalk.lat, citywalk.lng, lukYeung.lat, lukYeung.lng), greaterThan(500));

    final eastPoint = searchHkLandmarks('東港城').first;
    final mcp = searchHkLandmarks('新都城中心').first;
    expect(eastPoint.id, isNot(equals(mcp.id)));
    expect(TransitDatabase.distanceMeters(eastPoint.lat, eastPoint.lng, mcp.lat, mcp.lng), greaterThan(800));

    final mPlus = searchHkLandmarks('M+').first;
    final palace = searchHkLandmarks('香港故宮文化博物館').first;
    expect(mPlus.id, isNot(equals(palace.id)));
    expect(TransitDatabase.distanceMeters(mPlus.lat, mPlus.lng, palace.lat, palace.lng), greaterThan(300));

    // 7. Verify WGS84 vs HK1980 sanity: all 593 MTR exits must fall within HK land bounds & <= 1km from station centre
    for (final entry in kOfficialMtrExits.entries) {
      final st = db.getStopPlaceById(entry.key);
      for (final ex in entry.value) {
        expect(ex.lat, inInclusiveRange(22.15, 22.58),
            reason: '${entry.key} exit ${ex.code} lat ${ex.lat} out of HK WGS84 bounds');
        expect(ex.lng, inInclusiveRange(113.82, 114.45),
            reason: '${entry.key} exit ${ex.code} lng ${ex.lng} out of HK WGS84 bounds');
        if (st != null) {
          final dist = TransitDatabase.distanceMeters(st.lat, st.lng, ex.lat, ex.lng);
          expect(dist, lessThanOrEqualTo(1000),
              reason: '${entry.key} exit ${ex.code} is ${dist.round()}m from station centre (>1km)');
        }
      }
    }

    // 8. Verify Levenshtein fuzzy typo matching (e.g. 「朗豪方」 -> 「朗豪坊」)
    final fuzzyLangham = searchHkLandmarks('朗豪方');
    expect(fuzzyLangham, isNotEmpty);
    expect(fuzzyLangham.first.nameZh, contains('朗豪坊'));

    // 9. Verify direction switch (findOppositeRoute), circular detection, and headway banner
    final kmb1Out = db.routes.firstWhere(
      (r) => r.mode == TransportMode.kmb && r.routeNo == '1' && r.bound == 'O',
    );
    final kmb1Opp = db.findOppositeRoute(kmb1Out);
    expect(kmb1Opp, isNotNull);
    expect(kmb1Opp!.bound, equals('I'));
    expect(kmb1Opp.destZh, equals(kmb1Out.origZh));

    final ealLmc = db.routes.firstWhere(
      (r) => r.mode == TransportMode.mtr && r.routeNo == 'EAL' && r.origZh == '落馬洲',
    );
    final ealLmcOpp = db.findOppositeRoute(ealLmc);
    expect(ealLmcOpp, isNotNull);
    expect(ealLmcOpp!.destZh, equals('落馬洲'));

    final circularRoute = db.routes.firstWhere((r) => r.isCircular);
    expect(db.findOppositeRoute(circularRoute), isNull);

    final dayBanner = kmb1Out.statusAndScheduleBanner(DateTime.utc(2026, 11, 23, 8, 30), db.holidays);
    expect(dayBanner, contains('服務中'));
    expect(dayBanner, contains('分鐘一班'));
    final closedBanner = kmb1Out.statusAndScheduleBanner(DateTime.utc(2026, 11, 23, 3, 0), db.holidays);
    expect(closedBanner, contains('現已收車'));

    // 10. Verify transfer titles use '→' (no ' 轉 ') and fare breakdown uses per-leg format (no '=' equation)
    for (final r in sunRoutes) {
      expect(r.title, isNot(contains(' 轉 ')));
      final bd = FareCalculator.buildFareFormula(r, PassengerType.adult);
      expect(bd, isNot(contains('=')));
    }

    // 11. Verify 荃景花園 -> 圍方 discovers 48X -> 46X @ 城門隧道轉車站 with FREE transfer ($9.3 total!)
    final tsuenKing = db.searchStops('荃景花園').first;
    final theWai = searchHkLandmarks('圍方').first;
    final tkgToWai = await RoutePlanner.planRoutes(
      tsuenKing,
      theWai,
      searchRadiusMeters: 500,
      departureTimeHk: sun1400,
      fetchLiveEta: false,
    );
    _assertLegDurationInvariant(tkgToWai, 'TsuenKing->TheWai');
    // ignore: avoid_print
    print('=== 荃景花園 -> 圍方 (${tkgToWai.length} options) ===');
    for (final r in tkgToWai.take(5)) {
      // ignore: avoid_print
      print('  ${r.title} | \$${r.discountedAdultFare} (orig \$${r.originalAdultFare}) | ${r.totalTimeMin}m | ${FareCalculator.buildFareFormula(r, PassengerType.adult)} | ${r.discountDescription ?? ""}');
    }
    final r48x46x = tkgToWai.where((r) => r.title.contains('48X') && r.title.contains('46X')).toList();
    expect(r48x46x, isNotEmpty, reason: 'Must discover 九巴 48X → 九巴 46X via 城門隧道轉車站!');
    expect(r48x46x.first.discountedAdultFare, closeTo(9.3, 0.05));
    expect(r48x46x.first.discountDescription, contains('城門隧道轉車站'));
    expect(
      FareCalculator.calculateOptionFare(r48x46x.first, PassengerType.elderly),
      closeTo(2.0, 0.05),
    );

    // 12. Verify Official BbiRuleEngine (106,777 KMB BBI_routeF1/B1.js rules + cross-operator + 2026 「兩蚊兩折」)
    expect(BbiRuleEngine.instance.totalLoadedRules, greaterThan(100000));

    final rA34 = db.routes.firstWhere((r) => r.mode == TransportMode.lwb && r.routeNo == 'A34' && r.bound == 'I');
    final r58mO = db.routes.firstWhere((r) => r.mode == TransportMode.kmb && r.routeNo == '58M' && r.bound == 'O' && r.serviceType == '1');
    final r66mO = db.routes.firstWhere((r) => r.mode == TransportMode.kmb && r.routeNo == '66M' && r.bound == 'O' && r.serviceType == '1');

    // (a) LWB A34 local section fare ($6.8) -> KMB 58M ($10.8) MUST NOT get free $10.8 transfer ($17.6 total!)
    final a34SectionTo58m = FareCalculator.calculateAdultWithBbi([
      RouteLeg(
        mode: TransportMode.lwb,
        routeIdx: rA34.idx,
        routeNo: 'A34',
        routeDisplay: '龍運 A34',
        fromName: '屯門',
        toName: '紅橋',
        stopsCount: 3,
        durationMin: 10,
        adultFare: 6.8,
        fullAdultFare: 15.7,
        note: '',
      ),
      RouteLeg(
        mode: TransportMode.kmb,
        routeIdx: r58mO.idx,
        routeNo: '58M',
        routeDisplay: '九巴 58M',
        fromName: '紅橋',
        toName: '葵芳站',
        stopsCount: 10,
        durationMin: 30,
        adultFare: 10.8,
        fullAdultFare: 10.8,
        note: '',
      ),
    ]);
    expect(a34SectionTo58m.discountedFare, closeTo(17.6, 0.05));

    // (b) LWB A34 full Airport fare ($15.7) -> KMB 58M ($10.8) gets official free feeder ($15.7 total)
    final a34FullTo58m = FareCalculator.calculateAdultWithBbi([
      RouteLeg(
        mode: TransportMode.lwb,
        routeIdx: rA34.idx,
        routeNo: 'A34',
        routeDisplay: '龍運 A34',
        fromName: '機場',
        toName: '紅橋',
        stopsCount: 8,
        durationMin: 30,
        adultFare: 15.7,
        fullAdultFare: 15.7,
        note: '',
      ),
      RouteLeg(
        mode: TransportMode.kmb,
        routeIdx: r58mO.idx,
        routeNo: '58M',
        routeDisplay: '九巴 58M',
        fromName: '紅橋',
        toName: '葵芳站',
        stopsCount: 10,
        durationMin: 30,
        adultFare: 10.8,
        fullAdultFare: 10.8,
        note: '',
      ),
    ]);
    expect(a34FullTo58m.discountedFare, closeTo(15.7, 0.05));

    // (c) KMB 66M ($9.6) -> KMB 58M ($10.8) AT 屯門公路轉車站 (official xchange hub) pays difference $1.2 -> $10.8 total!
    final r66mTo58mHub = FareCalculator.calculateAdultWithBbi([
      RouteLeg(
        mode: TransportMode.kmb,
        routeIdx: r66mO.idx,
        routeNo: '66M',
        routeDisplay: '九巴 66M',
        fromName: '大興邨',
        toName: '屯門公路轉車站',
        stopsCount: 6,
        durationMin: 15,
        adultFare: 9.6,
        fullAdultFare: 9.6,
        note: '',
      ),
      RouteLeg(
        mode: TransportMode.kmb,
        routeIdx: r58mO.idx,
        routeNo: '58M',
        routeDisplay: '九巴 58M',
        fromName: '屯門公路轉車站',
        toName: '葵芳站',
        stopsCount: 8,
        durationMin: 22,
        adultFare: 10.8,
        fullAdultFare: 10.8,
        note: '',
      ),
    ]);
    expect(r66mTo58mHub.discountedFare, closeTo(10.8, 0.05));
    expect(r66mTo58mHub.description, contains('屯門公路轉車站'));

    // (d) KMB 66M ($9.6) -> KMB 58M ($5.8) AT 荃灣眾安街 (NOT 屯門公路轉車站!) does NOT trigger fake free transfer!
    final r66mTo58mNonHub = FareCalculator.calculateAdultWithBbi([
      RouteLeg(
        mode: TransportMode.kmb,
        routeIdx: r66mO.idx,
        routeNo: '66M',
        routeDisplay: '九巴 66M',
        fromName: '大興邨',
        toName: '荃灣眾安街',
        stopsCount: 10,
        durationMin: 25,
        adultFare: 9.6,
        fullAdultFare: 9.6,
        note: '',
      ),
      RouteLeg(
        mode: TransportMode.kmb,
        routeIdx: r58mO.idx,
        routeNo: '58M',
        routeDisplay: '九巴 58M',
        fromName: '荃灣眾安街',
        toName: '葵芳站',
        stopsCount: 5,
        durationMin: 12,
        adultFare: 5.8,
        fullAdultFare: 10.8,
        note: '',
      ),
    ]);
    expect(r66mTo58mNonHub.discountedFare, closeTo(15.4, 0.05));

    // (e) Cross-operator Octopus-only check: KMB 19 -> MTR at 鑽石山站 ($1.0 Octopus, $0 ePayment)
    final kmb19MtrLegs = [
      RouteLeg(
        mode: TransportMode.kmb,
        routeNo: '19',
        routeDisplay: '九巴 19',
        fromName: '安達臣',
        toName: '鑽石山站',
        stopsCount: 6,
        durationMin: 15,
        adultFare: 6.4,
        note: '',
      ),
      RouteLeg(
        mode: TransportMode.mtr,
        routeNo: 'KTL',
        routeDisplay: '觀塘綫',
        fromName: '鑽石山站',
        toName: '旺角站',
        stopsCount: 5,
        durationMin: 12,
        adultFare: 6.0,
        note: '',
      ),
    ];
    expect(
      FareCalculator.calculateAdultWithBbi(kmb19MtrLegs, paymentMethod: PaymentMethod.octopus).discountedFare,
      closeTo(11.4, 0.05),
    );
    expect(
      FareCalculator.calculateAdultWithBbi(kmb19MtrLegs, paymentMethod: PaymentMethod.ePayment).discountedFare,
      closeTo(12.4, 0.05),
    );

    // (f) Official April 3, 2026 「兩蚊兩折」 stacking order:
    // KMB: deduct BBI first, then apply 「兩蚊兩折」 ($14.6 - $11.2 = $3.4 -> $2.0)
    expect(
      BbiRuleEngine.calculateLeg2Payable(
        leg1Paid: 9.6,
        leg2BaseFare: 14.6,
        discountMode: BbiDiscountMode.fixedDiscount,
        discountValue: 11.2,
        isJoyYouOrDisabled: true,
        provider: BbiStackingProvider.kmbLwb,
      ),
      closeTo(2.0, 0.01),
    );
    // MTR: apply 「兩蚊兩折」 first, then deduct MTR BBI ($12.0 * 0.2 = $2.4 -> $2.4 - $0.5 = $1.9)
    expect(
      BbiRuleEngine.calculateLeg2Payable(
        leg1Paid: 6.0,
        leg2BaseFare: 12.0,
        discountMode: BbiDiscountMode.rebate,
        discountValue: 0.5,
        isJoyYouOrDisabled: true,
        provider: BbiStackingProvider.mtr,
      ),
      closeTo(1.9, 0.01),
    );

    // 13. Schema 2026.1 — 5 Major KMB Tunnel/Highway Interchanges
    expect(BbiRuleEngine.instance.totalLoadedHubs, equals(5));

    RouteLeg kmbLeg({
      required String routeNo,
      required String dest,
      required String from,
      required String to,
      required double fare,
      double? fullFare,
      TransportMode mode = TransportMode.kmb,
    }) =>
        RouteLeg(
          mode: mode,
          routeNo: routeNo,
          routeDisplay: '${mode.label} $routeNo（往$dest）',
          fromName: from,
          toName: to,
          stopsCount: 8,
          durationMin: 20,
          adultFare: fare,
          fullAdultFare: fullFare ?? fare,
          note: '',
        );

    // 13a. KMB_TAI_LAM_TUNNEL (大欖隧道轉車站)
    // Slash-group exclusion: 69M -> 69P gets NO discount
    expect(
      FareCalculator.calculateAdultWithBbi([
        kmbLeg(routeNo: '69M', dest: '葵芳站', from: '天水圍市中心', to: '大欖隧道轉車站', fare: 11.5),
        kmbLeg(routeNo: '69P', dest: '葵芳站', from: '大欖隧道轉車站', to: '葵芳站', fare: 11.5),
      ]).discountedFare,
      closeTo(23.0, 0.05),
    );
    // Eastbound REBATE: 68E ($15.8) -> 68M ($11.5) => -$1.0 rebate => $14.8 adult, $7.4 child
    final tlt68eTo68mLegs = [
      kmbLeg(routeNo: '68E', dest: '青衣站', from: '元朗公園', to: '大欖隧道轉車站', fare: 15.8),
      kmbLeg(routeNo: '68M', dest: '荃灣站', from: '大欖隧道轉車站', to: '荃灣站', fare: 11.5),
    ];
    final tlt68eRes = FareCalculator.calculateAdultWithBbi(tlt68eTo68mLegs);
    expect(tlt68eRes.discountedFare, closeTo(14.8, 0.05));
    final tlt68eOpt = RouteOption(
      id: 'test-tlt-rebate',
      title: '九巴 68E → 九巴 68M',
      originalAdultFare: tlt68eRes.originalFare,
      discountedAdultFare: tlt68eRes.discountedFare,
      discountDescription: tlt68eRes.description,
      totalTimeMin: 40,
      legs: tlt68eTo68mLegs,
    );
    expect(FareCalculator.calculateOptionFare(tlt68eOpt, PassengerType.child), closeTo(7.4, 0.05));

    // Eastbound FIXED_LEG2_FARE: 68M ($11.5) -> 269D ($17.9) => +$5.3 ($16.8 adult, child $5.8 + $2.6 = $8.4)
    final tlt68mTo269dLegs = [
      kmbLeg(routeNo: '68M', dest: '荃灣站', from: '元朗(西)', to: '大欖隧道轉車站', fare: 11.5),
      kmbLeg(routeNo: '269D', dest: '瀝源', from: '大欖隧道轉車站', to: '沙田市中心', fare: 17.9),
    ];
    final tlt269dRes = FareCalculator.calculateAdultWithBbi(tlt68mTo269dLegs);
    expect(tlt269dRes.discountedFare, closeTo(16.8, 0.05));
    final tlt269dOpt = RouteOption(
      id: 'test-tlt-shatin',
      title: '九巴 68M → 九巴 269D',
      originalAdultFare: tlt269dRes.originalFare,
      discountedAdultFare: tlt269dRes.discountedFare,
      discountDescription: tlt269dRes.description,
      totalTimeMin: 40,
      legs: tlt68mTo269dLegs,
    );
    expect(FareCalculator.calculateOptionFare(tlt269dOpt, PassengerType.child), closeTo(8.4, 0.05));

    // Eastbound Pat Heung Feeder: 251A ($6.2) -> 968 ($26.8) via 八鄉路 -> 大欖隧道轉車站 => +$16.6 ($22.8)
    expect(
      FareCalculator.calculateAdultWithBbi([
        kmbLeg(routeNo: '251A', dest: '錦上路站', from: '八鄉路', to: '八鄉路總站', fare: 6.2),
        kmbLeg(routeNo: '968', dest: '銅鑼灣(天后)', from: '大欖隧道轉車站', to: '中環', fare: 26.8),
      ]).discountedFare,
      closeTo(22.8, 0.05),
    );
    // Westbound REBATE: 279X ($16.1) -> 68M ($11.5) => -$3.9 rebate => $12.2
    expect(
      FareCalculator.calculateAdultWithBbi([
        kmbLeg(routeNo: '279X', dest: '聯和墟', from: '青衣站', to: '大欖隧道轉車站', fare: 16.1),
        kmbLeg(routeNo: '68M', dest: '元朗(西)', from: '大欖隧道轉車站', to: '元朗廣場', fare: 11.5),
      ]).discountedFare,
      closeTo(12.2, 0.05),
    );
    // Westbound exception: 968 -> 978 is FREE (whereas 68M -> 279X is +$3.8)
    expect(
      FareCalculator.calculateAdultWithBbi([
        kmbLeg(routeNo: '968', dest: '元朗(西)', from: '中環', to: '大欖隧道轉車站', fare: 26.8),
        kmbLeg(routeNo: '978', dest: '粉嶺(華明)', from: '大欖隧道轉車站', to: '上水', fare: 26.8),
      ]).discountedFare,
      closeTo(26.8, 0.05),
    );
    expect(
      FareCalculator.calculateAdultWithBbi([
        kmbLeg(routeNo: '68M', dest: '元朗(西)', from: '荃灣站', to: '大欖隧道轉車站', fare: 11.5),
        kmbLeg(routeNo: '279X', dest: '聯和墟', from: '大欖隧道轉車站', to: '上水', fare: 16.1),
      ]).discountedFare,
      closeTo(15.3, 0.05),
    );

    // 13b. KMB_TUEN_MUN_ROAD (屯門公路轉車站)
    // Slash-group exclusion: 960 -> 960C gets NO discount
    expect(
      FareCalculator.calculateAdultWithBbi([
        kmbLeg(routeNo: '960', dest: '會展站', from: '建生', to: '屯門公路轉車站', fare: 24.0),
        kmbLeg(routeNo: '960C', dest: '銅鑼灣', from: '屯門公路轉車站', to: '灣仔', fare: 24.0),
      ]).discountedFare,
      closeTo(48.0, 0.05),
    );
    // Tuen Mun-bound exception: 66M ($9.6) -> 58M ($10.8) MUST pay +$0.7 ($10.3), whereas 58M -> 66M is FREE ($10.8)
    expect(
      FareCalculator.calculateAdultWithBbi([
        kmbLeg(routeNo: '66M', dest: '大興', from: '荃灣站', to: '屯門公路轉車站', fare: 9.6),
        kmbLeg(routeNo: '58M', dest: '良景邨', from: '屯門公路轉車站', to: '良景邨', fare: 10.8),
      ]).discountedFare,
      closeTo(10.3, 0.05),
    );
    expect(
      FareCalculator.calculateAdultWithBbi([
        kmbLeg(routeNo: '58M', dest: '良景邨', from: '葵芳站', to: '屯門公路轉車站', fare: 10.8),
        kmbLeg(routeNo: '66M', dest: '大興', from: '屯門公路轉車站', to: '大興', fare: 9.6),
      ]).discountedFare,
      closeTo(10.8, 0.05),
    );
    // KMB <-> LWB A33 at 屯門公路轉車站: -$6.0 (full Airport fare)
    expect(
      FareCalculator.calculateAdultWithBbi([
        kmbLeg(routeNo: '66M', dest: '荃灣站', from: '大興', to: '屯門公路轉車站', fare: 9.6),
        kmbLeg(
          routeNo: 'A33',
          dest: '機場',
          from: '屯門公路轉車站',
          to: '機場客運大樓',
          fare: 15.7,
          fullFare: 15.7,
          mode: TransportMode.lwb,
        ),
      ]).discountedFare,
      closeTo(19.3, 0.05),
    );

    // 13c. KMB_SHING_MUN_TUNNELS (城門隧道轉車站): Ma On Shan 40X $1.2 top-up (never wiped to $0!) + same-route override
    expect(
      FareCalculator.calculateAdultWithBbi([
        kmbLeg(routeNo: '48X', dest: '禾輋', from: '灣景花園', to: '城門隧道轉車站', fare: 9.3),
        kmbLeg(routeNo: '40X', dest: '烏溪沙站', from: '城門隧道轉車站', to: '馬鞍山市中心', fare: 1.2, fullFare: 10.4),
      ]).discountedFare,
      closeTo(10.5, 0.05),
    );
    expect(
      FareCalculator.calculateAdultWithBbi([
        kmbLeg(routeNo: '48X', dest: '禾輋', from: '灣景花園', to: '城門隧道轉車站', fare: 9.3),
        kmbLeg(routeNo: '40X', dest: '烏溪沙站', from: '城門隧道轉車站', to: '馬鞍山市中心', fare: 10.4),
      ]).discountedFare,
      closeTo(10.5, 0.05),
    );
    expect(
      FareCalculator.calculateAdultWithBbi([
        kmbLeg(routeNo: '48X', dest: '禾輋', from: '灣景花園', to: '城門隧道轉車站', fare: 9.3),
        kmbLeg(routeNo: '48X', dest: '禾輋', from: '城門隧道轉車站', to: '沙田市中心', fare: 9.3),
      ]).discountedFare,
      closeTo(9.3, 0.05),
    );

    // 13d. KMB_TSING_SHA_HIGHWAY (青沙公路轉車站): PAY_HIGHER_LEG + LWB A41 -$6.0 + 270B->900 section-fare guard
    expect(
      FareCalculator.calculateAdultWithBbi([
        kmbLeg(routeNo: '286X', dest: '深水埗', from: '顯徑', to: '青沙公路轉車站', fare: 8.3),
        kmbLeg(routeNo: '270B', dest: '奧運站', from: '青沙公路轉車站', to: '奧運站', fare: 16.5),
      ]).discountedFare,
      closeTo(16.5, 0.05),
    );
    expect(
      FareCalculator.calculateAdultWithBbi([
        kmbLeg(routeNo: '270B', dest: '奧運站', from: '上水', to: '青沙公路轉車站', fare: 16.9),
        kmbLeg(routeNo: '900', dest: '灣仔(會展)', from: '青沙公路轉車站', to: '灣仔', fare: 16.2, fullFare: 22.0),
      ]).discountedFare,
      greaterThanOrEqualTo(22.0),
    );
    expect(
      FareCalculator.calculateAdultWithBbi([
        kmbLeg(routeNo: '286X', dest: '深水埗', from: '顯徑', to: '青沙公路轉車站', fare: 8.3),
        kmbLeg(
          routeNo: 'A41',
          dest: '機場',
          from: '青沙公路轉車站',
          to: '機場客運大樓',
          fare: 23.4,
          fullFare: 23.4,
          mode: TransportMode.lwb,
        ),
      ]).discountedFare,
      closeTo(25.7, 0.05),
    );

    // 13e. KMB_TATES_CAIRN_TUNNEL (大老山隧道轉車站):
    // 893 excluded
    expect(
      FareCalculator.calculateAdultWithBbi([
        kmbLeg(routeNo: '893', dest: '康盛花園', from: '沙田馬場', to: '大老山隧道轉車站', fare: 18.0),
        kmbLeg(routeNo: '74X', dest: '觀塘碼頭', from: '大老山隧道轉車站', to: '觀塘市中心', fare: 11.1),
      ]).discountedFare,
      closeTo(29.1, 0.05),
    );
    // MIN_OF_HIGHER_LEG_OR_FIXED_DISCOUNT: when leg2 has cheaper section fare ($6.0 vs full $12.0),
    // min(max(6.0, 12.0), 6.0 + 6.0 - 4.2) = $7.8!
    expect(
      FareCalculator.calculateAdultWithBbi([
        kmbLeg(routeNo: '84M', dest: '樂富', from: '富安花園', to: '大老山隧道轉車站', fare: 6.0, fullFare: 7.7),
        kmbLeg(routeNo: '74X', dest: '觀塘碼頭', from: '大老山隧道轉車站', to: '鑽石山', fare: 6.0, fullFare: 12.0),
      ]).discountedFare,
      closeTo(7.8, 0.05),
    );
    // 89P excluded from $4.20 rule: PAY_HIGHER_LEG only -> max(6.0, 12.0) = $12.0!
    expect(
      FareCalculator.calculateAdultWithBbi([
        kmbLeg(routeNo: '89P', dest: '藍田站', from: '馬鞍山市中心', to: '大老山隧道轉車站', fare: 6.0, fullFare: 7.7),
        kmbLeg(routeNo: '74X', dest: '觀塘碼頭', from: '大老山隧道轉車站', to: '鑽石山', fare: 6.0, fullFare: 12.0),
      ]).discountedFare,
      closeTo(12.0, 0.05),
    );

    // 13f. Regression guards: pay-the-difference leg 2 must NEVER be completely deducted to $0
    // Tai Lam eastbound 269D ($18.5) -> 268C ($20.8) pays +$2.3 ($20.8 total, NOT $18.5!)
    expect(
      FareCalculator.calculateAdultWithBbi([
        kmbLeg(routeNo: '269D', dest: '瀝源', from: '天富', to: '大欖隧道轉車站', fare: 18.5),
        kmbLeg(routeNo: '268C', dest: '觀塘碼頭', from: '大欖隧道轉車站', to: '觀塘', fare: 20.8),
      ]).discountedFare,
      closeTo(20.8, 0.05),
    );
    // Tuen Mun Road Kowloon/HK-bound 961 ($24.0) -> 960B ($27.0) pays +$3.0 ($27.0 total, NOT $24.0!)
    expect(
      FareCalculator.calculateAdultWithBbi([
        kmbLeg(routeNo: '961', dest: '會展站', from: '山景', to: '屯門公路轉車站', fare: 24.0),
        kmbLeg(routeNo: '960B', dest: '鰂魚涌', from: '屯門公路轉車站', to: '太古', fare: 27.0),
      ]).discountedFare,
      closeTo(27.0, 0.05),
    );
    // Named 轉車站 guard: 74A -> 74D (廣福道轉車站 rule) must NOT misfire at 彩虹轉車站 and wipe $7.4 to $0!
    final r74a = db.routes.firstWhere((r) => r.mode == TransportMode.kmb && r.routeNo == '74A' && r.destZh.contains('啟業'));
    final r74d = db.routes.firstWhere((r) => r.mode == TransportMode.kmb && r.routeNo == '74D' && r.destZh.contains('觀塘'));
    expect(
      FareCalculator.calculateAdultWithBbi([
        RouteLeg(
          mode: TransportMode.kmb,
          routeIdx: r74a.idx,
          routeNo: '74A',
          routeDisplay: '九巴 74A',
          fromName: '沙田',
          toName: '彩虹轉車站 - 碧海樓',
          stopsCount: 6,
          durationMin: 18,
          adultFare: 7.8,
          fullAdultFare: 12.1,
          note: '',
        ),
        RouteLeg(
          mode: TransportMode.kmb,
          routeIdx: r74d.idx,
          routeNo: '74D',
          routeDisplay: '九巴 74D',
          fromName: '彩虹轉車站 - 碧海樓',
          toName: '觀塘',
          stopsCount: 6,
          durationMin: 15,
          adultFare: 7.4,
          fullAdultFare: 16.9,
          note: '',
        ),
      ]).discountedFare,
      closeTo(15.2, 0.05),
    );

    // 13g. V city -> 西沙灣: KMB 263 ($16.9) -> CTB 580 ($8.1) via 沙田站↔沙田市中心 (195m) MUST be found at $25.0!
    final vCity = searchHkLandmarks('V city').first;
    final r580ToSaiSha = db.routes.firstWhere(
      (r) => r.mode == TransportMode.ctb && r.routeNo == '580' && r.destZh.contains('西沙'),
    );
    final saiShaStop = db.stops[r580ToSaiSha.stopIndices.last];
    final saiShaPlace = db.getStopPlaceById(saiShaStop.stopId)!;
    final vCityToSaiSha = await RoutePlanner.planRoutes(
      vCity,
      saiShaPlace,
      searchRadiusMeters: 600,
      departureTimeHk: DateTime(2026, 11, 23, 10, 0),
      fetchLiveEta: false,
    );
    final r263To580 = vCityToSaiSha
        .where((r) => r.title.contains('263') && r.title.contains('580'))
        .toList();
    expect(r263To580, isNotEmpty, reason: 'V city -> 西沙 MUST discover KMB 263 -> CTB 580 via Sha Tin!');
    expect(r263To580.first.discountedAdultFare, closeTo(25.0, 0.05));

    // 13h. V city -> 葵芳: 60M -> 58M MUST pay $10.8 (at 屯門公路轉車站) or $15.4 (at 愉景新城), NEVER $9.6 (free leg 2)!
    final r60mOut = db.routes.firstWhere((r) => r.mode == TransportMode.kmb && r.routeNo == '60M' && r.destZh.contains('荃灣'));
    final r58mOut = db.routes.firstWhere((r) => r.mode == TransportMode.kmb && r.routeNo == '58M' && r.destZh.contains('葵芳'));
    expect(
      FareCalculator.calculateAdultWithBbi([
        RouteLeg(
          mode: TransportMode.kmb,
          routeIdx: r60mOut.idx,
          routeNo: '60M',
          routeDisplay: '九巴 60M',
          fromName: '屯門站總站',
          toName: '愉景新城',
          stopsCount: 8,
          durationMin: 22,
          adultFare: 9.6,
          fullAdultFare: 9.6,
          note: '',
        ),
        RouteLeg(
          mode: TransportMode.kmb,
          routeIdx: r58mOut.idx,
          routeNo: '58M',
          routeDisplay: '九巴 58M',
          fromName: '愉景新城',
          toName: '葵芳站',
          stopsCount: 4,
          durationMin: 10,
          adultFare: 5.8,
          fullAdultFare: 10.8,
          note: '',
        ),
      ]).discountedFare,
      closeTo(15.4, 0.05),
    );
    final kwaiFong = searchHkLandmarks('新都會廣場').first;
    final vCityToKf = await RoutePlanner.planRoutes(
      vCity,
      kwaiFong,
      searchRadiusMeters: 600,
      departureTimeHk: DateTime(2026, 11, 23, 10, 0),
      fetchLiveEta: false,
    );
    for (final opt in vCityToKf.where((r) => r.title.contains('60M') && r.title.contains('58M'))) {
      expect(opt.discountedAdultFare, closeTo(10.8, 0.05),
          reason: '60M -> 58M from V city must charge \$10.8 (+\$1.2 diff at 屯門公路轉車站), never free leg 2!');
    }

    // 13i. Similar-issue guards: cheap Tsuen Wan local section fare (< 75% full) MUST NOT
    // trigger FREE_LEG2 at Tai Lam (青山公路荃灣段) or Tuen Mun Road (荃景圍天橋)!
    expect(
      FareCalculator.calculateAdultWithBbi([
        kmbLeg(routeNo: '68M', dest: '荃灣站', from: '愉景新城', to: '荃灣眾安街', fare: 4.9, fullFare: 11.5),
        kmbLeg(routeNo: '69M', dest: '葵芳站', from: '荃灣眾安街', to: '葵芳站', fare: 5.8, fullFare: 12.5),
      ]).discountedFare,
      closeTo(10.7, 0.05),
    );
    expect(
      FareCalculator.calculateAdultWithBbi([
        kmbLeg(routeNo: '58M', dest: '良景邨', from: '荃灣眾安街', to: '荃景圍天橋', fare: 5.8, fullFare: 10.8),
        kmbLeg(routeNo: '66M', dest: '大興', from: '荃景圍天橋', to: '大興', fare: 9.6, fullFare: 9.6),
      ]).discountedFare,
      closeTo(15.4, 0.05),
    );

    // 13j. Circular-route routing & BBI: 大興商場 <-> 廣明苑 MUST find 258D <-> 296A ($20.4, -$4.2)
    // and 258D -> 296C MUST NOT get any BBI discount ($24.6).
    final taiHingShop = db.searchStops('大興商場').first;
    const kwongMing = TransitPlace(
      id: 'kwong-ming-test',
      nameZh: '廣明苑',
      nameEn: 'Kwong Ming Court',
      lat: 22.3112,
      lng: 114.2615,
      category: PlaceCategory.landmark,
      subtitle: '將軍澳',
    );
    final thToKm = await RoutePlanner.planRoutes(
      taiHingShop,
      kwongMing,
      searchRadiusMeters: 600,
      departureTimeHk: DateTime(2026, 11, 22, 12, 48),
      fetchLiveEta: false,
    );
    final r258dTo296a = thToKm.where((r) => r.title == '九巴 258D → 九巴 296A').toList();
    expect(r258dTo296a, isNotEmpty, reason: 'Circular route 296A must not be dropped when destination is near 尚德總站!');
    expect(r258dTo296a.first.discountedAdultFare, closeTo(20.4, 0.05));
    expect(r258dTo296a.first.discountDescription, contains('\$4.2'));
    for (final r296c in thToKm.where((r) => r.title == '九巴 258D → 九巴 296C')) {
      expect(r296c.discountDescription, isNull, reason: '258D -> 296C has NO BBI discount!');
      expect(r296c.discountedAdultFare, closeTo(24.6, 0.05));
    }
    final kmToTh = await RoutePlanner.planRoutes(
      kwongMing,
      taiHingShop,
      searchRadiusMeters: 600,
      departureTimeHk: DateTime(2026, 11, 22, 12, 48),
      fetchLiveEta: false,
    );
    final r296aTo258d = kmToTh.where((r) => r.title == '九巴 296A → 九巴 258D').toList();
    expect(r296aTo258d, isNotEmpty, reason: 'Reverse circular route 296A -> 258D must be found!');
    expect(r296aTo258d.first.discountedAdultFare, closeTo(20.4, 0.05));

    // 14. Hong Kong Bus Wiki (hkbus.fandom.com) BBI Integration + RouteDetailScreen Query
    expect(BbiRuleEngine.instance.totalLoadedWikiRules, greaterThan(15000));

    // 14a. Citybus Tseung Kwan O Tunnel (將軍澳隧道轉車站): 793 -> 798 payHigherLeg ($9.5 -> $11.3 => $11.3)
    expect(
      FareCalculator.calculateAdultWithBbi([
        kmbLeg(
          routeNo: '793',
          dest: '將軍澳工業邨',
          from: '旺角',
          to: '將軍澳隧道轉車站',
          fare: 9.5,
          mode: TransportMode.ctb,
        ),
        kmbLeg(
          routeNo: '798',
          dest: '調景嶺站',
          from: '將軍澳隧道轉車站',
          to: '調景嶺站',
          fare: 11.3,
          mode: TransportMode.ctb,
        ),
      ]).discountedFare,
      closeTo(11.3, 0.05),
    );
    // Must NOT trigger TKO Tunnel BBI at an unrelated stop
    expect(
      FareCalculator.calculateAdultWithBbi([
        kmbLeg(
          routeNo: '793',
          dest: '將軍澳工業邨',
          from: '旺角',
          to: '觀塘道',
          fare: 9.5,
          mode: TransportMode.ctb,
        ),
        kmbLeg(
          routeNo: '798',
          dest: '調景嶺站',
          from: '觀塘道',
          to: '調景嶺站',
          fare: 11.3,
          mode: TransportMode.ctb,
        ),
      ]).discountedFare,
      closeTo(20.8, 0.05),
    );

    // 14b. Cross-Harbour Tunnel (海底隧道巴士轉乘站): 104 -> 101 HK Island-bound (-$3.5)
    expect(
      FareCalculator.calculateAdultWithBbi([
        kmbLeg(
          routeNo: '104',
          dest: '堅尼地城',
          from: '白田',
          to: '海底隧道巴士轉乘站',
          fare: 12.1,
          mode: TransportMode.kmbCtb,
        ),
        kmbLeg(
          routeNo: '101',
          dest: '堅尼地城',
          from: '海底隧道巴士轉乘站',
          to: '灣仔',
          fare: 12.1,
          mode: TransportMode.kmbCtb,
        ),
      ]).discountedFare,
      closeTo(20.7, 0.05),
    );
    // Cross-Harbour Tunnel (海底隧道) rule MUST NOT misfire at 東區海底隧道巴士轉乘站!
    expect(
      FareCalculator.calculateAdultWithBbi([
        kmbLeg(
          routeNo: '104',
          dest: '堅尼地城',
          from: '白田',
          to: '東區海底隧道巴士轉乘站',
          fare: 12.1,
          mode: TransportMode.kmbCtb,
        ),
        kmbLeg(
          routeNo: '101',
          dest: '堅尼地城',
          from: '東區海底隧道巴士轉乘站',
          to: '灣仔',
          fare: 12.1,
          mode: TransportMode.kmbCtb,
        ),
      ]).discountedFare,
      closeTo(24.2, 0.05),
    );

    // 14c. Eastern Harbour Crossing (東區海底隧道轉車站): 601 -> 682 HK Island-bound (-$5.0)
    expect(
      FareCalculator.calculateAdultWithBbi([
        kmbLeg(
          routeNo: '601',
          dest: '金鐘',
          from: '寶達',
          to: '東區海底隧道巴士轉乘站',
          fare: 12.1,
          mode: TransportMode.kmbCtb,
        ),
        kmbLeg(
          routeNo: '682',
          dest: '柴灣',
          from: '東區海底隧道巴士轉乘站',
          to: '北角',
          fare: 23.6,
          mode: TransportMode.ctb,
        ),
      ]).discountedFare,
      closeTo(30.7, 0.05),
    );

    // 14d. Aberdeen Tunnel (香港仔隧道轉車站): 37A ($5.8) -> 770 ($16.7) Northbound => leg2 $10.9 ($16.7 total)
    expect(
      FareCalculator.calculateAdultWithBbi([
        kmbLeg(
          routeNo: '37A',
          dest: '中環',
          from: '置富花園',
          to: '香港仔隧道巴士轉乘站',
          fare: 5.8,
          mode: TransportMode.ctb,
        ),
        kmbLeg(
          routeNo: '770',
          dest: '灣仔',
          from: '香港仔隧道巴士轉乘站',
          to: '銅鑼灣',
          fare: 16.7,
          mode: TransportMode.ctb,
        ),
      ]).discountedFare,
      closeTo(16.7, 0.05),
    );

    // 14e. Queen Mary Hospital (瑪麗醫院): 7 ($6.5) -> 970 ($15.6) Northbound $9.1 vs Southbound $1.1
    expect(
      FareCalculator.calculateAdultWithBbi([
        kmbLeg(
          routeNo: '7',
          dest: '中環',
          from: '石排灣',
          to: '瑪麗醫院',
          fare: 6.5,
          mode: TransportMode.ctb,
        ),
        kmbLeg(
          routeNo: '970',
          dest: '蘇屋',
          from: '瑪麗醫院',
          to: '旺角',
          fare: 15.6,
          mode: TransportMode.ctb,
        ),
      ]).discountedFare,
      closeTo(15.6, 0.05),
    );
    expect(
      FareCalculator.calculateAdultWithBbi([
        kmbLeg(
          routeNo: '7',
          dest: '石排灣',
          from: '中環',
          to: '瑪麗醫院',
          fare: 6.5,
          mode: TransportMode.ctb,
        ),
        kmbLeg(
          routeNo: '970',
          dest: '數碼港',
          from: '瑪麗醫院',
          to: '數碼港',
          fare: 6.2,
          mode: TransportMode.ctb,
        ),
      ]).discountedFare,
      closeTo(7.6, 0.05),
    );

    // 14f. Citybus Corridors & Tate's Cairn Tunnel (50 -> 20 -$3.0, 962X -> 5B free, 78C -> 682 N free vs S $27.7)
    expect(
      FareCalculator.calculateAdultWithBbi([
        kmbLeg(
          routeNo: '50',
          dest: '尖沙咀九龍站',
          from: '屯門',
          to: '永星里',
          fare: 16.7,
          mode: TransportMode.ctb,
        ),
        kmbLeg(
          routeNo: '20',
          dest: '啟德沐安街',
          from: '油麻地消防局',
          to: '啟德',
          fare: 6.0,
          mode: TransportMode.ctb,
        ),
      ]).discountedFare,
      closeTo(19.7, 0.05),
    );
    expect(
      FareCalculator.calculateAdultWithBbi([
        kmbLeg(
          routeNo: '962X',
          dest: '銅鑼灣',
          from: '龍門居',
          to: '金鐘廊',
          fare: 23.8,
          mode: TransportMode.ctb,
        ),
        kmbLeg(
          routeNo: '5B',
          dest: '堅尼地城',
          from: '金鐘廊',
          to: '堅尼地城',
          fare: 4.5,
          mode: TransportMode.ctb,
        ),
      ]).discountedFare,
      closeTo(23.8, 0.05),
    );
    // 78C -> 682 Northbound (往沙田／北區／西沙方向) => FREE leg 2
    expect(
      FareCalculator.calculateAdultWithBbi([
        kmbLeg(
          routeNo: '78C',
          dest: '粉嶺皇后山',
          from: '啟德',
          to: '大老山隧道轉車站',
          fare: 15.6,
          mode: TransportMode.ctb,
        ),
        kmbLeg(
          routeNo: '682',
          dest: '烏溪沙站',
          from: '大老山隧道轉車站',
          to: '馬鞍山',
          fare: 11.5,
          mode: TransportMode.ctb,
        ),
      ]).discountedFare,
      closeTo(15.6, 0.05),
    );
    // 78C -> 682 Southbound (往港島／九龍／將軍澳方向) => combinedFareCap $27.7 (NOT free!)
    expect(
      FareCalculator.calculateAdultWithBbi([
        kmbLeg(
          routeNo: '78C',
          dest: '啟德',
          from: '粉嶺皇后山',
          to: '大老山隧道轉車站',
          fare: 15.6,
          mode: TransportMode.ctb,
        ),
        kmbLeg(
          routeNo: '682',
          dest: '柴灣',
          from: '大老山隧道轉車站',
          to: '柴灣',
          fare: 23.6,
          mode: TransportMode.ctb,
        ),
      ]).discountedFare,
      closeTo(27.7, 0.05),
    );

    // 14g. Cross-operator Octopus-only (CTB 792M -> MTR -$1.0, KMB 960 -> AMS GMB 4A -$1.0, KMB 960 -> TRAM free)
    final ctb792mMtr = [
      kmbLeg(
        routeNo: '792M',
        dest: '將軍澳站',
        from: '西貢',
        to: '將軍澳站',
        fare: 8.1,
        mode: TransportMode.ctb,
      ),
      RouteLeg(
        mode: TransportMode.mtr,
        routeNo: 'TKL',
        routeDisplay: '港鐵 將軍澳綫',
        fromName: '將軍澳站',
        toName: '北角站',
        stopsCount: 3,
        durationMin: 12,
        adultFare: 12.6,
        fullAdultFare: 12.6,
        note: '',
        mtrLine: 'TKL',
      ),
    ];
    expect(
      FareCalculator.calculateAdultWithBbi(ctb792mMtr, paymentMethod: PaymentMethod.octopus).discountedFare,
      closeTo(19.7, 0.05),
    );
    expect(
      FareCalculator.calculateAdultWithBbi(ctb792mMtr, paymentMethod: PaymentMethod.ePayment).discountedFare,
      closeTo(20.7, 0.05),
    );

    final kmb960Gmb4a = [
      kmbLeg(routeNo: '960', dest: '會展站', from: '建生', to: '中環', fare: 23.8),
      kmbLeg(routeNo: '4A', dest: '石排灣', from: '中環', to: '香港仔', fare: 10.6, mode: TransportMode.gmb),
    ];
    expect(
      FareCalculator.calculateAdultWithBbi(kmb960Gmb4a, paymentMethod: PaymentMethod.octopus).discountedFare,
      closeTo(33.4, 0.05),
    );
    expect(
      FareCalculator.calculateAdultWithBbi(kmb960Gmb4a, paymentMethod: PaymentMethod.ePayment).discountedFare,
      closeTo(34.4, 0.05),
    );

    final kmb960Tram = [
      kmbLeg(routeNo: '960', dest: '會展站', from: '建生', to: '中環', fare: 23.8),
      kmbLeg(routeNo: 'TRAM', dest: '銅鑼灣', from: '中環', to: '銅鑼灣', fare: 3.3, mode: TransportMode.ctb),
    ];
    expect(
      FareCalculator.calculateAdultWithBbi(kmb960Tram, paymentMethod: PaymentMethod.octopus).discountedFare,
      closeTo(23.8, 0.05),
    );
    expect(
      FareCalculator.calculateAdultWithBbi(kmb960Tram, paymentMethod: PaymentMethod.ePayment).discountedFare,
      closeTo(27.1, 0.05),
    );

    // 14h. RouteDetailScreen BBI query (可轉乘路線 · 第二程車資 · 轉車站) for KMB, CTB & Joint routes
    final r258d = db.routes.firstWhere((r) => r.mode == TransportMode.kmb && r.routeNo == '258D' && r.destZh.contains('藍田'));
    final bbi258d = BbiRuleEngine.instance.getInterchangeInfoForRoute(r258d);
    expect(bbi258d.any((it) => it.partnerRouteNo == '296A' && it.leg2FareLabel.contains('\$4.2') && it.interchangeLocation.contains('觀塘')), isTrue);
    expect(bbi258d.any((it) => it.partnerRouteNo == '296C'), isFalse);

    final r793 = db.routes.firstWhere((r) => r.mode == TransportMode.ctb && r.routeNo == '793');
    final bbi793 = BbiRuleEngine.instance.getInterchangeInfoForRoute(r793);
    expect(bbi793.any((it) => it.partnerRouteNo == '798' && it.interchangeLocation.contains('將軍澳隧道')), isTrue);

    final r962x = db.routes.firstWhere((r) => r.mode == TransportMode.ctb && r.routeNo == '962X' && r.destZh.contains('銅鑼灣'));
    final bbi962x = BbiRuleEngine.instance.getInterchangeInfoForRoute(r962x);
    expect(bbi962x.any((it) => it.partnerRouteNo == '5B' && it.leg2FareLabel.contains('免費')), isTrue);

    final r104 = db.routes.firstWhere((r) => r.routeNo == '104' && r.destZh.contains('堅尼地城'));
    final bbi104 = BbiRuleEngine.instance.getInterchangeInfoForRoute(r104);
    expect(bbi104.any((it) => it.partnerRouteNo == '101' && it.interchangeLocation.contains('海底隧道')), isTrue);

    // 15. Cross-line MTR Routing (ALL 10 lines), MTR-only filter, AEL domestic guard, & Chinese 站 search
    final mtrDep = DateTime(2026, 11, 23, 14, 0);
    final tumMtr = db.getStopPlaceById('TUM')!;
    for (final destCode in ['MOK', 'CEN', 'TST', 'CAB', 'KWT', 'SHT', 'TKO', 'TSW', 'SOH', 'TUC']) {
      final dst = db.getStopPlaceById(destCode)!;
      final opts = await RoutePlanner.planRoutes(
        tumMtr,
        dst,
        searchRadiusMeters: 600,
        departureTimeHk: mtrDep,
        fetchLiveEta: false,
      );
      final pureMtr = opts
          .where((o) =>
              o.legs.any((l) => l.mode == TransportMode.mtr) &&
              o.legs.every((l) => l.mode == TransportMode.mtr || l.mode == TransportMode.walk))
          .toList();
      expect(
        pureMtr,
        isNotEmpty,
        reason: 'Pure MTR route MUST be returned for TUM -> $destCode (${dst.nameZh})!',
      );
      // Verify exact leg-sum duration invariant on every cross-line MTR option
      for (final m in pureMtr) {
        final sumDur = m.legs.fold<int>(0, (s, l) => s + l.durationMin);
        expect(m.totalTimeMin, equals(sumDur));
      }
    }

    // MTR-only filter (enabledModes: {TransportMode.mtr}) from 屯門站 -> 銅鑼灣站 & 香港站 -> 銅鑼灣站
    final tumToCabMtrOnly = await RoutePlanner.planRoutes(
      tumMtr,
      db.getStopPlaceById('CAB')!,
      searchRadiusMeters: 400,
      departureTimeHk: mtrDep,
      enabledModes: {TransportMode.mtr},
      fetchLiveEta: false,
    );
    expect(tumToCabMtrOnly, isNotEmpty);
    expect(
      tumToCabMtrOnly.every((o) =>
          o.legs.every((l) => l.mode == TransportMode.mtr || l.mode == TransportMode.walk)),
      isTrue,
    );

    final hokToCab = await RoutePlanner.planRoutes(
      db.getStopPlaceById('HOK')!,
      db.getStopPlaceById('CAB')!,
      searchRadiusMeters: 400,
      departureTimeHk: mtrDep,
      enabledModes: {TransportMode.mtr},
      fetchLiveEta: false,
    );
    expect(hokToCab, isNotEmpty, reason: 'HOK -> CAB via Hong Kong/Central tunnel + ISL must work!');

    // Domestic TUC -> HOK must stay on Tung Chung Line (TCL) and NEVER hijack Airport Express (AEL)
    final tucToHok = await RoutePlanner.planRoutes(
      db.getStopPlaceById('TUC')!,
      db.getStopPlaceById('HOK')!,
      searchRadiusMeters: 400,
      departureTimeHk: mtrDep,
      enabledModes: {TransportMode.mtr},
      fetchLiveEta: false,
    );
    expect(tucToHok, isNotEmpty);
    expect(tucToHok.first.legs.any((l) => l.mtrLine == 'AEL'), isFalse);
    expect(tucToHok.first.legs.any((l) => l.mtrLine == 'TCL'), isTrue);

    // Chinese "站" search MUST put MTR station #1 (e.g. 銅鑼灣站, 中環站, 旺角站, 屯門站, 觀塘站, 沙田站)
    for (final (q, code) in [
      ('銅鑼灣站', 'stop-CAB'),
      ('中環站', 'stop-CEN'),
      ('旺角站', 'stop-MOK'),
      ('屯門站', 'stop-TUM'),
      ('觀塘站', 'stop-KWT'),
      ('沙田站', 'stop-SHT'),
    ]) {
      final hits = db.searchStops(q, limit: 5);
      expect(hits, isNotEmpty, reason: 'Search "$q" must not be empty!');
      expect(hits.first.id, equals(code), reason: 'Search "$q" must rank MTR station $code #1!');
    }
  });
}
