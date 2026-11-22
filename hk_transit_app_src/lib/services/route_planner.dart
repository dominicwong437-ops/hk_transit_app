import 'dart:collection';
import 'dart:math';
import '../data/mtr_guide_data.dart';
import '../data/red_van_data.dart';
import '../models/transit_models.dart';
import 'app_prefs.dart';
import 'bbi_rule_engine.dart';
import 'fare_calculator.dart';
import 'hk_gov_api.dart';
import 'transit_database.dart';

class _MtrEdge {
  final int toIdx;
  final String line;
  final String bound;
  final int costMin;
  final bool isWalkTransfer;

  const _MtrEdge({
    required this.toIdx,
    required this.line,
    required this.bound,
    required this.costMin,
    this.isWalkTransfer = false,
  });
}

class _MtrPathResult {
  final List<RouteLeg> legs;
  final int totalRideMin;
  final MtrFareTuple? fareTuple;

  const _MtrPathResult({
    required this.legs,
    required this.totalRideMin,
    required this.fareTuple,
  });
}

class RoutePlanner {
  static Map<int, List<_MtrEdge>>? _mtrGraph;

  /// Realistic Hong Kong walking minutes (crowded sidewalks + crossings + detour)
  static int _quickWalkMinutes(double straightMeters) {
    final streetM = straightMeters * 1.28;
    return max(1, (streetM / 55.0 + (streetM >= 120 ? 1.0 : 0.4)).ceil());
  }

  static int _segmentRideMinutes(
    TransitDatabase db,
    DbRoute r,
    int fromPos,
    int toPos,
  ) {
    final totalSegs = max(1, r.stopIndices.length - 1);
    final segs = max(1, toPos - fromPos);

    double totalPathM = 0.0;
    double segPathM = 0.0;
    double highwayDistKm = 0.0;
    double urbanDistKm = 0.0;

    for (int k = 0; k < totalSegs; k++) {
      final a = db.stops[r.stopIndices[k]];
      final b = db.stops[r.stopIndices[k + 1]];
      final hopM = TransitDatabase.distanceMeters(a.lat, a.lng, b.lat, b.lng);
      totalPathM += hopM;
      if (k >= fromPos && k < toPos) {
        segPathM += hopM;
        if (hopM >= 1800.0) {
          highwayDistKm += hopM / 1000.0;
        } else {
          urbanDistKm += hopM / 1000.0;
        }
      }
    }

    final distRatio = totalPathM > 100.0 ? (segPathM / totalPathM) : (segs / totalSegs);
    final stopRatio = segs / totalSegs;
    final weightedRatio = 0.65 * distRatio + 0.35 * stopRatio;
    final jtEst = r.jtMin > 0 ? (r.jtMin * weightedRatio) : 0.0;

    final urbanKmh = r.mode == TransportMode.gmb
        ? 25.0
        : (r.routeNo.startsWith('A') || r.routeNo.startsWith('9') ? 28.0 : 24.0);
    final distEst = (highwayDistKm / 55.0 + urbanDistKm / urbanKmh) * 60.0 + segs * 0.35;

    final blended = jtEst > 0 ? ((jtEst + distEst) / 2.0).round() : distEst.round();
    final upper = r.jtMin > 0 ? max(3, r.jtMin) : 120;
    return blended.clamp(3, upper);
  }

  static RouteLeg _makeRealisticWalkLeg({
    required String fromName,
    required String toName,
    required double fromLat,
    required double fromLng,
    required double toLat,
    required double toLng,
    double? overrideStraightMeters,
    String? mtrStationCode,
    String? prefix,
  }) {
    final est = MtrGuideData.estimateHkWalk(
      fromLat: fromLat,
      fromLng: fromLng,
      toLat: toLat,
      toLng: toLng,
      overrideStraightMeters: overrideStraightMeters,
      mtrStationCode: mtrStationCode,
    );
    final note = prefix != null && prefix.isNotEmpty
        ? '$prefix · ${est.detailNote}'
        : est.detailNote;
    return RouteLeg(
      mode: TransportMode.walk,
      routeNo: '步行',
      routeDisplay: '步行',
      fromName: fromName,
      toName: toName,
      stopsCount: 0,
      durationMin: est.minutes,
      adultFare: 0,
      note: note,
    );
  }

  /// Find MTR stations within [maxRadiusM] using nearest actual exit coordinates
  static List<(int stopIdx, double exitDistM, MtrExitInfo? exit)> _findNearbyMtrByExit(
    TransitDatabase db,
    double lat,
    double lng,
    double maxRadiusM,
  ) {
    final rough = db.findNearbyStops(lat, lng, maxRadiusM + 220);
    final out = <(int, double, MtrExitInfo?)>[];
    for (final entry in rough) {
      final s = db.stops[entry.$1];
      if (!s.isMtr) continue;
      final nearest = MtrGuideData.nearestExitTo(s.stopId, lat, lng);
      final actualDist = nearest != null ? min(entry.$2, nearest.$2) : entry.$2;
      if (actualDist <= maxRadiusM) {
        out.add((entry.$1, actualDist, nearest?.$1));
      }
    }
    out.sort((a, b) => a.$2.compareTo(b.$2));
    return out;
  }

  static double _mtrLineSpeedKmh(String line) {
    switch (line) {
      case 'AEL':
        return 85.0;
      case 'TCL':
        return 72.0;
      case 'TML':
        return 64.0;
      case 'EAL':
        return 62.0;
      case 'DRL':
        return 55.0;
      case 'SIL':
        return 52.0;
      case 'TKL':
        return 50.0;
      default:
        return 42.0; // TWL, KTL, ISL urban lines
    }
  }

  static Map<int, List<_MtrEdge>> _getMtrGraph(TransitDatabase db) {
    if (_mtrGraph != null) return _mtrGraph!;
    final g = <int, List<_MtrEdge>>{};

    for (final r in db.routes) {
      if (r.mode != TransportMode.mtr) continue;
      final speedKmh = _mtrLineSpeedKmh(r.routeNo);
      for (int i = 0; i < r.stopIndices.length - 1; i++) {
        final u = r.stopIndices[i];
        final v = r.stopIndices[i + 1];
        final su = db.stops[u];
        final sv = db.stops[v];
        final distKm =
            TransitDatabase.distanceMeters(su.lat, su.lng, sv.lat, sv.lng) / 1000.0;
        final segMin = max(2, (distKm / speedKmh * 60.0 + 0.65).round());
        (g[u] ??= []).add(_MtrEdge(
          toIdx: v,
          line: r.routeNo,
          bound: r.bound,
          costMin: segMin,
        ));
      }
    }

    void addPaidWalk(String aCode, String bCode, int mins) {
      final a = db.stopIdToIdx[aCode];
      final b = db.stopIdToIdx[bCode];
      if (a != null && b != null) {
        (g[a] ??= []).add(_MtrEdge(
          toIdx: b,
          line: 'WALK',
          bound: '',
          costMin: mins,
          isWalkTransfer: true,
        ));
        (g[b] ??= []).add(_MtrEdge(
          toIdx: a,
          line: 'WALK',
          bound: '',
          costMin: mins,
          isWalkTransfer: true,
        ));
      }
    }

    // Realistic underground interchange tunnels (ONLY usable as part of an actual MTR ride!)
    addPaidWalk('CEN', 'HOK', 6);
    addPaidWalk('TST', 'ETS', 8);

    _mtrGraph = g;
    return g;
  }

