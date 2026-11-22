import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/transit_models.dart';
import 'app_prefs.dart';
import 'transit_database.dart';

class _CachedEta {
  final List<EtaEntry> data;
  final DateTime fetchedAt;
  const _CachedEta(this.data, this.fetchedAt);
}

class _CachedPlaces {
  final List<TransitPlace> data;
  final DateTime fetchedAt;
  const _CachedPlaces(this.data, this.fetchedAt);
}

/// Official Hong Kong Government Open Data (DATA.GOV.HK) Real-Time API Client
/// with connection reuse, TTL caching, and automatic KMB+CTB Joint-Route ETA merging.
class HkGovApi {
  static const Duration _timeout = Duration(seconds: 6);
  static final http.Client _client = http.Client();
  static final Map<String, _CachedEta> _etaCache = {};
  static final Map<String, _CachedPlaces> _addrCache = {};

  /// Session cache of CTB & KMB route-stop IDs for joint KMB+CTB pairing:
  /// key: "ctb|$route|$dirName" or "kmb|$route|$dirName|$serviceType" -> List<String> stopIds
  static final Map<String, List<String>> _routeStopsCache = {};

  /// Session cache of resolved paired stop:
  /// key: "$route|$primaryStopId|$bound" -> (pairedStopId, pairedDir)
  static final Map<String, (String stopId, String dir)?> _jointPairCache = {};

  static Duration get _etaTtl => AppPrefs.instance.ecoDataSaver
      ? const Duration(seconds: 60)
      : const Duration(seconds: 30);

  /// Live KMB / LWB / Joint KMB+CTB ETA for exact stop + route + serviceType
  static Future<List<EtaEntry>> fetchKmbRouteStopEta({
    required String stopId,
    required String route,
    required String serviceType,
    String? bound,
    String? operatorTag,
    bool forceRefresh = false,
  }) async {
    final cacheKey = 'kmb|$stopId|$route|$serviceType|${bound ?? ""}|${operatorTag ?? ""}';
    if (!forceRefresh) {
      final hit = _etaCache[cacheKey];
      if (hit != null && DateTime.now().difference(hit.fetchedAt) < _etaTtl) {
        return hit.data;
      }
    }
    try {
      final uri = Uri.parse(
        'https://data.etabus.gov.hk/v1/transport/kmb/eta/$stopId/$route/$serviceType',
      );
      final resp = await _client.get(uri).timeout(_timeout);
      if (resp.statusCode != 200) return [];
      final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
      final data = decoded['data'] as List<dynamic>? ?? [];
      final now = DateTime.now();
      final etas = <EtaEntry>[];

      for (final item in data) {
        final m = item as Map<String, dynamic>;
        final dir = (m['dir'] ?? '').toString();
        if (bound != null && bound.isNotEmpty && dir.isNotEmpty && dir != bound) {
          continue;
        }
        final etaStr = m['eta']?.toString();
        if (etaStr == null || etaStr.isEmpty) continue;
        final dt = DateTime.tryParse(etaStr);
        if (dt == null) continue;
        final diffMin = dt.difference(now).inMinutes;
        if (diffMin >= 0 && diffMin <= 90) {
          etas.add(EtaEntry(
            minutes: diffMin,
            remark: (m['rmk_tc'] ?? '').toString(),
            operatorTag: operatorTag,
            isLive: true,
          ));
        }
      }
      etas.sort((a, b) => a.minutes.compareTo(b.minutes));
      final out = etas.take(4).toList();
      _etaCache[cacheKey] = _CachedEta(out, DateTime.now());
      return out;
    } catch (_) {
      return [];
    }
  }

