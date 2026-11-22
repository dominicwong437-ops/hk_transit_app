import 'dart:math';
import '../models/transit_models.dart';
import '../services/hot_update_service.dart';
import '../services/transit_database.dart';
import 'mtr_exits_official.dart';

class MtrExitInfo {
  final String code;
  final double lat;
  final double lng;

  const MtrExitInfo({
    required this.code,
    required this.lat,
    required this.lng,
  });
}

class MtrInterchangeGuide {
  final int walkMinutes;
  final bool isCrossPlatform;

  const MtrInterchangeGuide({
    required this.walkMinutes,
    this.isCrossPlatform = false,
  });
}

class RealisticWalkEstimate {
  final int walkMeters; // Realistic street-path distance in meters
  final int minutes; // Realistic HK walking duration (crowds, lights, slopes)
  final bool hasSlope;
  final bool isCrowdedArea;
  final String detailNote;

  const RealisticWalkEstimate({
    required this.walkMeters,
    required this.minutes,
    required this.hasSlope,
    required this.isCrowdedArea,
    required this.detailNote,
  });
}

/// Realistic Hong Kong walking estimator & official LandsD MTR exit + interchange durations.
class MtrGuideData {
  /// Deep / multi-level MTR stations where platform <-> exit access takes extra time (minutes)
  static const Map<String, double> deepStationExtraMin = {
    'ADM': 2.5, // 金鐘超級轉車站
    'HKU': 3.0, // 香港大學站（深層高速升降機）
    'SYP': 3.0, // 西營盤站（長通道及升降機）
    'HOM': 2.5, // 何文田站（多層扶手電梯）
    'EXC': 2.5, // 會展站
    'HOK': 2.0, // 香港站
    'CEN': 2.0, // 中環站
    'KOW': 2.0, // 九龍站
    'QUB': 2.5, // 鰂魚涌站
    'ETS': 2.0, // 尖東站
  };

  /// Ground / elevated stations with quick concourse-to-platform access (~1 min)
  static const Set<String> surfaceOrElevatedStations = {
    'SHT', 'FOT', 'UNI', 'TAP', 'TWO', 'FAN', 'SHS', 'LOW', 'TAW',
    'KOB', 'NTK', 'KWT', 'KOT', 'HFC', 'CHW', 'TIS', 'YUL', 'LOP',
    'TUM', 'SIH', 'KSR', 'TWW', 'TSW', 'TSY', 'SUN', 'TUC', 'DIS',
    'KWF', 'KWH', 'LAK', 'MKK', 'CTW', 'STW', 'CIO', 'SHM',
    'TSH', 'HEO', 'MOS', 'WKS', 'HIK', 'OCP', 'WCH',
  };

  /// Real station-specific MTR interchange walking times.
  static MtrInterchangeGuide lookupInterchange(
    String stationCode,
    String fromLine,
    String toLine,
  ) {
    final pair = [fromLine, toLine]..sort();
    final key = '$stationCode|${pair[0]}-${pair[1]}';
    final specific = _interchanges[key];
    if (specific != null) return specific;

    if ((stationCode == 'CEN' && (toLine == 'TCL' || toLine == 'AEL')) ||
        (stationCode == 'HOK' && (toLine == 'ISL' || toLine == 'TWL'))) {
      return const MtrInterchangeGuide(walkMinutes: 7);
    }
    if ((stationCode == 'TST' && toLine == 'TML') ||
        (stationCode == 'ETS' && toLine == 'TWL')) {
      return const MtrInterchangeGuide(walkMinutes: 7);
    }
    return const MtrInterchangeGuide(walkMinutes: 4);
  }

