import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../data/hk_landmarks.dart';
import '../models/transit_models.dart';
import 'bbi_rule_engine.dart';

Map<String, dynamic> _decodeCompressedJson(Uint8List bytes) {
  final decompressed = gzip.decode(bytes);
  return jsonDecode(utf8.decode(decompressed)) as Map<String, dynamic>;
}

/// Singleton in-memory database of 100% REAL Hong Kong public transport data
/// compiled directly from official DATA.GOV.HK (Transport Department GTFS,
/// KMB/LWB, Citybus, Green Minibus, and MTR Open Data).
class TransitDatabase {
  TransitDatabase._();
  static final TransitDatabase instance = TransitDatabase._();

  bool _loaded = false;
  bool get isLoaded => _loaded;

  List<DbStop> stops = [];
  List<DbRoute> routes = [];
  Map<String, MtrFareTuple> mtrFares = {};
  Set<String> holidays = {};

  /// Official KMB & LWB directional BBI rules: routeIdx1 -> { routeIdx2: code }
  /// code formats: 'F' (free), 'D4.2' (discount $4.2), 'T23.4' (total $23.4), 'P5.0' (pay $5.0)
  Map<int, Map<int, String>> kmbBbi = {};

  /// Inverted index: stopIdx -> list of routeIdx passing through that stop
  List<List<int>> stopToRoutes = [];

  /// Map stopId -> stopIdx for fast lookup
  final Map<String, int> stopIdToIdx = {};

  /// Map routeNo -> list of directional route indices for O(1) lookup
  final Map<String, List<int>> routesByNo = {};

  /// Spatial grid (~0.004 deg ≈ 440m cells) for sub-millisecond nearby stop queries
  static const double _cellSize = 0.004;
  final Map<int, List<int>> _spatialGrid = {};

  static const Map<String, String> mtrLineNames = {
    'EAL': '東鐵綫',
    'ISL': '港島綫',
    'TWL': '荃灣綫',
    'KTL': '觀塘綫',
    'TML': '屯馬綫',
    'TCL': '東涌綫',
    'TKL': '將軍澳綫',
    'SIL': '南港島綫',
    'AEL': '機場快綫',
    'DRL': '迪士尼綫',
  };

  int _cellKey(int gx, int gy) => (gx + 50000) * 100000 + (gy + 50000);

  static DateTime nowHongKong() =>
      DateTime.now().toUtc().add(const Duration(hours: 8));

  bool isRouteOperating(DbRoute r, DateTime hkTime) =>
      r.isOperatingAt(hkTime, holidays);

  String? lookupKmbBbi(int? routeIdx1, int? routeIdx2) {
    if (routeIdx1 == null || routeIdx2 == null) return null;
    return kmbBbi[routeIdx1]?[routeIdx2];
  }