  /// Live Citybus ETA from rt.data.gov.hk/v2/transport/citybus/eta/CTB/{stop}/{route}
  static Future<List<EtaEntry>> fetchCitybusEta({
    required String stopId,
    required String route,
    String? bound,
    String? operatorTag,
    bool forceRefresh = false,
  }) async {
    final cacheKey = 'ctb|$stopId|$route|${bound ?? ""}|${operatorTag ?? ""}';
    if (!forceRefresh) {
      final hit = _etaCache[cacheKey];
      if (hit != null && DateTime.now().difference(hit.fetchedAt) < _etaTtl) {
        return hit.data;
      }
    }
    try {
      final uri = Uri.parse(
        'https://rt.data.gov.hk/v2/transport/citybus/eta/CTB/$stopId/$route',
      );
      final resp = await _client.get(uri).timeout(_timeout);
      if (resp.statusCode != 200) return [];
      final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
      final data = decoded['data'] as List<dynamic>? ?? [];
      final now = DateTime.now();
      final etas = <EtaEntry>[];

      for (final item in data) {
        final m = item as Map<String, dynamic>;
        final dir = (m['dir'] ?? '').toString();
        if (bound != null && bound.isNotEmpty && dir.isNotEmpty && dir != bound) {
          continue;
        }
        final etaStr = m['eta']?.toString();
        if (etaStr == null || etaStr.isEmpty) continue;
        final dt = DateTime.tryParse(etaStr);
        if (dt == null) continue;
        final diffMin = dt.difference(now).inMinutes;
        if (diffMin >= 0 && diffMin <= 90) {
          etas.add(EtaEntry(
            minutes: diffMin,
            remark: (m['rmk_tc'] ?? '').toString(),
            operatorTag: operatorTag,
            isLive: true,
          ));
        }
      }
      etas.sort((a, b) => a.minutes.compareTo(b.minutes));
      final out = etas.take(4).toList();
      _etaCache[cacheKey] = _CachedEta(out, DateTime.now());
      return out;
    } catch (_) {
      return [];
    }
  }

  /// Helper: fetch & cache CTB route-stop list for a route + direction ('outbound' or 'inbound')
  static Future<List<String>> _fetchCtbRouteStops(String route, String dirName) async {
    final k = 'ctb|$route|$dirName';
    final cached = _routeStopsCache[k];
    if (cached != null) return cached;
    try {
      final uri = Uri.parse(
        'https://rt.data.gov.hk/v2/transport/citybus/route-stop/CTB/$route/$dirName',
      );
      final resp = await _client.get(uri).timeout(_timeout);
      if (resp.statusCode != 200) return const [];
      final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
      final data = decoded['data'] as List<dynamic>? ?? [];
      final ids = data
          .map((e) => ((e as Map<String, dynamic>)['stop'] ?? '').toString())
          .where((id) => id.isNotEmpty)
          .toList();
      _routeStopsCache[k] = ids;
      return ids;
    } catch (_) {
      return const [];
    }
  }

  /// Helper: fetch & cache KMB route-stop list for a route + direction ('outbound' or 'inbound')
  static Future<List<String>> _fetchKmbRouteStops(
    String route,
    String dirName,
    String serviceType,
  ) async {
    final k = 'kmb|$route|$dirName|$serviceType';
    final cached = _routeStopsCache[k];
    if (cached != null) return cached;
    try {
      final uri = Uri.parse(
        'https://data.etabus.gov.hk/v1/transport/kmb/route-stop/$route/$dirName/$serviceType',
      );
      final resp = await _client.get(uri).timeout(_timeout);
      if (resp.statusCode != 200) return const [];
      final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
      final data = decoded['data'] as List<dynamic>? ?? [];
      final ids = data
          .map((e) => ((e as Map<String, dynamic>)['stop'] ?? '').toString())
          .where((id) => id.isNotEmpty)
          .toList();
      _routeStopsCache[k] = ids;
      return ids;
    } catch (_) {
      return const [];
    }
  }