  static const Map<String, MtrInterchangeGuide> _interchanges = {
    'ADM|ISL-TWL': MtrInterchangeGuide(walkMinutes: 2, isCrossPlatform: true),
    'ADM|EAL-TWL': MtrInterchangeGuide(walkMinutes: 5),
    'ADM|EAL-ISL': MtrInterchangeGuide(walkMinutes: 5),
    'ADM|SIL-TWL': MtrInterchangeGuide(walkMinutes: 5),
    'ADM|ISL-SIL': MtrInterchangeGuide(walkMinutes: 5),
    'ADM|EAL-SIL': MtrInterchangeGuide(walkMinutes: 4),
    'CEN|ISL-TWL': MtrInterchangeGuide(walkMinutes: 4),
    'MOK|KTL-TWL': MtrInterchangeGuide(walkMinutes: 2, isCrossPlatform: true),
    'PRE|KTL-TWL': MtrInterchangeGuide(walkMinutes: 2, isCrossPlatform: true),
    'YMT|KTL-TWL': MtrInterchangeGuide(walkMinutes: 3),
    'LAK|TCL-TWL': MtrInterchangeGuide(walkMinutes: 2, isCrossPlatform: true),
    'MEF|TML-TWL': MtrInterchangeGuide(walkMinutes: 5),
    'NAC|TCL-TML': MtrInterchangeGuide(walkMinutes: 3),
    'KOT|EAL-KTL': MtrInterchangeGuide(walkMinutes: 5),
    'TAW|EAL-TML': MtrInterchangeGuide(walkMinutes: 4),
    'HUH|EAL-TML': MtrInterchangeGuide(walkMinutes: 4),
    'HOM|KTL-TML': MtrInterchangeGuide(walkMinutes: 5),
    'DIH|KTL-TML': MtrInterchangeGuide(walkMinutes: 4),
    'NOP|ISL-TKL': MtrInterchangeGuide(walkMinutes: 2, isCrossPlatform: true),
    'QUB|ISL-TKL': MtrInterchangeGuide(walkMinutes: 4),
    'YAT|KTL-TKL': MtrInterchangeGuide(walkMinutes: 2, isCrossPlatform: true),
    'TIK|KTL-TKL': MtrInterchangeGuide(walkMinutes: 2, isCrossPlatform: true),
    'SUN|DRL-TCL': MtrInterchangeGuide(walkMinutes: 2),
  };

  /// Find the genuinely closest official Hong Kong Lands Department MTR exit
  /// across ALL 96 MTR stations (593 surveyed street-level exits!).
  static (MtrExitInfo exit, double distM)? nearestExitTo(
    String stationCode,
    double targetLat,
    double targetLng,
  ) {
    final exits = kOfficialMtrExits[stationCode];
    if (exits == null || exits.isEmpty) return null;
    OfficialMtrExit best = exits.first;
    double bestD = TransitDatabase.distanceMeters(
      targetLat,
      targetLng,
      best.lat,
      best.lng,
    );
    for (int i = 1; i < exits.length; i++) {
      final ex = exits[i];
      final d = TransitDatabase.distanceMeters(
        targetLat,
        targetLng,
        ex.lat,
        ex.lng,
      );
      if (d < bestD) {
        bestD = d;
        best = ex;
      }
    }
    return (
      MtrExitInfo(code: best.code, lat: best.lat, lng: best.lng),
      bestD,
    );
  }

  /// Distance from a point to an MTR station using the closest official exit
  static double distanceToMtrExitOrStop(
    DbStop mtrStop,
    double lat,
    double lng,
  ) {
    final nearest = nearestExitTo(mtrStop.stopId, lat, lng);
    if (nearest != null) return nearest.$2;
    return TransitDatabase.distanceMeters(lat, lng, mtrStop.lat, mtrStop.lng);
  }

  /// Detect whether a Hong Kong coordinate is in a known hillside / slope area
  static bool _isHillsideArea(double lat, double lng) {
    if (lat >= 22.260 && lat <= 22.283 && lng >= 114.128 && lng <= 114.162) {
      if (lat < 22.279) return true;
    }
    if (lat >= 22.266 && lat <= 22.285 && lng >= 114.175 && lng <= 114.208) {
      if (lat < 22.277 || (lng > 114.195 && lat < 22.286)) return true;
    }
    if (lat >= 22.262 && lat <= 22.272 && lng >= 114.230 && lng <= 114.245) {
      return true;
    }
    if (lat >= 22.306 && lat <= 22.321 && lng >= 114.173 && lng <= 114.186) {
      return true;
    }
    if (lat >= 22.316 && lat <= 22.328 && lng >= 114.222 && lng <= 114.240) {
      return true;
    }
    if (lat >= 22.345 && lat <= 22.356 && lng >= 114.196 && lng <= 114.208) {
      return true;
    }
    if (lat >= 22.332 && lat <= 22.342 && lng >= 114.260 && lng <= 114.270) {
      return true;
    }
    return false;
  }