  Future<void> ensureLoaded() async {
    if (_loaded) return;

    final byteData = await rootBundle.load('assets/hk_transit_db.bin');
    final compressed = byteData.buffer.asUint8List(
      byteData.offsetInBytes,
      byteData.lengthInBytes,
    );
    final decoded = await compute(_decodeCompressedJson, compressed);

    final rawStops = decoded['stops'] as List<dynamic>;
    stops = List<DbStop>.generate(rawStops.length, (i) {
      final s = rawStops[i] as List<dynamic>;
      final st = DbStop(
        idx: i,
        stopId: s[0] as String,
        nameZh: s[1] as String,
        nameEn: s[2] as String,
        lat: (s[3] as num).toDouble(),
        lng: (s[4] as num).toDouble(),
        mask: (s[5] as num).toInt(),
      );
      stopIdToIdx[st.stopId] = i;
      final gx = (st.lat / _cellSize).floor();
      final gy = (st.lng / _cellSize).floor();
      (_spatialGrid[_cellKey(gx, gy)] ??= []).add(i);
      return st;
    });

    stopToRoutes = List<List<int>>.generate(stops.length, (_) => <int>[]);

    final rawRoutes = decoded['routes'] as List<dynamic>;
    routes = List<DbRoute>.generate(rawRoutes.length, (i) {
      final r = rawRoutes[i] as List<dynamic>;
      final opCode = (r[0] as num).toInt();
      final stopIndices = (r[7] as List<dynamic>).map((e) => (e as num).toInt()).toList();
      final fares = (r[8] as List<dynamic>).map((e) => (e as num).toDouble()).toList();
      final rawSched = r.length > 10 ? (r[10] as List<dynamic>? ?? const []) : const [];
      final schedules = rawSched
          .map((iv) => (iv as List<dynamic>).map((n) => (n as num).toInt()).toList())
          .toList();

      for (final sIdx in stopIndices) {
        stopToRoutes[sIdx].add(i);
      }

      final routeNo = r[1] as String;
      (routesByNo[routeNo] ??= []).add(i);

      return DbRoute(
        idx: i,
        opCode: opCode,
        mode: TransportModeX.fromOpCode(opCode),
        routeNo: routeNo,
        bound: r[2] as String,
        serviceType: r[3] as String,
        origZh: r[4] as String,
        destZh: r[5] as String,
        jtMin: (r[6] as num).toInt(),
        stopIndices: stopIndices,
        fares: fares,
        gtfsId: r[9] as String,
        schedules: schedules,
      );
    });

    final rawMtrFares = decoded['mtrFares'] as Map<String, dynamic>;
    mtrFares = rawMtrFares.map((k, v) {
      final arr = v as List<dynamic>;
      return MapEntry(
        k,
        MtrFareTuple(
          (arr[0] as num).toDouble(),
          (arr[1] as num).toDouble(),
          (arr[2] as num).toDouble(),
          (arr[3] as num).toDouble(),
        ),
      );
    });

    final rawBbi = decoded['kmbBbi'] as Map<String, dynamic>? ?? {};
    kmbBbi = rawBbi.map((k1, v1) {
      final inner = v1 as Map<String, dynamic>;
      return MapEntry(
        int.parse(k1),
        inner.map((k2, v2) => MapEntry(int.parse(k2), v2 as String)),
      );
    });

    final rawHolidays = decoded['holidays'] as List<dynamic>? ?? const [];
    holidays = rawHolidays.map((e) => e.toString()).toSet();

    await BbiRuleEngine.instance.ensureLoaded();
    _loaded = true;
  }

  /// Fast Euclidean approximation in meters (accurate within 0.2% across HK)
  static double distanceMeters(double lat1, double lng1, double lat2, double lng2) {
    final dy = (lat2 - lat1) * 110750.0;
    final dx = (lng2 - lng1) * 102850.0;
    return sqrt(dx * dx + dy * dy);
  }

  /// Find all real stops within [radiusMeters] of (lat, lng), sorted by distance
  List<(int stopIdx, double distM)> findNearbyStops(
    double lat,
    double lng,
    double radiusMeters,
  ) {
    final cellRadius = (radiusMeters / 400.0).ceil();
    final cx = (lat / _cellSize).floor();
    final cy = (lng / _cellSize).floor();

    final results = <(int, double)>[];
    for (int dx = -cellRadius; dx <= cellRadius; dx++) {
      for (int dy = -cellRadius; dy <= cellRadius; dy++) {
        final bucket = _spatialGrid[_cellKey(cx + dx, cy + dy)];
        if (bucket == null) continue;
        for (final idx in bucket) {
          final s = stops[idx];
          final d = distanceMeters(lat, lng, s.lat, s.lng);
          if (d <= radiusMeters) {
            results.add((idx, d));
          }
        }
      }
    }
    results.sort((a, b) => a.$2.compareTo(b.$2));
    return results;
  }

  /// Short list of real route numbers serving a stop (e.g. "980X, 81C, 68K...")
  String routePreviewForStop(int stopIdx, {int maxRoutes = 5}) {
    final rIndices = stopToRoutes[stopIdx];
    final seen = <String>{};
    for (final ri in rIndices) {
      final r = routes[ri];
      final label = r.mode == TransportMode.mtr
          ? (mtrLineNames[r.routeNo] ?? r.routeNo)
          : r.routeNo;
      seen.add(label);
      if (seen.length >= maxRoutes) break;
    }
    final suffix = rIndices.length > seen.length && seen.length == maxRoutes ? ' 等' : '';
    return '${seen.join(", ")}$suffix';
  }