  /// Resolve the paired operator's stop ID + direction for a joint KMB+CTB route!
  /// Handles HK's common KMB 'I' <-> CTB 'O' direction inversion by comparing
  /// the route's terminus coordinates AND matching the nearest stop within 140m.
  static Future<(String stopId, String dir)?> _resolvePairedJointStop({
    required String route,
    required String primaryStopId,
    required bool primaryIsKmb,
    required String bound,
    int? routeIdx,
    int? stopIdx,
  }) async {
    final cacheKey = '$route|$primaryStopId|$bound';
    if (_jointPairCache.containsKey(cacheKey)) {
      return _jointPairCache[cacheKey];
    }

    final db = TransitDatabase.instance;
    if (!db.isLoaded) return null;

    final resolvedStopIdx = stopIdx ?? db.stopIdToIdx[primaryStopId];
    if (resolvedStopIdx == null) return null;
    final pStop = db.stops[resolvedStopIdx];

    DbStop? routeDestStop;
    if (routeIdx != null && routeIdx >= 0 && routeIdx < db.routes.length) {
      final r = db.routes[routeIdx];
      if (r.stopIndices.isNotEmpty) {
        routeDestStop = db.stops[r.stopIndices.last];
      }
    }

    final lists = primaryIsKmb
        ? await Future.wait([
            _fetchCtbRouteStops(route, 'outbound'),
            _fetchCtbRouteStops(route, 'inbound'),
          ])
        : await Future.wait([
            _fetchKmbRouteStops(route, 'outbound', '1'),
            _fetchKmbRouteStops(route, 'inbound', '1'),
          ]);

    final candidates = <(String dirCode, List<String> ids)>[
      ('O', lists[0]),
      ('I', lists[1]),
    ];

    // Pick direction whose terminus best matches our DbRoute's destination stop (if known)
    double bestScore = 1e12;
    (String stopId, String dir)? bestPair;

    for (final cand in candidates) {
      final dirCode = cand.$1;
      final ids = cand.$2;
      if (ids.isEmpty) continue;

      double dirPenalty = 0.0;
      if (routeDestStop != null) {
        final lastIdx = db.stopIdToIdx[ids.last];
        if (lastIdx != null) {
          final lastS = db.stops[lastIdx];
          final termDist = TransitDatabase.distanceMeters(
            lastS.lat,
            lastS.lng,
            routeDestStop.lat,
            routeDestStop.lng,
          );
          // Same direction terminus is usually < 500m; opposite direction is > 2000m
          dirPenalty = termDist * 0.25;
        }
      }

      for (final cid in ids) {
        final cIdx = db.stopIdToIdx[cid];
        if (cIdx == null) continue;
        final cStop = db.stops[cIdx];
        final d = TransitDatabase.distanceMeters(
          pStop.lat,
          pStop.lng,
          cStop.lat,
          cStop.lng,
        );
        if (d <= 140.0) {
          final score = d + dirPenalty;
          if (score < bestScore) {
            bestScore = score;
            bestPair = (cid, dirCode);
          }
        }
      }
    }

    _jointPairCache[cacheKey] = bestPair;
    return bestPair;
  }

  /// Merge and sort KMB + CTB ETAs chronologically for joint-operated cross-harbour routes
  static List<EtaEntry> mergeAndSortJointEtas(
    List<EtaEntry> kmbEtas,
    List<EtaEntry> ctbEtas, {
    int maxResults = 5,
  }) {
    final merged = <EtaEntry>[...kmbEtas, ...ctbEtas];
    merged.sort((a, b) => a.minutes.compareTo(b.minutes));

    // Deduplicate identical (operatorTag, minutes) entries
    final deduped = <EtaEntry>[];
    final seen = <String>{};
    for (final e in merged) {
      final k = '${e.operatorTag ?? ""}|${e.minutes}';
      if (seen.add(k)) {
        deduped.add(e);
        if (deduped.length >= maxResults) break;
      }
    }
    return deduped;
  }

  /// Live Green Minibus (GMB) ETA from data.etagmb.gov.hk/eta/route-stop/{routeId}/{stopId}
  static Future<List<EtaEntry>> fetchGmbRouteStopEta({
    required String gtfsId,
    required String stopId,
    bool forceRefresh = false,
  }) async {
    final cacheKey = 'gmb|$gtfsId|$stopId';
    if (!forceRefresh) {
      final hit = _etaCache[cacheKey];
      if (hit != null && DateTime.now().difference(hit.fetchedAt) < _etaTtl) {
        return hit.data;
      }
    }
    try {
      final uri = Uri.parse(
        'https://data.etagmb.gov.hk/eta/route-stop/$gtfsId/$stopId',
      );
      final resp = await _client.get(uri).timeout(_timeout);
      if (resp.statusCode != 200) return [];
      final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
      final data = decoded['data'] as List<dynamic>? ?? [];
      final etas = <EtaEntry>[];

      for (final seqBlock in data) {
        final sb = seqBlock as Map<String, dynamic>;
        if (sb['enabled'] == false) continue;
        final etaList = sb['eta'] as List<dynamic>? ?? [];
        for (final e in etaList) {
          final em = e as Map<String, dynamic>;
          final diff = int.tryParse((em['diff'] ?? '').toString());
          if (diff != null && diff >= 0 && diff <= 90) {
            etas.add(EtaEntry(
              minutes: diff,
              remark: (em['remarks_tc'] ?? '').toString(),
              isLive: true,
            ));
          }
        }
      }
      etas.sort((a, b) => a.minutes.compareTo(b.minutes));
      final out = etas.take(3).toList();
      _etaCache[cacheKey] = _CachedEta(out, DateTime.now());
      return out;
    } catch (_) {
      return [];
    }
  }