  static _MtrPathResult? _findMtrPath(
    TransitDatabase db,
    int startStopIdx,
    int endStopIdx,
  ) {
    if (startStopIdx == endStopIdx) return null;
    final graph = _getMtrGraph(db);
    if (!graph.containsKey(startStopIdx) || !graph.containsKey(endStopIdx)) {
      return null;
    }

    final startCode = db.stops[startStopIdx].stopId;
    final endCode = db.stops[endStopIdx].stopId;
    final allowAel = startCode == 'AIR' ||
        startCode == 'AWE' ||
        endCode == 'AIR' ||
        endCode == 'AWE';

    final bestCost = <String, int>{};
    final prevState = <String, (String? prevKey, int fromIdx, _MtrEdge edge)>{};
    final queue = Queue<(int cost, int stopIdx, String line)>();

    const startKey = 'START';
    queue.add((0, startStopIdx, ''));
    bestCost['$startStopIdx|'] = 0;

    String? goalKey;
    int goalBest = 1 << 30;

    while (queue.isNotEmpty) {
      final cur = queue.removeFirst();
      final cost = cur.$1;
      final u = cur.$2;
      final curLine = cur.$3;
      final curKey = '$u|$curLine';
      if (cost > (bestCost[curKey] ?? (1 << 30))) continue;
      if (cost >= goalBest) continue;

      if (u == endStopIdx) {
        goalBest = cost;
        goalKey = curKey;
        continue;
      }

      final stationCode = db.stops[u].stopId;
      for (final edge in (graph[u] ?? const <_MtrEdge>[])) {
        // Domestic MTR journeys never board the separate-fare Airport Express (AEL)
        if (edge.line == 'AEL' && !allowAel) continue;
        // Avoid redundant back-to-back tunnel walk edges
        if (edge.isWalkTransfer && curLine == 'WALK') continue;

        final nextLine = edge.isWalkTransfer ? 'WALK' : edge.line;
        int transferPenalty = 0;
        if (curLine == 'WALK' && !edge.isWalkTransfer) {
          // Boarding wait for next train after walking through interchange tunnel
          transferPenalty = 3;
        } else if (curLine.isNotEmpty &&
            curLine != 'WALK' &&
            !edge.isWalkTransfer &&
            curLine != edge.line) {
          // Walk time between platforms + realistic ~3 min train wait penalty
          transferPenalty =
              MtrGuideData.lookupInterchange(stationCode, curLine, edge.line)
                      .walkMinutes +
                  3;
        }
        final nextCost = cost + edge.costMin + transferPenalty;
        final nextKey = '${edge.toIdx}|$nextLine';

        if (nextCost < (bestCost[nextKey] ?? (1 << 30)) && nextCost < goalBest) {
          bestCost[nextKey] = nextCost;
          prevState[nextKey] =
              (curKey == '$startStopIdx|' ? startKey : curKey, u, edge);
          queue.add((nextCost, edge.toIdx, nextLine));
        }
      }
    }

    if (goalKey == null) return null;

    final edges = <(int fromIdx, _MtrEdge edge)>[];
    String? cursor = goalKey;
    while (cursor != null && cursor != startKey) {
      final rec = prevState[cursor];
      if (rec == null) break;
      edges.add((rec.$2, rec.$3));
      cursor = rec.$1;
    }
    final ordered = edges.reversed.toList();
    if (ordered.isEmpty) return null;

    // Group edges into continuous line segments or tunnel walks
    final rawSegments = <({
      bool isWalk,
      int fromIdx,
      int toIdx,
      String line,
      String bound,
      int stopsCnt,
      int durMin,
    })>[];

    int i = 0;
    while (i < ordered.length) {
      final first = ordered[i];
      if (first.$2.isWalkTransfer) {
        rawSegments.add((
          isWalk: true,
          fromIdx: first.$1,
          toIdx: first.$2.toIdx,
          line: 'WALK',
          bound: '',
          stopsCnt: 0,
          durMin: first.$2.costMin,
        ));
        i++;
        continue;
      }

      final line = first.$2.line;
      final bound = first.$2.bound;
      final legStartIdx = first.$1;
      int legEndIdx = first.$2.toIdx;
      int stopsCnt = 1;
      int dur = first.$2.costMin;
      int j = i + 1;
      while (j < ordered.length &&
          !ordered[j].$2.isWalkTransfer &&
          ordered[j].$2.line == line) {
        legEndIdx = ordered[j].$2.toIdx;
        stopsCnt++;
        dur += ordered[j].$2.costMin;
        j++;
      }
      rawSegments.add((
        isWalk: false,
        fromIdx: legStartIdx,
        toIdx: legEndIdx,
        line: line,
        bound: bound,
        stopsCnt: stopsCnt,
        durMin: max(3, dur),
      ));
      i = j;
    }

    // CRITICAL VALIDATION:
    // Never return an MTR path that has NO actual MTR train ride (e.g. HOK <-> CEN
    // or TST <-> ETS walk-only!), while ALLOWING genuine train journeys that begin/end
    // via an interchange tunnel (e.g. TUM -> TCL -> HOK-CEN -> CEN, or HOK-CEN -> ISL -> CAB).
    if (rawSegments.every((s) => s.isWalk)) return null;

    final legs = <RouteLeg>[];
    final exactFare = db.mtrFares['$startCode|$endCode'];
    final hasAel = ordered.any((e) => e.$2.line == 'AEL');

    for (int sIdx = 0; sIdx < rawSegments.length; sIdx++) {
      final seg = rawSegments[sIdx];
      final fromS = db.stops[seg.fromIdx];
      final toS = db.stops[seg.toIdx];

      if (seg.isWalk) {
        legs.add(RouteLeg(
          mode: TransportMode.walk,
          routeNo: '站內轉線',
          routeDisplay: '站內長隧道',
          fromName: '${fromS.nameZh}站',
          toName: '${toS.nameZh}站',
          stopsCount: 0,
          durationMin: seg.durMin,
          adultFare: 0.0,
          note: '港鐵站內長行人隧道轉乘（步行約 ${seg.durMin} 分鐘，不另收費）',
        ));
        continue;
      }

      final lineZh = TransitDatabase.mtrLineNames[seg.line] ?? seg.line;
      double legAdultFare = 0.0;
      MtrFareTuple? legTuple;
      if (legs.where((l) => l.mode == TransportMode.mtr).isEmpty) {
        if (exactFare != null) {
          legAdultFare = exactFare.adult;
          legTuple = exactFare;
        } else {
          legAdultFare = hasAel
              ? 73.0
              : double.parse(
                  (4.9 + seg.stopsCnt * 1.1).clamp(4.9, 25.0).toStringAsFixed(1),
                );
        }
      }

      legs.add(RouteLeg(
        mode: TransportMode.mtr,
        routeNo: seg.line,
        routeDisplay: lineZh,
        fromName: '${fromS.nameZh}站',
        toName: '${toS.nameZh}站',
        stopsCount: seg.stopsCnt,
        durationMin: seg.durMin,
        adultFare: legAdultFare,
        mtrLine: seg.line,
        mtrFromSta: fromS.stopId,
        mtrToSta: toS.stopId,
        bound: seg.bound,
        exactMtrFare: legTuple,
        note: '$lineZh（共 ${seg.stopsCnt} 個站）',
      ));

      // Always add an explicit in-station transfer leg so leg durations ALWAYS equal totalTimeMin!
      final hasNextSeg = sIdx + 1 < rawSegments.length;
      if (hasNextSeg && !rawSegments[sIdx + 1].isWalk) {
        final nextLine = rawSegments[sIdx + 1].line;
        final guide =
            MtrGuideData.lookupInterchange(toS.stopId, seg.line, nextLine);
        legs.add(RouteLeg(
          mode: TransportMode.walk,
          routeNo: '站內轉線',
          routeDisplay: '站內轉線',
          fromName: '${toS.nameZh}站（$lineZh）',
          toName:
              '${toS.nameZh}站（${TransitDatabase.mtrLineNames[nextLine] ?? nextLine}）',
          stopsCount: 0,
          durationMin: guide.walkMinutes,
          adultFare: 0.0,
          note: guide.isCrossPlatform
              ? '同層對面月台／站內轉乘（約 ${guide.walkMinutes} 分鐘）'
              : '港鐵站內轉乘步行約 ${guide.walkMinutes} 分鐘',
        ));
      }
    }

    final totalRide = legs.fold<int>(0, (s, l) => s + l.durationMin);

    return _MtrPathResult(
      legs: legs,
      totalRideMin: totalRide,
      fareTuple: exactFare,
    );
  }