  /// Instant search across ALL real HK stops + curated HK landmarks
  /// Supports both Chinese and English (shorthands like TST/CWB/MK, space-insensitive
  /// like "tsimshatsui"/"mongkok", suffix stripping like "Central Station", multi-word tokens).
  List<TransitPlace> searchStops(
    String query, {
    PlaceCategory? categoryFilter,
    int limit = 60,
  }) {
    final qRaw = query.trim();

    // Dedicated landmark filter: search curated HK landmarks directly
    if (categoryFilter == PlaceCategory.landmark) {
      return searchHkLandmarks(qRaw, limit: limit);
    }

    final matched = <(DbStop, int score)>[];

    if (qRaw.isEmpty) {
      final landmarks = categoryFilter == null
          ? searchHkLandmarks('', limit: 14)
          : const <TransitPlace>[];
      for (final s in stops) {
        if (categoryFilter != null && s.primaryCategory != categoryFilter) {
          continue;
        }
        final routeCount = stopToRoutes[s.idx].length;
        if (s.isMtr || routeCount >= 14) {
          matched.add((s, s.isMtr ? 1000 + routeCount : routeCount));
        }
      }
      matched.sort((a, b) => b.$2.compareTo(a.$2));
      final stopPlaces = matched
          .take(limit - landmarks.length)
          .map((e) => TransitPlace.fromDbStop(
                e.$1,
                routePreview: routePreviewForStop(e.$1.idx),
              ))
          .toList();
      return [...landmarks, ...stopPlaces];
    }

    final normQ = normalizeSearchText(qRaw);
    // Strip common English transit suffixes ("central station" -> "central", "sha tin mtr" -> "sha tin")
    final strippedQ = normQ
        .replaceAll(RegExp(r'\b(mtr|station|bus stop|minibus stop|stop|terminus|interchange)\b'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    // Strip common Chinese MTR prefixes/suffixes ("銅鑼灣站" -> "銅鑼灣", "港鐵旺角站" -> "旺角")
    final zhMtrStripped = normQ
        .replaceFirst(RegExp(r'^(港鐵|地鐵|mtr)\s*'), '')
        .replaceFirst(RegExp(r'(港鐵站|地鐵站|站)$'), '')
        .trim();
    final hasZhMtrHint =
        normQ.startsWith('港鐵') || normQ.startsWith('地鐵') || normQ.endsWith('站');
    final effectiveQ = strippedQ.isNotEmpty ? strippedQ : normQ;
    final expandedQ = kHkEnglishShorthands[effectiveQ] ?? effectiveQ;
    final compactQ = expandedQ.replaceAll(' ', '');
    final tokens = expandedQ.split(' ').where((t) => t.isNotEmpty).toList();
    final qUpper = qRaw.toUpperCase();

    // Include matching landmarks first when no category filter is set
    final landmarkHits = categoryFilter == null
        ? searchHkLandmarks(qRaw, limit: 16)
        : const <TransitPlace>[];

    // 1. Check if user typed a route number (e.g. "68k", "980x", "296d", "a22")
    final routeStopHits = <int>{};
    if (qRaw.length <= 5 && RegExp(r'^[a-zA-Z0-9]+$').hasMatch(qRaw)) {
      for (final r in routes) {
        if (r.routeNo.toUpperCase() == qUpper) {
          for (final sIdx in r.stopIndices) {
            routeStopHits.add(sIdx);
          }
        }
      }
    }

    for (final s in stops) {
      if (categoryFilter != null && s.primaryCategory != categoryFilter) {
        continue;
      }
      final zh = normalizeSearchText(s.nameZh);
      final zhWithSta = s.isMtr ? '$zh站' : zh;
      final en = normalizeSearchText(s.nameEn);
      final enCompact = en.replaceAll(' ', '');
      int score = 0;

      if (s.isMtr && s.stopId == qUpper) {
        score = 600;
      } else if (s.isMtr &&
          zhMtrStripped.isNotEmpty &&
          (zh == zhMtrStripped || zhWithSta == normQ)) {
        score = hasZhMtrHint ? 600 : 540;
      } else if (zh == normQ ||
          zh == effectiveQ ||
          en == expandedQ ||
          (compactQ.length >= 3 && enCompact == compactQ)) {
        score = 520;
      } else if (zh.startsWith(normQ) ||
          zh.startsWith(effectiveQ) ||
          (s.isMtr && zhMtrStripped.length >= 2 && zh.startsWith(zhMtrStripped)) ||
          en.startsWith(expandedQ) ||
          (compactQ.length >= 3 && enCompact.startsWith(compactQ))) {
        score = 320;
      } else if (zh.contains(normQ) ||
          zh.contains(effectiveQ) ||
          (s.isMtr && zhMtrStripped.length >= 2 && zh.contains(zhMtrStripped)) ||
          en.contains(expandedQ) ||
          (compactQ.length >= 3 && enCompact.contains(compactQ))) {
        score = 170;
      } else if (tokens.length > 1 &&
          tokens.every((t) => en.contains(t) || zh.contains(t))) {
        score = 140;
      } else if (routeStopHits.contains(s.idx)) {
        score = 120;
      }

      if (score > 0) {
        if (s.isMtr) score += 70;
        score += min(40, stopToRoutes[s.idx].length);
        matched.add((s, score));
      }
    }

    matched.sort((a, b) => b.$2.compareTo(a.$2));
    // Separate exact MTR station matches (score >= 520) so searching "Mong Kok" or "TST"
    // surfaces the MTR station immediately alongside matching landmarks
    final topExactStops = matched
        .where((e) => e.$2 >= 520)
        .take(4)
        .map((e) => TransitPlace.fromDbStop(
              e.$1,
              routePreview: routePreviewForStop(e.$1.idx),
            ))
        .toList();
    final topExactIds = topExactStops.map((e) => e.id).toSet();
    final restStops = matched
        .where((e) => !topExactIds.contains('stop-${e.$1.stopId}'))
        .take(max(10, limit - landmarkHits.length - topExactStops.length))
        .map((e) => TransitPlace.fromDbStop(
              e.$1,
              routePreview: routePreviewForStop(e.$1.idx),
            ))
        .toList();
    return [...topExactStops, ...landmarkHits, ...restStops];
  }

  /// Helper to find a default MTR station by code (e.g. 'SHT', 'CEN')
  TransitPlace? getStopPlaceById(String stopId) {
    final idx = stopIdToIdx[stopId];
    if (idx == null) return null;
    return TransitPlace.fromDbStop(
      stops[idx],
      routePreview: routePreviewForStop(idx),
    );
  }

  /// Display name for a route (e.g. "東鐵綫" for MTR, "258D" for bus/GMB)
  String routeDisplayName(DbRoute r) {
    if (r.mode == TransportMode.mtr) {
      return mtrLineNames[r.routeNo] ?? r.routeNo;
    }
    return r.routeNo;
  }

  /// Search all 3,283 real HK routes (KMB, CTB, MTR, LWB, GMB) by route number,
  /// origin/destination, or MTR Chinese line name
  List<DbRoute> searchRoutes(
    String query, {
    TransportMode? modeFilter,
    int limit = 100,
  }) {
    final q = query.trim().toLowerCase();
    final scored = <(DbRoute, int)>[];

    bool matchesMode(DbRoute r) {
      if (modeFilter == null) return true;
      if (modeFilter == TransportMode.kmb && r.mode == TransportMode.kmbCtb) {
        return true;
      }
      if (modeFilter == TransportMode.ctb && r.mode == TransportMode.kmbCtb) {
        return true;
      }
      return r.mode == modeFilter;
    }

    for (final r in routes) {
      if (!matchesMode(r)) continue;
      final rNo = r.routeNo.toLowerCase();
      final disp = routeDisplayName(r).toLowerCase();
      final orig = r.origZh.toLowerCase();
      final dest = r.destZh.toLowerCase();

      if (q.isEmpty) {
        // Prioritize MTR + main serviceType=1 routes
        int base = r.mode == TransportMode.mtr
            ? 500
            : (r.serviceType == '1' ? 100 : 10);
        scored.add((r, base));
        continue;
      }

      int score = 0;
      if (rNo == q || disp == q) {
        score = 1000;
      } else if (rNo.startsWith(q) || disp.startsWith(q)) {
        score = 600;
      } else if (rNo.contains(q) || disp.contains(q)) {
        score = 350;
      } else if (orig.contains(q) || dest.contains(q)) {
        score = 200;
      }

      if (score > 0) {
        if (r.serviceType == '1') score += 40;
        if (r.mode == TransportMode.mtr) score += 30;
        scored.add((r, score));
      }
    }

    scored.sort((a, b) {
      if (b.$2 != a.$2) return b.$2.compareTo(a.$2);
      return a.$1.routeNo.compareTo(b.$1.routeNo);
    });
    return scored.take(limit).map((e) => e.$1).toList();
  }

  /// All real routes passing through a given stop index
  List<DbRoute> getRoutesForStop(int stopIdx) {
    final seen = <String>{};
    final out = <DbRoute>[];
    for (final rIdx in stopToRoutes[stopIdx]) {
      final r = routes[rIdx];
      final key = '${r.mode.name}|${r.routeNo}|${r.destZh}';
      if (seen.add(key)) out.add(r);
    }
    return out;
  }

  /// Find all stops and deduplicated routes within [radiusMeters] of (lat, lng)
  ({List<(DbStop stop, double distM)> nearbyStops, List<(DbRoute route, DbStop nearestStop, double distM)> nearbyRoutes})
      findStopsAndRoutesInRadius(
    double lat,
    double lng,
    double radiusMeters, {
    Set<TransportMode>? enabledModes,
  }) {
    final raw = findNearbyStops(lat, lng, radiusMeters);
    final stopsRes = <(DbStop, double)>[];
    final routeMap = <String, (DbRoute, DbStop, double)>{};

    bool modeOk(TransportMode m) {
      if (enabledModes == null || enabledModes.isEmpty) return true;
      if (m == TransportMode.kmbCtb) {
        return enabledModes.contains(TransportMode.kmb) ||
            enabledModes.contains(TransportMode.ctb);
      }
      return enabledModes.contains(m);
    }

    for (final item in raw) {
      final s = stops[item.$1];
      final d = item.$2;
      bool stopHasAllowedMode = false;
      for (final rIdx in stopToRoutes[s.idx]) {
        final r = routes[rIdx];
        if (!modeOk(r.mode)) continue;
        stopHasAllowedMode = true;
        final key = '${r.mode.name}|${r.routeNo}|${r.destZh}';
        final existing = routeMap[key];
        if (existing == null || d < existing.$3) {
          routeMap[key] = (r, s, d);
        }
      }
      if (stopHasAllowedMode) {
        stopsRes.add((s, d));
      }
    }

    final routesRes = routeMap.values.toList()
      ..sort((a, b) => a.$3.compareTo(b.$3));

    return (nearbyStops: stopsRes, nearbyRoutes: routesRes);
  }

  /// Official KMB/LWB BBI partners for a given directional routeIdx
  List<(DbRoute targetRoute, String ruleCode)> getBbiPartners(
    int routeIdx, {
    int limit = 40,
  }) {
    final map = kmbBbi[routeIdx];
    if (map == null || map.isEmpty) return [];
    final seen = <String>{};
    final out = <(DbRoute, String)>[];
    for (final entry in map.entries) {
      if (entry.key < 0 || entry.key >= routes.length) continue;
      final r2 = routes[entry.key];
      final key = '${r2.routeNo}|${r2.destZh}';
      if (seen.add(key)) {
        out.add((r2, entry.value));
      }
      if (out.length >= limit) break;
    }
    return out;
  }

  /// Find the opposite-direction counterpart of [r] (e.g. KMB 1 O <-> I, MTR EAL 金鐘<->羅湖).
  /// Returns null for circular routes or unidirectional special departures.
  DbRoute? findOppositeRoute(DbRoute r) {
    if (r.isCircular) return null;

    // 1. Exact GTFS route group match with opposite bound (works accurately for KMB/CTB/LWB/GMB/joint)
    if (r.gtfsId.isNotEmpty) {
      DbRoute? fallback;
      for (final cand in routes) {
        if (cand.idx == r.idx) continue;
        if (cand.opCode == r.opCode &&
            cand.routeNo == r.routeNo &&
            cand.gtfsId == r.gtfsId &&
            cand.bound != r.bound) {
          if (cand.serviceType == r.serviceType) return cand;
          fallback ??= cand;
        }
      }
      if (fallback != null) return fallback;
    }

    // 2. Exact swapped origin <-> destination (ideal for MTR branches like 金鐘<->落馬洲, 調景嶺<->康城)
    for (final cand in routes) {
      if (cand.idx == r.idx) continue;
      if (cand.opCode == r.opCode &&
          cand.routeNo == r.routeNo &&
          cand.origZh == r.destZh &&
          cand.destZh == r.origZh) {
        if (cand.serviceType == r.serviceType) return cand;
      }
    }
    for (final cand in routes) {
      if (cand.idx == r.idx) continue;
      if (cand.opCode == r.opCode &&
          cand.routeNo == r.routeNo &&
          cand.origZh == r.destZh &&
          cand.destZh == r.origZh) {
        return cand;
      }
    }

    // 3. Unique opposite bound within same opCode + routeNo + serviceType
    final boundMatches = routes
        .where((cand) =>
            cand.idx != r.idx &&
            cand.opCode == r.opCode &&
            cand.routeNo == r.routeNo &&
            cand.serviceType == r.serviceType &&
            cand.bound != r.bound)
        .toList();
    if (boundMatches.length == 1) return boundMatches.first;

    return null;
  }
}