  /// Live MTR Next Train ETA from rt.data.gov.hk/v1/transport/mtr/getSchedule.php
  static Future<List<EtaEntry>> fetchMtrSchedule({
    required String line,
    required String sta,
    String? bound,
    bool forceRefresh = false,
  }) async {
    final cacheKey = 'mtr|$line|$sta|${bound ?? ""}';
    if (!forceRefresh) {
      final hit = _etaCache[cacheKey];
      if (hit != null && DateTime.now().difference(hit.fetchedAt) < _etaTtl) {
        return hit.data;
      }
    }
    try {
      final uri = Uri.parse(
        'https://rt.data.gov.hk/v1/transport/mtr/getSchedule.php?line=$line&sta=$sta',
      );
      final resp = await _client.get(uri).timeout(_timeout);
      if (resp.statusCode != 200) return [];
      final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
      final dataMap = decoded['data'] as Map<String, dynamic>?;
      final staData = dataMap?['$line-$sta'] as Map<String, dynamic>?;
      if (staData == null) return [];

      final trains = <dynamic>[];
      if (bound != null && bound.contains('UT')) {
        trains.addAll(staData['UP'] as List<dynamic>? ?? []);
      } else if (bound != null && bound.contains('DT')) {
        trains.addAll(staData['DOWN'] as List<dynamic>? ?? []);
      }
      if (trains.isEmpty) {
        trains.addAll(staData['UP'] as List<dynamic>? ?? []);
        trains.addAll(staData['DOWN'] as List<dynamic>? ?? []);
      }

      final etas = <EtaEntry>[];
      for (final t in trains) {
        final m = t as Map<String, dynamic>;
        final ttnt = int.tryParse((m['ttnt'] ?? '').toString());
        if (ttnt != null && ttnt >= 0) {
          etas.add(EtaEntry(
            minutes: ttnt,
            remark: '月台 ${m['plat'] ?? ''}',
            isLive: true,
          ));
        }
      }
      etas.sort((a, b) => a.minutes.compareTo(b.minutes));
      final out = etas.take(3).toList();
      _etaCache[cacheKey] = _CachedEta(out, DateTime.now());
      return out;
    } catch (_) {
      return [];
    }
  }