  static Future<List<RouteOption>> planRoutes(
    TransitPlace origin,
    TransitPlace dest, {
    double searchRadiusMeters = 400,
    DateTime? departureTimeHk,
    PaymentMethod paymentMethod = PaymentMethod.octopus,
    Set<TransportMode>? enabledModes,
    bool includeRedVan = true,
    bool fetchLiveEta = true,
    bool forceRefreshEta = false,
  }) async {
    final db = TransitDatabase.instance;
    await db.ensureLoaded();

    final depTime = departureTimeHk ?? TransitDatabase.nowHongKong();
    final isNowQuery =
        TransitDatabase.nowHongKong().difference(depTime).inMinutes.abs() <= 20;

    final straightDist =
        TransitDatabase.distanceMeters(origin.lat, origin.lng, dest.lat, dest.lng);
    if (straightDist < 80) {
      return [];
    }

    // Walking search radius supported up to 1 km (1000m)
    final radius = searchRadiusMeters.clamp(150.0, 1000.0);
    final isMtrOnly = enabledModes != null &&
        enabledModes.length == 1 &&
        enabledModes.contains(TransportMode.mtr);
    final mtrRadius = isMtrOnly ? max(radius, 800.0) : radius;
    final origNearby = db.findNearbyStops(origin.lat, origin.lng, radius);
    final destNearby = db.findNearbyStops(dest.lat, dest.lng, radius);

    final origDistMap = <int, double>{for (final e in origNearby) e.$1: e.$2};
    final destDistMap = <int, double>{for (final e in destNearby) e.$1: e.$2};
    if (origin.dbStopIdx != null) origDistMap[origin.dbStopIdx!] = 0.0;
    if (dest.dbStopIdx != null) destDistMap[dest.dbStopIdx!] = 0.0;

    final candidates = <RouteOption>[];
    final seenSignatures = <String, RouteOption>{};

    void addCandidate(String sig, RouteOption opt) {
      final existing = seenSignatures[sig];
      if (existing == null) {
        seenSignatures[sig] = opt;
        return;
      }
      final newScore = opt.totalTimeMin + opt.discountedAdultFare * 1.25;
      final oldScore = existing.totalTimeMin + existing.discountedAdultFare * 1.25;
      if (newScore < oldScore - 0.05 ||
          ((newScore - oldScore).abs() <= 0.05 &&
              opt.discountedAdultFare < existing.discountedAdultFare)) {
        seenSignatures[sig] = opt;
      }
    }

    // 0. DIRECT PUBLIC-STREET WALKING OPTION when destination is within 1 km
    // (e.g. IFC -> Central Station is ~410m via public footbridge/streets, NOT paid MTR tunnel!)
    if (straightDist <= 1000) {
      final walkLeg = _makeRealisticWalkLeg(
        fromName: origin.nameZh,
        toName: dest.nameZh,
        fromLat: origin.lat,
        fromLng: origin.lng,
        toLat: dest.lat,
        toLng: dest.lng,
        overrideStraightMeters: straightDist,
        prefix: '經公眾街道／行人天橋直達',
      );
      addCandidate(
        'WALK_DIRECT',
        RouteOption(
          id: 'walk-direct',
          title: '直接步行前往（免費）',
          legs: [walkLeg],
          totalTimeMin: walkLeg.durationMin,
          originalAdultFare: 0.0,
          discountedAdultFare: 0.0,
        ),
      );
    }

    final depMin = depTime.hour * 60 + depTime.minute;
    final mtrOperating = depMin >= 345 || depMin <= 65;

    // A. MTR ROUTING (requires at least 1 actual MTR train ride; never paid-area walk only!)
    final origMtrs = mtrOperating
        ? _findNearbyMtrByExit(db, origin.lat, origin.lng, mtrRadius).take(3).toList()
        : <(int, double, MtrExitInfo?)>[];
    final destMtrs = mtrOperating
        ? _findNearbyMtrByExit(db, dest.lat, dest.lng, mtrRadius).take(3).toList()
        : <(int, double, MtrExitInfo?)>[];

    if (mtrOperating && origin.dbStopIdx != null && db.stops[origin.dbStopIdx!].isMtr) {
      if (!origMtrs.any((e) => e.$1 == origin.dbStopIdx!)) {
        origMtrs.insert(0, (origin.dbStopIdx!, 0.0, null));
      }
    }
    if (mtrOperating && dest.dbStopIdx != null && db.stops[dest.dbStopIdx!].isMtr) {
      if (!destMtrs.any((e) => e.$1 == dest.dbStopIdx!)) {
        destMtrs.insert(0, (dest.dbStopIdx!, 0.0, null));
      }
    }

    for (final om in origMtrs) {
      for (final dm in destMtrs) {
        if (om.$1 == dm.$1) continue;
        // Skip trivial MTR trip if total walk to/from stations exceeds direct walk
        if (straightDist < 900 && (om.$2 + dm.$2) >= straightDist * 0.95) {
          continue;
        }
        final mtrPath = _findMtrPath(db, om.$1, dm.$1);
        if (mtrPath == null) continue;

        final origMtrStop = db.stops[om.$1];
        final destMtrStop = db.stops[dm.$1];
        final legs = <RouteLeg>[];
        if (om.$2 > 45) {
          final exitLabel = om.$3 != null ? '（${om.$3!.code} 出口）' : '';
          legs.add(_makeRealisticWalkLeg(
            fromName: origin.nameZh,
            toName: '${origMtrStop.nameZh}站$exitLabel',
            fromLat: origin.lat,
            fromLng: origin.lng,
            toLat: om.$3?.lat ?? origMtrStop.lat,
            toLng: om.$3?.lng ?? origMtrStop.lng,
            overrideStraightMeters: om.$2,
            mtrStationCode: origMtrStop.stopId,
            prefix: '往港鐵${origMtrStop.nameZh}站$exitLabel',
          ));
        }
        legs.addAll(mtrPath.legs);
        if (dm.$2 > 45) {
          final exitLabel = dm.$3 != null ? '（${dm.$3!.code} 出口）' : '';
          legs.add(_makeRealisticWalkLeg(
            fromName: '${destMtrStop.nameZh}站$exitLabel',
            toName: dest.nameZh,
            fromLat: dm.$3?.lat ?? destMtrStop.lat,
            fromLng: dm.$3?.lng ?? destMtrStop.lng,
            toLat: dest.lat,
            toLng: dest.lng,
            overrideStraightMeters: dm.$2,
            mtrStationCode: destMtrStop.stopId,
            prefix: '出站步行往目的地',
          ));
        }

        final bbi = FareCalculator.calculateAdultWithBbi(
          legs,
          paymentMethod: paymentMethod,
        );
        // Exact sum of all leg durations — zero hidden mystery minutes!
        final totalMin = legs.fold<int>(0, (s, l) => s + l.durationMin);
        final lineSeq = mtrPath.legs
            .where((l) => l.mode == TransportMode.mtr)
            .map((l) => l.routeDisplay)
            .join(' → ');
        if (lineSeq.isEmpty) continue;

        addCandidate(
          'MTR|$lineSeq',
          RouteOption(
            id: 'mtr-${om.$1}-${dm.$1}',
            title: '港鐵 $lineSeq',
            legs: legs,
            totalTimeMin: totalMin,
            originalAdultFare: bbi.originalFare,
            discountedAdultFare: bbi.discountedFare,
            discountDescription: bbi.description,
          ),
        );
      }
    }

    // Filter to ONLY routes operating at depTime
    final origRouteIndices = <int>{};
    for (final sIdx in origDistMap.keys) {
      for (final rIdx in db.stopToRoutes[sIdx]) {
        final r = db.routes[rIdx];
        if (r.mode != TransportMode.mtr && db.isRouteOperating(r, depTime)) {
          origRouteIndices.add(rIdx);
        }
      }
    }
    final destRouteIndices = <int>{};
    for (final sIdx in destDistMap.keys) {
      for (final rIdx in db.stopToRoutes[sIdx]) {
        final r = db.routes[rIdx];
        if (r.mode != TransportMode.mtr && db.isRouteOperating(r, depTime)) {
          destRouteIndices.add(rIdx);
        }
      }
    }

    // B. DIRECT OPERATING BUS / GMB ROUTES
    final directRouteIndices = origRouteIndices.intersection(destRouteIndices);
    for (final rIdx in directRouteIndices) {
      final r = db.routes[rIdx];

      int bestI = -1;
      int bestJ = -1;
      int bestScore = 1 << 30;

      for (int i = 0; i < r.stopIndices.length; i++) {
        final sIdx = r.stopIndices[i];
        if (db.stops[sIdx].nameZh.contains('落客站')) continue;
        final dOrig = origDistMap[sIdx];
        if (dOrig == null) continue;
        for (int j = i + 1; j < r.stopIndices.length; j++) {
          final dDest = destDistMap[r.stopIndices[j]];
          if (dDest == null) continue;
          final ride = _segmentRideMinutes(db, r, i, j);
          final score = _quickWalkMinutes(dOrig) + ride + _quickWalkMinutes(dDest);
          if (score < bestScore) {
            bestScore = score;
            bestI = i;
            bestJ = j;
          }
        }
      }

      if (bestI == -1 || bestJ == -1) continue;

      final sFrom = db.stops[r.stopIndices[bestI]];
      final sTo = db.stops[r.stopIndices[bestJ]];
      final dOrig = origDistMap[sFrom.idx]!;
      final dDest = destDistMap[sTo.idx]!;

      // Skip absurd bus rides where walking to/from stops is already as far as walking straight there!
      if (straightDist < 900 && (dOrig + dDest) >= straightDist * 0.95) {
        continue;
      }

      final rideMin = _segmentRideMinutes(db, r, bestI, bestJ);
      final fare = r.fareAtPosition(bestI);
      final fullFare = r.fares.isNotEmpty ? r.fares.first : fare;
      if (fare <= 0) continue;

      final legs = <RouteLeg>[];
      if (dOrig > 45) {
        legs.add(_makeRealisticWalkLeg(
          fromName: origin.nameZh,
          toName: sFrom.nameZh,
          fromLat: origin.lat,
          fromLng: origin.lng,
          toLat: sFrom.lat,
          toLng: sFrom.lng,
          overrideStraightMeters: dOrig,
          prefix: '往車站',
        ));
      }

      legs.add(RouteLeg(
        mode: r.mode,
        routeIdx: r.idx,
        stopIdx: sFrom.idx,
        routeNo: r.routeNo,
        routeDisplay: '${r.mode.label} ${r.routeNo}',
        fromName: sFrom.nameZh,
        toName: sTo.nameZh,
        stopsCount: bestJ - bestI,
        durationMin: rideMin,
        adultFare: fare,
        fullAdultFare: fullFare,
        stopId: sFrom.stopId,
        bound: r.bound,
        serviceType: r.serviceType,
        gtfsId: r.gtfsId,
        note: '往 ${r.destZh}（途經 ${bestJ - bestI} 個站 · ${r.scheduleSummary}）',
      ));

      if (dDest > 45) {
        legs.add(_makeRealisticWalkLeg(
          fromName: sTo.nameZh,
          toName: dest.nameZh,
          fromLat: sTo.lat,
          fromLng: sTo.lng,
          toLat: dest.lat,
          toLng: dest.lng,
          overrideStraightMeters: dDest,
          prefix: '落車往目的地',
        ));
      }

      final totalMin = legs.fold<int>(0, (s, l) => s + l.durationMin);
      addCandidate(
        'DIRECT|${r.mode.name}|${r.routeNo}',
        RouteOption(
          id: 'dir-$rIdx-$bestI-$bestJ',
          title: '${r.mode.label} ${r.routeNo} 直達（往${r.destZh}）',
          legs: legs,
          totalTimeMin: totalMin,
          originalAdultFare: fare,
          discountedAdultFare: fare,
        ),
      );
    }

    // B2. OPERATING RED VAN ROUTES
    if (includeRedVan) {
      final rvRadius = radius;
      for (final rv in kMajorRedVanRoutes) {
        if (!rv.isOperatingAt(depTime)) continue;
        int bestFromIdx = -1;
        double bestFromD = 1e9;
        int bestToIdx = -1;
        double bestToD = 1e9;

        for (int i = 0; i < rv.stops.length; i++) {
          final st = rv.stops[i];
          final dO = TransitDatabase.distanceMeters(origin.lat, origin.lng, st.lat, st.lng);
          if (dO <= rvRadius && dO < bestFromD) {
            bestFromD = dO;
            bestFromIdx = i;
          }
          final dD = TransitDatabase.distanceMeters(dest.lat, dest.lng, st.lat, st.lng);
          if (dD <= rvRadius && dD < bestToD) {
            bestToD = dD;
            bestToIdx = i;
          }
        }

        if (bestFromIdx == -1 || bestToIdx == -1 || bestFromIdx == bestToIdx) {
          continue;
        }
        if (straightDist < 900 && (bestFromD + bestToD) >= straightDist * 0.95) {
          continue;
        }

        final sFrom = rv.stops[bestFromIdx];
        final sTo = rv.stops[bestToIdx];
        final fare = rv.fareAt(depTime);
        final segRatio = (bestToIdx - bestFromIdx).abs() / max(1, rv.stops.length - 1);
        final rideMin = max(8, (rv.approxTimeMin * max(0.45, segRatio)).round());

        final legs = <RouteLeg>[];
        if (bestFromD > 45) {
          legs.add(_makeRealisticWalkLeg(
            fromName: origin.nameZh,
            toName: sFrom.nameZh,
            fromLat: origin.lat,
            fromLng: origin.lng,
            toLat: sFrom.lat,
            toLng: sFrom.lng,
            overrideStraightMeters: bestFromD,
            prefix: '往紅 Van 上客點',
          ));
        }
        legs.add(RouteLeg(
          mode: TransportMode.redVan,
          routeNo: '紅Van',
          routeDisplay: '紅 Van',
          fromName: sFrom.nameZh,
          toName: sTo.nameZh,
          stopsCount: (bestToIdx - bestFromIdx).abs(),
          durationMin: rideMin,
          adultFare: fare,
          fullAdultFare: fare,
          note: '${rv.codeName} · ${rv.serviceHours} · ${rv.paymentNote}',
        ));
        if (bestToD > 45) {
          legs.add(_makeRealisticWalkLeg(
            fromName: sTo.nameZh,
            toName: dest.nameZh,
            fromLat: sTo.lat,
            fromLng: sTo.lng,
            toLat: dest.lat,
            toLng: dest.lng,
            overrideStraightMeters: bestToD,
            prefix: '落車往目的地',
          ));
        }

        final totalMin = legs.fold<int>(0, (s, l) => s + l.durationMin);
        addCandidate(
          'REDVAN|${rv.id}',
          RouteOption(
            id: 'rv-${rv.id}',
            title: '紅 Van ${rv.codeName}（參考車費）',
            legs: legs,
            totalTimeMin: totalMin,
            originalAdultFare: fare,
            discountedAdultFare: fare,
          ),
        );
      }
    }

    // C & D: 1-TRANSFER ROUTES (only for trips >= 650m; never suggest 2-vehicle transfers for short walks!)
    final maxDetourDist = straightDist * 1.45 + 2200.0;

    bool isCircularRoute(DbRoute r) =>
        r.destZh.contains('循環') ||
        (r.stopIndices.length >= 2 && r.stopIndices.first == r.stopIndices.last);

    /// Returns valid boarding positions (never the final terminus).
    /// For circular routes, returns best stop in BOTH outbound half and return half
    /// so boarding near the terminus never traps a passenger at the end of the loop.
    List<(int pos, double walkM)> findBoardPositions(
      DbRoute r, {
      required bool scoreWithFare,
    }) {
      final n = r.stopIndices.length;
      if (n < 2) return const [];
      if (!isCircularRoute(r)) {
        int bestPos = -1;
        double bestScore = 1e9;
        double bestWalk = 1e9;
        for (int i = 0; i < n - 1; i++) {
          final sIdx = r.stopIndices[i];
          if (db.stops[sIdx].nameZh.contains('落客站')) continue;
          final d = origDistMap[sIdx];
          if (d == null) continue;
          final sc = scoreWithFare
              ? _quickWalkMinutes(d) + r.fareAtPosition(i) * 1.1
              : d;
          if (sc < bestScore) {
            bestScore = sc;
            bestPos = i;
            bestWalk = d;
          }
        }
        return bestPos == -1 ? const [] : [(bestPos, bestWalk)];
      }

      final mid = n ~/ 2;
      final out = <(int, double)>[];
      for (final (start, end) in [(0, mid), (mid, n - 1)]) {
        int bestPos = -1;
        double bestScore = 1e9;
        double bestWalk = 1e9;
        for (int i = start; i < end; i++) {
          final sIdx = r.stopIndices[i];
          if (db.stops[sIdx].nameZh.contains('落客站')) continue;
          final d = origDistMap[sIdx];
          if (d == null) continue;
          final sc = scoreWithFare
              ? _quickWalkMinutes(d) + r.fareAtPosition(i) * 1.1
              : d;
          if (sc < bestScore) {
            bestScore = sc;
            bestPos = i;
            bestWalk = d;
          }
        }
        if (bestPos != -1) out.add((bestPos, bestWalk));
      }
      return out;
    }

    /// Returns valid alighting positions (NEVER index 0!).
    /// For circular routes (166 HK routes like 296A/98/98A where stop[0] == stop.last),
    /// returns best alighting stop in BOTH outbound half (1..mid) and return half (mid+1..n-1)
    /// so returning to the terminus is never discarded!
    List<(int pos, double walkM)> findAlightPositions(DbRoute r) {
      final n = r.stopIndices.length;
      if (n < 2) return const [];
      if (!isCircularRoute(r)) {
        int bestPos = -1;
        double bestWalk = 1e9;
        for (int j = 1; j < n; j++) {
          final d = destDistMap[r.stopIndices[j]];
          if (d != null && d < bestWalk) {
            bestWalk = d;
            bestPos = j;
          }
        }
        return bestPos == -1 ? const [] : [(bestPos, bestWalk)];
      }

      final mid = n ~/ 2;
      final out = <(int, double)>[];
      for (final (start, end) in [(1, mid + 1), (mid + 1, n)]) {
        int bestPos = -1;
        double bestWalk = 1e9;
        for (int j = start; j < end; j++) {
          final d = destDistMap[r.stopIndices[j]];
          if (d != null && d < bestWalk) {
            bestWalk = d;
            bestPos = j;
          }
        }
        if (bestPos != -1) out.add((bestPos, bestWalk));
      }
      return out;
    }

    if (straightDist >= 650 && destMtrs.isNotEmpty) {
      final dm = destMtrs.first;
      final destMtrStop = db.stops[dm.$1];
      for (final rIdx in origRouteIndices) {
        final r = db.routes[rIdx];
        for (final (boardPos, boardWalk) in findBoardPositions(r, scoreWithFare: false)) {
          final sFrom = db.stops[r.stopIndices[boardPos]];
          final fare1 = r.fareAtPosition(boardPos);
          final fullFare1 = r.fares.isNotEmpty ? r.fares.first : fare1;
          if (fare1 <= 0) continue;

          // Track BOTH the quickest-boarding MTR station AND the station closest to dest (cheapest MTR fare!)
          int fastAlightPos = -1, fastMtrIdx = -1, fastScore = 1 << 30;
          double fastDist = 1e9;
          MtrExitInfo? fastExit;

          int cheapAlightPos = -1, cheapMtrIdx = -1;
          double cheapDistToDest = 1e9, cheapWalkDist = 1e9;
          MtrExitInfo? cheapExit;

          for (int k = boardPos + 1; k < r.stopIndices.length; k++) {
            final s = db.stops[r.stopIndices[k]];
            final distToDest = TransitDatabase.distanceMeters(s.lat, s.lng, dest.lat, dest.lng);
            final viaDist =
                TransitDatabase.distanceMeters(origin.lat, origin.lng, s.lat, s.lng) + distToDest;
            if (viaDist > maxDetourDist) continue;
            final nearMtr = _findNearbyMtrByExit(db, s.lat, s.lng, 300);
            if (nearMtr.isEmpty) continue;
            final mIdx = nearMtr.first.$1;
            if (mIdx == dm.$1) continue;
            final ride1 = _segmentRideMinutes(db, r, boardPos, k);
            if (ride1 > 48) continue;
            final score = ride1 + _quickWalkMinutes(nearMtr.first.$2);
            if (score < fastScore) {
              fastScore = score;
              fastAlightPos = k;
              fastMtrIdx = mIdx;
              fastDist = nearMtr.first.$2;
              fastExit = nearMtr.first.$3;
            }
            if (distToDest < cheapDistToDest) {
              cheapDistToDest = distToDest;
              cheapAlightPos = k;
              cheapMtrIdx = mIdx;
              cheapWalkDist = nearMtr.first.$2;
              cheapExit = nearMtr.first.$3;
            }
          }

          final picks = <(int alightPos, int mtrIdx, double walkM, MtrExitInfo? exit)>[];
          if (fastAlightPos != -1 && fastMtrIdx != -1) {
            picks.add((fastAlightPos, fastMtrIdx, fastDist, fastExit));
          }
          if (cheapAlightPos != -1 &&
              cheapMtrIdx != -1 &&
              cheapMtrIdx != fastMtrIdx) {
            picks.add((cheapAlightPos, cheapMtrIdx, cheapWalkDist, cheapExit));
          }

          for (final pick in picks) {
            final bestAlightPos = pick.$1;
            final bestMtrIdx = pick.$2;
            final bestBusToMtrDist = pick.$3;
            final bestTransferExit = pick.$4;
            final mtrPath = _findMtrPath(db, bestMtrIdx, dm.$1);
            if (mtrPath == null) continue;

            final sAlight = db.stops[r.stopIndices[bestAlightPos]];
            final mtrBoardStop = db.stops[bestMtrIdx];
            final ride1 = _segmentRideMinutes(db, r, boardPos, bestAlightPos);

            final legs = <RouteLeg>[];
            if (boardWalk > 45) {
              legs.add(_makeRealisticWalkLeg(
                fromName: origin.nameZh,
                toName: sFrom.nameZh,
                fromLat: origin.lat,
                fromLng: origin.lng,
                toLat: sFrom.lat,
                toLng: sFrom.lng,
                overrideStraightMeters: boardWalk,
                prefix: '往車站',
              ));
            }
            legs.add(RouteLeg(
              mode: r.mode,
              routeIdx: r.idx,
              stopIdx: sFrom.idx,
              routeNo: r.routeNo,
              routeDisplay: '${r.mode.label} ${r.routeNo}',
              fromName: sFrom.nameZh,
              toName: sAlight.nameZh,
              stopsCount: bestAlightPos - boardPos,
              durationMin: ride1,
              adultFare: fare1,
              fullAdultFare: fullFare1,
              stopId: sFrom.stopId,
              bound: r.bound,
              serviceType: r.serviceType,
              gtfsId: r.gtfsId,
              note: '往 ${r.destZh}，於 ${sAlight.nameZh} 落車轉港鐵',
            ));
            final exitSuffix =
                bestTransferExit != null ? '（${bestTransferExit.code} 出口）' : '';
            legs.add(_makeRealisticWalkLeg(
              fromName: sAlight.nameZh,
              toName: '${mtrBoardStop.nameZh}站$exitSuffix',
              fromLat: sAlight.lat,
              fromLng: sAlight.lng,
              toLat: bestTransferExit?.lat ?? mtrBoardStop.lat,
              toLng: bestTransferExit?.lng ?? mtrBoardStop.lng,
              overrideStraightMeters: bestBusToMtrDist,
              mtrStationCode: mtrBoardStop.stopId,
              prefix: '巴士站往港鐵入閘',
            ));
            legs.addAll(mtrPath.legs);
            if (dm.$2 > 45) {
              final exitLabel = dm.$3 != null ? '（${dm.$3!.code} 出口）' : '';
              legs.add(_makeRealisticWalkLeg(
                fromName: '${destMtrStop.nameZh}站$exitLabel',
                toName: dest.nameZh,
                fromLat: dm.$3?.lat ?? destMtrStop.lat,
                fromLng: dm.$3?.lng ?? destMtrStop.lng,
                toLat: dest.lat,
                toLng: dest.lng,
                overrideStraightMeters: dm.$2,
                mtrStationCode: destMtrStop.stopId,
                prefix: '出站往目的地',
              ));
            }

            final bbi = FareCalculator.calculateAdultWithBbi(
              legs,
              paymentMethod: paymentMethod,
            );
            final totalMin = legs.fold<int>(0, (s, l) => s + l.durationMin);
            addCandidate(
              'FEEDER_MTR|${r.mode.name}|${r.routeNo}|$bestMtrIdx',
              RouteOption(
                id: 'fm-$rIdx-$bestMtrIdx',
                title: '${r.mode.label} ${r.routeNo} → 港鐵（${mtrBoardStop.nameZh}站）',
                legs: legs,
                totalTimeMin: totalMin,
                originalAdultFare: bbi.originalFare,
                discountedAdultFare: bbi.discountedFare,
                discountDescription: bbi.description,
              ),
            );
          }
        }
      }
    }

    if (straightDist >= 650 && origMtrs.isNotEmpty) {
      final om = origMtrs.first;
      final origMtrStop = db.stops[om.$1];
      for (final rIdx in destRouteIndices) {
        final r = db.routes[rIdx];
        for (final (alightPos, alightWalk) in findAlightPositions(r)) {
          // Track BOTH shortest bus leg AND closest-to-origin MTR alight (cheapest MTR fare!)
          int fastBoardPos = -1, fastMtrIdx = -1, fastRide2 = 1 << 30;
          double fastDist = 1e9;
          MtrExitInfo? fastExit;

          int cheapBoardPos = -1, cheapMtrIdx = -1, cheapRide2 = 1 << 30;
          double cheapDistFromOrig = 1e9, cheapWalkDist = 1e9;
          MtrExitInfo? cheapExit;

          for (int k = 0; k < alightPos; k++) {
            final s = db.stops[r.stopIndices[k]];
            if (s.nameZh.contains('落客站')) continue;
            final distFromOrig = TransitDatabase.distanceMeters(origin.lat, origin.lng, s.lat, s.lng);
            final viaDist =
                distFromOrig + TransitDatabase.distanceMeters(s.lat, s.lng, dest.lat, dest.lng);
            if (viaDist > maxDetourDist) continue;
            final nearMtr = _findNearbyMtrByExit(db, s.lat, s.lng, 300);
            if (nearMtr.isEmpty) continue;
            final mIdx = nearMtr.first.$1;
            if (mIdx == om.$1) continue;
            final ride2 = _segmentRideMinutes(db, r, k, alightPos);
            if (ride2 > 48) continue;
            if (ride2 < fastRide2) {
              fastRide2 = ride2;
              fastBoardPos = k;
              fastMtrIdx = mIdx;
              fastDist = nearMtr.first.$2;
              fastExit = nearMtr.first.$3;
            }
            if (distFromOrig < cheapDistFromOrig) {
              cheapDistFromOrig = distFromOrig;
              cheapRide2 = ride2;
              cheapBoardPos = k;
              cheapMtrIdx = mIdx;
              cheapWalkDist = nearMtr.first.$2;
              cheapExit = nearMtr.first.$3;
            }
          }

          final picks = <(int boardPos, int mtrIdx, int ride2, double walkM, MtrExitInfo? exit)>[];
          if (fastBoardPos != -1 && fastMtrIdx != -1) {
            picks.add((fastBoardPos, fastMtrIdx, fastRide2, fastDist, fastExit));
          }
          if (cheapBoardPos != -1 &&
              cheapMtrIdx != -1 &&
              cheapMtrIdx != fastMtrIdx) {
            picks.add((cheapBoardPos, cheapMtrIdx, cheapRide2, cheapWalkDist, cheapExit));
          }

          final sAlight = db.stops[r.stopIndices[alightPos]];
          for (final pick in picks) {
            final bestBoardPos = pick.$1;
            final bestMtrIdx = pick.$2;
            final bestRide2 = pick.$3;
            final bestMtrToBusDist = pick.$4;
            final bestTransferExit = pick.$5;

            final mtrPath = _findMtrPath(db, om.$1, bestMtrIdx);
            if (mtrPath == null) continue;

            final sBoard = db.stops[r.stopIndices[bestBoardPos]];
            final mtrAlightStop = db.stops[bestMtrIdx];
            final fare2 = r.fareAtPosition(bestBoardPos);
            final fullFare2 = r.fares.isNotEmpty ? r.fares.first : fare2;
            if (fare2 <= 0) continue;

            final legs = <RouteLeg>[];
            if (om.$2 > 45) {
              final exitLabel = om.$3 != null ? '（${om.$3!.code} 出口）' : '';
              legs.add(_makeRealisticWalkLeg(
                fromName: origin.nameZh,
                toName: '${origMtrStop.nameZh}站$exitLabel',
                fromLat: origin.lat,
                fromLng: origin.lng,
                toLat: om.$3?.lat ?? origMtrStop.lat,
                toLng: om.$3?.lng ?? origMtrStop.lng,
                overrideStraightMeters: om.$2,
                mtrStationCode: origMtrStop.stopId,
                prefix: '往港鐵入閘',
              ));
            }
            legs.addAll(mtrPath.legs);
            final exitSuffix =
                bestTransferExit != null ? '（${bestTransferExit.code} 出口）' : '';
            legs.add(_makeRealisticWalkLeg(
              fromName: '${mtrAlightStop.nameZh}站$exitSuffix',
              toName: sBoard.nameZh,
              fromLat: bestTransferExit?.lat ?? mtrAlightStop.lat,
              fromLng: bestTransferExit?.lng ?? mtrAlightStop.lng,
              toLat: sBoard.lat,
              toLng: sBoard.lng,
              overrideStraightMeters: bestMtrToBusDist,
              mtrStationCode: mtrAlightStop.stopId,
              prefix: '出閘往巴士／小巴站',
            ));
            legs.add(RouteLeg(
              mode: r.mode,
              routeIdx: r.idx,
              stopIdx: sBoard.idx,
              routeNo: r.routeNo,
              routeDisplay: '${r.mode.label} ${r.routeNo}',
              fromName: sBoard.nameZh,
              toName: sAlight.nameZh,
              stopsCount: alightPos - bestBoardPos,
              durationMin: bestRide2,
              adultFare: fare2,
              fullAdultFare: fullFare2,
              stopId: sBoard.stopId,
              bound: r.bound,
              serviceType: r.serviceType,
              gtfsId: r.gtfsId,
              note: '於 ${sBoard.nameZh} 轉乘往 ${r.destZh}',
            ));
            if (alightWalk > 45) {
              legs.add(_makeRealisticWalkLeg(
                fromName: sAlight.nameZh,
                toName: dest.nameZh,
                fromLat: sAlight.lat,
                fromLng: sAlight.lng,
                toLat: dest.lat,
                toLng: dest.lng,
                overrideStraightMeters: alightWalk,
                prefix: '落車往目的地',
              ));
            }

            final bbi = FareCalculator.calculateAdultWithBbi(
              legs,
              paymentMethod: paymentMethod,
            );
            final totalMin = legs.fold<int>(0, (s, l) => s + l.durationMin);
            addCandidate(
              'MTR_FEEDER|$bestMtrIdx|${r.mode.name}|${r.routeNo}',
              RouteOption(
                id: 'mf-$bestMtrIdx-$rIdx',
                title: '港鐵 → ${r.mode.label} ${r.routeNo}（${mtrAlightStop.nameZh}站）',
                legs: legs,
                totalTimeMin: totalMin,
                originalAdultFare: bbi.originalFare,
                discountedAdultFare: bbi.discountedFare,
                discountDescription: bbi.description,
              ),
            );
          }
        }
      }
    }

    // D. 1-TRANSFER OPERATING BUS / GMB -> BUS / GMB (complete cross-bay interchange & BBI-aware)
    if (straightDist >= 650) {
      final destReachableStops = <int, List<(int rIdx, int boardPos, int alightPos)>>{};
      for (final rIdx in destRouteIndices) {
        final r = db.routes[rIdx];
        final alightList = findAlightPositions(r);
        if (alightList.isEmpty) continue;
        // Register each boarding stop k against the earliest valid alightPos > k
        // (crucial for circular routes like 296A where stop[0] == stop[10]!).
        final maxAlight = alightList.last.$1;
        for (int k = 0; k < maxAlight; k++) {
          final sIdx = r.stopIndices[k];
          if (db.stops[sIdx].nameZh.contains('落客站')) continue;
          int chosenAlight = -1;
          for (final a in alightList) {
            if (a.$1 > k) {
              chosenAlight = a.$1;
              break;
            }
          }
          if (chosenAlight == -1) continue;
          (destReachableStops[sIdx] ??= []).add((rIdx, k, chosenAlight));
        }
      }

      // Cache nearby stops (320m covers adjacent HK bus hubs like 沙田站↔沙田市中心 195m,
      // 屯門站↔屯門市中心, 荃灣站↔如心廣場, 旺角, 金鐘, 觀塘, plus tunnel interchanges)
      final nearbyHubCache = <int, List<(int stopIdx, double distM)>>{};
      List<(int stopIdx, double distM)> getNearbyForTransfer(int stopIdx) {
        return nearbyHubCache.putIfAbsent(stopIdx, () {
          final st = db.stops[stopIdx];
          return db.findNearbyStops(st.lat, st.lng, 320);
        });
      }

      for (final r1Idx in origRouteIndices) {
        final r1 = db.routes[r1Idx];

        for (final (board1, walk1) in findBoardPositions(r1, scoreWithFare: true)) {
          final fare1 = r1.fareAtPosition(board1);
          final fullFare1 = r1.fares.isNotEmpty ? r1.fares.first : fare1;
          if (fare1 <= 0) continue;

          for (int k = board1 + 1; k < r1.stopIndices.length; k++) {
          final midIdx = r1.stopIndices[k];
          final midStop = db.stops[midIdx];
          final viaDist =
              TransitDatabase.distanceMeters(origin.lat, origin.lng, midStop.lat, midStop.lng) +
                  TransitDatabase.distanceMeters(midStop.lat, midStop.lng, dest.lat, dest.lng);
          if (viaDist > maxDetourDist) continue;

          // Collect ALL reachable r2 routes across the exact stop AND adjacent interchange hubs (<=320m)
          final bestPerR2 = <int, (int rIdx, int boardPos, int alightPos, double xferWalkM)>{};

          void registerBay(List<(int rIdx, int boardPos, int alightPos)>? list, double bayDistM) {
            if (list == null) return;
            for (final item in list) {
              final r2Idx = item.$1;
              final existing = bestPerR2[r2Idx];
              if (existing == null || bayDistM < existing.$4) {
                bestPerR2[r2Idx] = (r2Idx, item.$2, item.$3, bayDistM);
              }
            }
          }

          registerBay(destReachableStops[midIdx], 0.0);
          for (final nb in getNearbyForTransfer(midIdx)) {
            if (nb.$1 == midIdx) continue;
            registerBay(destReachableStops[nb.$1], nb.$2);
          }

          if (bestPerR2.isEmpty) continue;

          final isShingMunStop = midStop.nameZh.contains('城門隧道');
          final ride1 = _segmentRideMinutes(db, r1, board1, k);

          // Evaluate ALL BBI-eligible connections PLUS top cheapest & fewest-stops non-BBI connections
          // so cheap cross-operator transfers (e.g. KMB 263 -> CTB 580) are never truncated!
          final bbiMatches = <(int rIdx, int boardPos, int alightPos, double xferWalkM)>[];
          final nonBbiMatches = <(int rIdx, int boardPos, int alightPos, double xferWalkM)>[];
          for (final m in bestPerR2.values) {
            final r2 = db.routes[m.$1];
            if (r2.routeNo == r1.routeNo) continue;
            final isBbi = (isShingMunStop &&
                    r1.mode == TransportMode.kmb &&
                    r2.mode == TransportMode.kmb) ||
                BbiRuleEngine.instance.hasKmbRuleForPair(r1.routeNo, r2.routeNo);
            if (isBbi) {
              bbiMatches.add(m);
            } else {
              nonBbiMatches.add(m);
            }
          }

          final selectedNonBbi = <(int rIdx, int boardPos, int alightPos, double xferWalkM)>[];
          if (nonBbiMatches.length <= 24) {
            selectedNonBbi.addAll(nonBbiMatches);
          } else {
            final pickedR2 = <int>{};
            final byCheapestR2 = [...nonBbiMatches]
              ..sort((a, b) {
                final fa = db.routes[a.$1].fareAtPosition(a.$2);
                final fb = db.routes[b.$1].fareAtPosition(b.$2);
                final cmp = fa.compareTo(fb);
                return cmp != 0 ? cmp : (a.$3 - a.$2).compareTo(b.$3 - b.$2);
              });
            for (final m in byCheapestR2.take(14)) {
              if (pickedR2.add(m.$1)) selectedNonBbi.add(m);
            }
            final byFastestR2 = [...nonBbiMatches]
              ..sort((a, b) => (a.$3 - a.$2).compareTo(b.$3 - b.$2));
            for (final m in byFastestR2.take(14)) {
              if (pickedR2.add(m.$1)) selectedNonBbi.add(m);
            }
          }

          final matchesToEval = [...bbiMatches, ...selectedNonBbi];
          for (final m in matchesToEval) {
            final r2 = db.routes[m.$1];

            final ride2 = _segmentRideMinutes(db, r2, m.$2, m.$3);
            final fare2 = r2.fareAtPosition(m.$2);
            final fullFare2 = r2.fares.isNotEmpty ? r2.fares.first : fare2;
            if (fare2 <= 0) continue;
            final sFrom1 = db.stops[r1.stopIndices[board1]];
            final sBoard2 = db.stops[r2.stopIndices[m.$2]];
            final sTo2 = db.stops[r2.stopIndices[m.$3]];
            final walk2 = destDistMap[sTo2.idx] ?? 180.0;
            final xferWalkM = m.$4;

            final legs = <RouteLeg>[];
            if (walk1 > 45) {
              legs.add(_makeRealisticWalkLeg(
                fromName: origin.nameZh,
                toName: sFrom1.nameZh,
                fromLat: origin.lat,
                fromLng: origin.lng,
                toLat: sFrom1.lat,
                toLng: sFrom1.lng,
                overrideStraightMeters: walk1,
                prefix: '往車站',
              ));
            }
            legs.add(RouteLeg(
              mode: r1.mode,
              routeIdx: r1.idx,
              stopIdx: sFrom1.idx,
              routeNo: r1.routeNo,
              routeDisplay: '${r1.mode.label} ${r1.routeNo}',
              fromName: sFrom1.nameZh,
              toName: midStop.nameZh,
              stopsCount: k - board1,
              durationMin: ride1,
              adultFare: fare1,
              fullAdultFare: fullFare1,
              stopId: sFrom1.stopId,
              bound: r1.bound,
              serviceType: r1.serviceType,
              gtfsId: r1.gtfsId,
              note: '往 ${r1.destZh}（${k - board1} 站）',
            ));
            // Explicit transparent transfer / waiting leg so sum(legs) == totalTimeMin!
            if (xferWalkM > 35) {
              final est = MtrGuideData.estimateHkWalk(
                fromLat: midStop.lat,
                fromLng: midStop.lng,
                toLat: sBoard2.lat,
                toLng: sBoard2.lng,
                overrideStraightMeters: xferWalkM,
                badWeatherMode: AppPrefs.instance.badWeatherMode,
              );
              legs.add(RouteLeg(
                mode: TransportMode.walk,
                routeNo: '轉車',
                routeDisplay: '轉車候車',
                fromName: midStop.nameZh,
                toName: sBoard2.nameZh,
                stopsCount: 0,
                durationMin: est.minutes + 4,
                adultFare: 0.0,
                note: '步行約 ${est.walkMeters} 米（約 ${est.minutes} 分鐘）＋候車約 4 分鐘',
              ));
            } else {
              legs.add(RouteLeg(
                mode: TransportMode.walk,
                routeNo: '轉車',
                routeDisplay: '同站候車',
                fromName: midStop.nameZh,
                toName: sBoard2.nameZh,
                stopsCount: 0,
                durationMin: 5,
                adultFare: 0.0,
                note: '同站轉乘候車約 5 分鐘',
              ));
            }
            legs.add(RouteLeg(
              mode: r2.mode,
              routeIdx: r2.idx,
              stopIdx: sBoard2.idx,
              routeNo: r2.routeNo,
              routeDisplay: '${r2.mode.label} ${r2.routeNo}',
              fromName: sBoard2.nameZh,
              toName: sTo2.nameZh,
              stopsCount: m.$3 - m.$2,
              durationMin: ride2,
              adultFare: fare2,
              fullAdultFare: fullFare2,
              stopId: sBoard2.stopId,
              bound: r2.bound,
              serviceType: r2.serviceType,
              gtfsId: r2.gtfsId,
              note: '於 ${sBoard2.nameZh} 轉乘往 ${r2.destZh}（${m.$3 - m.$2} 站）',
            ));
            if (walk2 > 45) {
              legs.add(_makeRealisticWalkLeg(
                fromName: sTo2.nameZh,
                toName: dest.nameZh,
                fromLat: sTo2.lat,
                fromLng: sTo2.lng,
                toLat: dest.lat,
                toLng: dest.lng,
                overrideStraightMeters: walk2,
                prefix: '落車往目的地',
              ));
            }

            final bbi = FareCalculator.calculateAdultWithBbi(
              legs,
              paymentMethod: paymentMethod,
            );
            final totalMin = legs.fold<int>(0, (s, l) => s + l.durationMin);
            addCandidate(
              'XFER|${r1.mode.name}|${r1.routeNo}|${r2.mode.name}|${r2.routeNo}',
              RouteOption(
                id: 'xf-$r1Idx-${m.$1}-$k',
                title: '${r1.mode.label} ${r1.routeNo} → ${r2.mode.label} ${r2.routeNo}',
                legs: legs,
                totalTimeMin: totalMin,
                originalAdultFare: bbi.originalFare,
                discountedAdultFare: bbi.discountedFare,
                discountDescription: bbi.description,
              ),
            );
          }
        }
        }
      }
    }

    bool modeAllowed(TransportMode m) {
      if (enabledModes == null || enabledModes.isEmpty) return true;
      if (m == TransportMode.walk) return true;
      if (m == TransportMode.kmbCtb) {
        return enabledModes.contains(TransportMode.kmb) ||
            enabledModes.contains(TransportMode.ctb);
      }
      return enabledModes.contains(m);
    }

    candidates.addAll(
      seenSignatures.values.where(
        (opt) => opt.legs.every((l) => modeAllowed(l.mode)),
      ),
    );
    if (candidates.isEmpty) return [];

    // E. SELECT DIVERSE TOP ROUTES
    final selected = <RouteOption>[];
    final pickedIds = <String>{};

    void pickTop(List<RouteOption> list, int count, {bool ignoreCap = false}) {
      for (final opt in list) {
        if (!ignoreCap && selected.length >= 16) return;
        if (pickedIds.add(opt.id)) {
          selected.add(opt);
          count--;
          if (count <= 0) return;
        }
      }
    }

    int effectiveTotalMin(RouteOption r) {
      int wait = 0;
      for (final l in r.legs) {
        if (l.mode != TransportMode.walk) {
          if (l.etas.isNotEmpty) {
            wait = l.etas.first.minutes.clamp(0, 60);
          }
          break;
        }
      }
      return r.totalTimeMin + wait;
    }

    final byBalanced = [...candidates]
      ..sort((a, b) {
        final sa = effectiveTotalMin(a) + a.discountedAdultFare * 1.3 + a.transfers * 3;
        final sb = effectiveTotalMin(b) + b.discountedAdultFare * 1.3 + b.transfers * 3;
        return sa.compareTo(sb);
      });

    final byFastest = [...candidates]
      ..sort((a, b) {
        final ta = effectiveTotalMin(a);
        final tb = effectiveTotalMin(b);
        return ta != tb
            ? ta.compareTo(tb)
            : a.discountedAdultFare.compareTo(b.discountedAdultFare);
      });

    final byCheapest = [...candidates]
      ..sort((a, b) => a.discountedAdultFare != b.discountedAdultFare
          ? a.discountedAdultFare.compareTo(b.discountedAdultFare)
          : a.totalTimeMin.compareTo(b.totalTimeMin));

    pickTop(byBalanced, 4);
    // ALWAYS preserve the best pure-MTR route(s) across ALL 10 MTR lines so cross-line
    // MTR journeys (e.g. 屯門 -> 旺角/中環/銅鑼灣/觀塘/沙田/將軍澳) are NEVER crowded out by buses!
    final pureMtr = byFastest
        .where((r) =>
            r.legs.any((l) => l.mode == TransportMode.mtr) &&
            r.legs.every(
              (l) => l.mode == TransportMode.mtr || l.mode == TransportMode.walk,
            ))
        .toList();
    pickTop(pureMtr, 2, ignoreCap: true);
    pickTop(byCheapest, 3);
    pickTop(byFastest, 3);
    pickTop(byFastest.where((r) => r.transfers == 0).toList(), 3);
    pickTop(byCheapest.where((r) => r.discountDescription != null).toList(), 3);

    for (final mode in [
      TransportMode.mtr,
      TransportMode.kmb,
      TransportMode.ctb,
      TransportMode.kmbCtb,
      TransportMode.lwb,
      TransportMode.gmb,
      TransportMode.redVan,
    ]) {
      final pureModeRoutes = byFastest
          .where((r) =>
              r.legs.any((l) => l.mode == mode) &&
              r.legs.every((l) => l.mode == mode || l.mode == TransportMode.walk))
          .toList();
      pickTop(pureModeRoutes, 1, ignoreCap: true);
      final modeRoutes = byFastest
          .where((r) => r.legs.any((l) => l.mode == mode))
          .toList();
      pickTop(modeRoutes, 1, ignoreCap: true);
    }

    // F. ENRICH WITH LIVE DATA.GOV.HK ETAs (including merged KMB+CTB joint ETAs!)
    if (!isNowQuery || !fetchLiveEta) {
      return selected;
    }

    final enriched = await Future.wait(selected.map((opt) async {
      bool anyLive = false;
      final transitLegs = opt.legs
          .where((l) => l.mode != TransportMode.walk && l.mode != TransportMode.redVan)
          .toList();
      await Future.wait(transitLegs.map((leg) async {
        final liveEtas = await HkGovApi.fetchEtaForLeg(
          leg,
          forceRefresh: forceRefreshEta,
        );
        if (liveEtas.isNotEmpty) {
          leg.etas = liveEtas;
          anyLive = true;
        }
      }));
      return RouteOption(
        id: opt.id,
        title: opt.title,
        legs: opt.legs,
        totalTimeMin: opt.totalTimeMin,
        originalAdultFare: opt.originalAdultFare,
        discountedAdultFare: opt.discountedAdultFare,
        discountDescription: opt.discountDescription,
        hasLiveEta: anyLive,
      );
    }));

    return enriched;
  }
}
