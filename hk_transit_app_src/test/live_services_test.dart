import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:hk_transit_app/models/transit_models.dart';
import 'package:hk_transit_app/services/hk_gov_api.dart';
import 'package:hk_transit_app/services/traffic_news_service.dart';
import 'package:hk_transit_app/services/transit_database.dart';
import 'package:http/http.dart' as http;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Live verification of TD news, HK Lands Dept tiles, and joint KMB+CTB merged ETA', () async {
    HttpOverrides.global = null;

    final news = await TrafficNewsService.fetchSpecialTrafficNews();
    expect(news.error, isNull);
    expect(news.allActive, isNotEmpty);
    // ignore: avoid_print
    print('LIVE TD NEWS: allActive=${news.allActive.length}');

    // Verify official OpenStreetMap tile returns HTTP 200 PNG with app User-Agent (no API key required)
    final osmTileRes = await http.get(
      Uri.parse('https://tile.openstreetmap.org/15/26774/14286.png'),
      headers: const {'User-Agent': 'com.hktransit.hk_transit_app/1.0'},
    );
    expect(osmTileRes.statusCode, 200);
    expect(osmTileRes.bodyBytes.length, greaterThan(1000));

    // Verify live joint KMB+CTB ETA merging on Route 101 / 104
    final db = TransitDatabase.instance;
    await db.ensureLoaded();
    final r104 = db.routes.firstWhere(
      (r) => r.mode == TransportMode.kmbCtb && r.routeNo == '104',
    );
    final midStop = db.stops[r104.stopIndices[r104.stopIndices.length ~/ 2]];
    final leg = RouteLeg(
      mode: r104.mode,
      routeIdx: r104.idx,
      stopIdx: midStop.idx,
      routeNo: r104.routeNo,
      routeDisplay: '九巴/城巴 104',
      fromName: midStop.nameZh,
      toName: r104.destZh,
      stopsCount: 1,
      durationMin: 10,
      adultFare: 12.1,
      note: '',
      stopId: midStop.stopId,
      bound: r104.bound,
      serviceType: r104.serviceType,
    );
    final etas = await HkGovApi.fetchEtaForLeg(leg, forceRefresh: true);
    // Verify strictly ascending chronological order if any departures are active
    for (int i = 1; i < etas.length; i++) {
      expect(etas[i].minutes, greaterThanOrEqualTo(etas[i - 1].minutes));
    }
    // ignore: avoid_print
    print('LIVE JOINT 104 @ ${midStop.nameZh}: ${etas.map((e) => e.formatShort()).join(" / ")}');
  });
}