  /// Fetch real live ETA for any RouteLeg using its exact DATA.GOV.HK IDs.
  /// For Joint KMB+CTB cross-harbour routes (e.g. 101, 104, 118, 182, 681, 905),
  /// automatically fetches BOTH KMB and CTB ETAs in parallel, merges, and sorts!
  static Future<List<EtaEntry>> fetchEtaForLeg(
    RouteLeg leg, {
    bool forceRefresh = false,
  }) async {
    if (leg.mode == TransportMode.walk || leg.mode == TransportMode.redVan) {
      return [];
    }

    if (leg.mode == TransportMode.mtr &&
        leg.mtrLine != null &&
        leg.mtrFromSta != null) {
      return fetchMtrSchedule(
        line: leg.mtrLine!,
        sta: leg.mtrFromSta!,
        bound: leg.bound,
        forceRefresh: forceRefresh,
      );
    }

    // Joint KMB + CTB cross-harbour route: fetch BOTH operators and merge chronologically!
    if (leg.mode == TransportMode.kmbCtb && leg.stopId != null) {
      final isKmbPrimary = leg.stopId!.length == 16;
      final paired = await _resolvePairedJointStop(
        route: leg.routeNo,
        primaryStopId: leg.stopId!,
        primaryIsKmb: isKmbPrimary,
        bound: leg.bound ?? '',
        routeIdx: leg.routeIdx,
        stopIdx: leg.stopIdx,
      );

      final kmbFuture = isKmbPrimary
          ? fetchKmbRouteStopEta(
              stopId: leg.stopId!,
              route: leg.routeNo,
              serviceType: leg.serviceType ?? '1',
              bound: leg.bound,
              operatorTag: '九巴',
              forceRefresh: forceRefresh,
            )
          : (paired != null
              ? fetchKmbRouteStopEta(
                  stopId: paired.$1,
                  route: leg.routeNo,
                  serviceType: '1',
                  bound: paired.$2,
                  operatorTag: '九巴',
                  forceRefresh: forceRefresh,
                )
              : Future.value(const <EtaEntry>[]));

      final ctbFuture = !isKmbPrimary
          ? fetchCitybusEta(
              stopId: leg.stopId!,
              route: leg.routeNo,
              bound: leg.bound,
              operatorTag: '城巴',
              forceRefresh: forceRefresh,
            )
          : (paired != null
              ? fetchCitybusEta(
                  stopId: paired.$1,
                  route: leg.routeNo,
                  bound: paired.$2,
                  operatorTag: '城巴',
                  forceRefresh: forceRefresh,
                )
              : Future.value(const <EtaEntry>[]));

      final both = await Future.wait([kmbFuture, ctbFuture]);
      return mergeAndSortJointEtas(both[0], both[1], maxResults: 5);
    }

    if ((leg.mode == TransportMode.kmb || leg.mode == TransportMode.lwb) &&
        leg.stopId != null &&
        leg.stopId!.length == 16) {
      return fetchKmbRouteStopEta(
        stopId: leg.stopId!,
        route: leg.routeNo,
        serviceType: leg.serviceType ?? '1',
        bound: leg.bound,
        forceRefresh: forceRefresh,
      );
    }

    if (leg.mode == TransportMode.ctb &&
        leg.stopId != null &&
        leg.stopId!.length <= 8) {
      return fetchCitybusEta(
        stopId: leg.stopId!,
        route: leg.routeNo,
        bound: leg.bound,
        forceRefresh: forceRefresh,
      );
    }

    if (leg.mode == TransportMode.gmb &&
        leg.gtfsId != null &&
        leg.gtfsId!.isNotEmpty &&
        leg.stopId != null) {
      return fetchGmbRouteStopEta(
        gtfsId: leg.gtfsId!,
        stopId: leg.stopId!,
        forceRefresh: forceRefresh,
      );
    }

    return [];
  }