  /// Detect busy crowded Hong Kong urban pavement cores
  static bool _isCrowdedUrbanCore(double lat, double lng) {
    if (lat >= 22.294 && lat <= 22.325 && lng >= 114.166 && lng <= 114.177) {
      return true;
    }
    if (lat >= 22.276 && lat <= 22.286 && lng >= 114.152 && lng <= 114.188) {
      return true;
    }
    if (lat >= 22.328 && lat <= 22.335 && lng >= 114.158 && lng <= 114.166) {
      return true;
    }
    if (lat >= 22.309 && lat <= 22.316 && lng >= 114.222 && lng <= 114.230) {
      return true;
    }
    return false;
  }

  /// Calibrated realistic Hong Kong pedestrian walking estimator:
  /// - Uses exact surveyed exit coordinates when walking to/from MTR
  /// - Realistic street detour & crowded urban walking speed (60-68 m/min)
  /// - Traffic light wait only when distance >= 110m (avoids over-inflating short exit walks!)
  /// - Hillside slope effort (+20% + 0.8 min)
  /// - Station platform access time calibrated by station depth (1.0m surface, 1.5m underground, 2.5-3.0m deep)
  static RealisticWalkEstimate estimateHkWalk({
    required double fromLat,
    required double fromLng,
    required double toLat,
    required double toLng,
    double? overrideStraightMeters,
    String? mtrStationCode,
    bool badWeatherMode = false,
  }) {
    final straightM = overrideStraightMeters ??
        TransitDatabase.distanceMeters(fromLat, fromLng, toLat, toLng);
    final midLat = (fromLat + toLat) / 2;
    final midLng = (fromLng + toLng) / 2;

    final crowded = _isCrowdedUrbanCore(midLat, midLng);
    final slope = _isHillsideArea(fromLat, fromLng) || _isHillsideArea(toLat, toLng);

    // Street path detour factor (don't inflate very short <50m entrance walks)
    final detourFactor = straightM < 50 ? 1.05 : (crowded ? 1.24 : 1.18);
    final streetMeters = max(15, (straightM * detourFactor).round());

    // Realistic HK pedestrian speed in m/min
    final speedMPerMin = crowded ? 60.0 : 68.0;
    double rawMin = streetMeters / speedMPerMin;

    // Traffic lights / pedestrian crossing wait (only when actually crossing blocks)
    final crossingMin = streetMeters >= 350
        ? 1.5
        : (streetMeters >= 130 ? 0.8 : 0.0);
    rawMin += crossingMin;

    // Hillside / slope effort
    if (slope && streetMeters >= 80) {
      rawMin = rawMin * 1.20 + 0.8;
    }

    // Bad weather (heavy rain / extreme heat) outdoor walking penalty (+35%)
    if (badWeatherMode && streetMeters >= 60) {
      rawMin *= 1.35;
    }

    // Calibrated MTR exit <-> platform access time
    double stationExtra = 0.0;
    if (mtrStationCode != null) {
      if (deepStationExtraMin.containsKey(mtrStationCode)) {
        stationExtra = deepStationExtraMin[mtrStationCode]!;
      } else if (surfaceOrElevatedStations.contains(mtrStationCode)) {
        stationExtra = 1.0;
      } else {
        stationExtra = 1.5;
      }
      rawMin += stationExtra;
    }

    final totalMin = max(1, rawMin.round());

    final tags = <String>[];
    if (crossingMin >= 0.8) tags.add(crowded ? '繁忙路段/過馬路' : '含過馬路');
    if (slope && streetMeters >= 80) tags.add('含斜路');
    if (stationExtra >= 2.5) tags.add('含深層月台上落');
    final tagStr = tags.isNotEmpty ? '（${tags.join(" · ")}）' : '';

    return RealisticWalkEstimate(
      walkMeters: streetMeters,
      minutes: totalMin,
      hasSlope: slope,
      isCrowdedArea: crowded,
      detailNote: '實際步行約 $streetMeters 米 · 約 $totalMin 分鐘$tagStr',
    );
  }
}