  /// Search any Hong Kong street/building/estate/landmark via OGCIO ALS + Nominatim HK
  static Future<List<TransitPlace>> searchHkAddress(String query) async {
    final trimmed = query.trim();
    if (trimmed.length < 2) return [];
    final key = trimmed.toLowerCase();
    final cached = _addrCache[key];
    if (cached != null &&
        DateTime.now().difference(cached.fetchedAt).inMinutes < 10) {
      return cached.data;
    }

    // 1. Try official HK Government OGCIO Address Lookup Service (ALS)
    try {
      final uri = Uri.https('www.als.ogcio.gov.hk', '/lookup', {
        'q': trimmed,
        'n': '8',
      });
      final resp = await _client
          .get(uri, headers: {'Accept': 'application/json'})
          .timeout(const Duration(seconds: 4));
      if (resp.statusCode == 200) {
        final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
        final list = decoded['SuggestedAddress'] as List<dynamic>? ?? [];
        final results = <TransitPlace>[];
        for (final item in list) {
          final addr = (item as Map<String, dynamic>)['Address'] as Map<String, dynamic>?;
          final premises = addr?['PremisesAddress'] as Map<String, dynamic>?;
          final geo = premises?['GeospatialInformation'] as Map<String, dynamic>?;
          final chi = premises?['ChiPremisesAddress'] as Map<String, dynamic>?;
          final eng = premises?['EngPremisesAddress'] as Map<String, dynamic>?;
          final lat = double.tryParse((geo?['Latitude'] ?? '').toString());
          final lng = double.tryParse((geo?['Longitude'] ?? '').toString());
          if (lat == null || lng == null) continue;
          final chiName = (chi?['BuildingName'] ??
                  chi?['ChiEstate']?['EstateName'] ??
                  chi?['ChiStreet']?['StreetName'] ??
                  '')
              .toString()
              .trim();
          final engName = (eng?['BuildingName'] ??
                  eng?['EngEstate']?['EstateName'] ??
                  eng?['EngStreet']?['StreetName'] ??
                  '')
              .toString()
              .trim();
          final nameZh = chiName.isNotEmpty
              ? chiName
              : (engName.isNotEmpty ? engName : trimmed);
          final distZh = (chi?['ChiDistrict']?['DcDistrict'] ??
                  eng?['EngDistrict']?['DcDistrict'] ??
                  '香港地址')
              .toString();
          results.add(TransitPlace(
            id: 'als-${lat.toStringAsFixed(4)}-${lng.toStringAsFixed(4)}',
            nameZh: nameZh,
            nameEn: engName,
            lat: lat,
            lng: lng,
            category: PlaceCategory.landmark,
            subtitle: engName.isNotEmpty && engName != nameZh
                ? '香港政府地址查詢 · $distZh · $engName'
                : '香港政府地址查詢 · $distZh',
          ));
        }
        if (results.isNotEmpty) {
          _addrCache[key] = _CachedPlaces(results, DateTime.now());
          return results;
        }
      }
    } catch (_) {}

    // 2. Fallback: OpenStreetMap Nominatim restricted to Hong Kong (countrycodes=hk)
    try {
      final isAscii = RegExp(r'^[\x00-\x7F]+$').hasMatch(trimmed);
      final uri = Uri.https('nominatim.openstreetmap.org', '/search', {
        'q': trimmed,
        'countrycodes': 'hk',
        'format': 'json',
        'accept-language': isAscii ? 'en,zh-HK' : 'zh-HK,en',
        'limit': '8',
      });
      final resp = await _client
          .get(uri, headers: {'User-Agent': 'HkTransitSmartPlanner/1.0'})
          .timeout(const Duration(seconds: 5));
      if (resp.statusCode == 200) {
        final list = jsonDecode(resp.body) as List<dynamic>? ?? [];
        final results = <TransitPlace>[];
        for (final item in list) {
          final m = item as Map<String, dynamic>;
          final lat = double.tryParse((m['lat'] ?? '').toString());
          final lng = double.tryParse((m['lon'] ?? '').toString());
          if (lat == null || lng == null) continue;
          final display = (m['display_name'] ?? '').toString();
          final shortName = (m['name'] ?? '').toString().isNotEmpty
              ? m['name'].toString()
              : display.split(',').first.trim();
          results.add(TransitPlace(
            id: 'osm-${m['place_id']}',
            nameZh: shortName,
            nameEn: isAscii ? shortName : '',
            lat: lat,
            lng: lng,
            category: PlaceCategory.landmark,
            subtitle: display,
          ));
        }
        _addrCache[key] = _CachedPlaces(results, DateTime.now());
        return results;
      }
    } catch (_) {}

    return [];
  }

  static final Map<String, int> _osrmWalkCache = {};

  /// Fetch real pedestrian walking minutes from OSRM foot routing API when straight distance > 150m
  /// across bridges/flyovers/harbour crossings. Returns null if offline or unreachable.
  static Future<int?> fetchOsrmWalkMinutes(
    double fromLat,
    double fromLng,
    double toLat,
    double toLng,
  ) async {
    final key =
        '${fromLat.toStringAsFixed(4)},${fromLng.toStringAsFixed(4)}->${toLat.toStringAsFixed(4)},${toLng.toStringAsFixed(4)}';
    if (_osrmWalkCache.containsKey(key)) return _osrmWalkCache[key];

    try {
      final url =
          'https://router.project-osrm.org/route/v1/foot/$fromLng,$fromLat;$toLng,$toLat?overview=false';
      final resp =
          await http.get(Uri.parse(url)).timeout(const Duration(seconds: 3));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final routes = data['routes'] as List<dynamic>?;
        if (routes != null && routes.isNotEmpty) {
          final durSec =
              ((routes.first as Map<String, dynamic>)['duration'] as num?)
                  ?.toDouble();
          if (durSec != null && durSec > 0) {
            final mins = (durSec / 60.0).ceil().clamp(1, 90);
            _osrmWalkCache[key] = mins;
            return mins;
          }
        }
      }
    } catch (_) {}
    return null;
  }
}
