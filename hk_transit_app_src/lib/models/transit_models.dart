import 'package:flutter/material.dart';

enum TransportMode { kmb, ctb, mtr, lwb, gmb, kmbCtb, redVan, walk }

extension TransportModeX on TransportMode {
  String get label {
    switch (this) {
      case TransportMode.kmb:
        return '九巴';
      case TransportMode.ctb:
        return '城巴';
      case TransportMode.mtr:
        return '港鐵';
      case TransportMode.lwb:
        return '龍運';
      case TransportMode.gmb:
        return '專線小巴';
      case TransportMode.kmbCtb:
        return '九巴/城巴';
      case TransportMode.redVan:
        return '紅 Van';
      case TransportMode.walk:
        return '步行';
    }
  }

  Color get color {
    switch (this) {
      case TransportMode.kmb:
        return const Color(0xFFDC2626);
      case TransportMode.ctb:
        return const Color(0xFFEAB308);
      case TransportMode.mtr:
        return const Color(0xFF9F1239);
      case TransportMode.lwb:
        return const Color(0xFFEA580C);
      case TransportMode.gmb:
        return const Color(0xFF15803D);
      case TransportMode.kmbCtb:
        return const Color(0xFFB91C1C);
      case TransportMode.redVan:
        return const Color(0xFFBE123C);
      case TransportMode.walk:
        return const Color(0xFF64748B);
    }
  }

  Color get textColor {
    return this == TransportMode.ctb ? const Color(0xFF1E293B) : Colors.white;
  }

  static TransportMode fromOpCode(int code) {
    switch (code) {
      case 0:
        return TransportMode.kmb;
      case 1:
        return TransportMode.ctb;
      case 2:
        return TransportMode.mtr;
      case 3:
        return TransportMode.lwb;
      case 4:
        return TransportMode.gmb;
      case 5:
        return TransportMode.kmbCtb;
      default:
        return TransportMode.kmb;
    }
  }
}

enum PassengerType { adult, elderly, student, child }

extension PassengerTypeX on PassengerType {
  String get label {
    switch (this) {
      case PassengerType.adult:
        return '成人';
      case PassengerType.elderly:
        return '長者/樂悠咭 (\$2)';
      case PassengerType.student:
        return '學生優惠';
      case PassengerType.child:
        return '小童半價';
    }
  }
}

enum PaymentMethod { octopus, ePayment }

extension PaymentMethodX on PaymentMethod {
  String get label {
    switch (this) {
      case PaymentMethod.octopus:
        return '八達通';
      case PaymentMethod.ePayment:
        return '電子支付 (e度嘟/信用卡)';
    }
  }

  String get shortLabel {
    switch (this) {
      case PaymentMethod.octopus:
        return '八達通';
      case PaymentMethod.ePayment:
        return '電子支付';
    }
  }
}

enum PlaceCategory { mtr, busStop, minibusStop, landmark }

extension PlaceCategoryX on PlaceCategory {
  String get label {
    switch (this) {
      case PlaceCategory.mtr:
        return '港鐵站';
      case PlaceCategory.busStop:
        return '巴士站';
      case PlaceCategory.minibusStop:
        return '小巴站';
      case PlaceCategory.landmark:
        return '地址/地標';
    }
  }
}

/// Real stop from official HK DATA.GOV.HK database (13,609 stops)
class DbStop {
  final int idx;
  final String stopId;
  final String nameZh;
  final String nameEn;
  final double lat;
  final double lng;
  final int mask; // KMB=1, CTB=2, MTR=4, LWB=8, GMB=16

  const DbStop({
    required this.idx,
    required this.stopId,
    required this.nameZh,
    required this.nameEn,
    required this.lat,
    required this.lng,
    required this.mask,
  });

  bool get isKmb => (mask & 1) != 0;
  bool get isCtb => (mask & 2) != 0;
  bool get isMtr => (mask & 4) != 0;
  bool get isLwb => (mask & 8) != 0;
  bool get isGmb => (mask & 16) != 0;

  PlaceCategory get primaryCategory {
    if (isMtr) return PlaceCategory.mtr;
    if (isGmb && !isKmb && !isCtb && !isLwb) return PlaceCategory.minibusStop;
    return PlaceCategory.busStop;
  }

  String get operatorSummary {
    final parts = <String>[];
    if (isMtr) parts.add('港鐵');
    if (isKmb) parts.add('九巴');
    if (isCtb) parts.add('城巴');
    if (isLwb) parts.add('龍運');
    if (isGmb) parts.add('專線小巴');
    return parts.join(' / ');
  }
}

/// Real directional route from official HK DATA.GOV.HK database (3,283 routes)
class DbRoute {
  final int idx;
  final int opCode;
  final TransportMode mode;
  final String routeNo;
  final String bound;
  final String serviceType;
  final String origZh;
  final String destZh;
  final int jtMin;
  final List<int> stopIndices;
  final List<double> fares;
  final String gtfsId;
  /// Compressed operating intervals: [dayMask, startMin, endMin]
  /// dayMask: bit 0 = Sun/PH, bit 1 = Mon, ..., bit 6 = Sat
  final List<List<int>> schedules;

  const DbRoute({
    required this.idx,
    required this.opCode,
    required this.mode,
    required this.routeNo,
    required this.bound,
    required this.serviceType,
    required this.origZh,
    required this.destZh,
    required this.jtMin,
    required this.stopIndices,
    required this.fares,
    required this.gtfsId,
    this.schedules = const [],
  });

  double fareAtPosition(int pos) {
    if (fares.isEmpty) return 0.0;
    if (fares.length == 1) return fares[0];
    if (pos >= 0 && pos < fares.length) return fares[pos];
    return fares.first;
  }

  bool get hasSectionFares {
    if (mode == TransportMode.mtr || fares.length <= 1) return false;
    final full = fares.first;
    return fares.any((f) => f > 0 && f < full - 0.05);
  }

  /// Checks whether this directional route is actually operating at [hkTime]
  /// (accounting for HK day-of-week, public holidays, overnight wrap, and mid-route boarding margin)
  bool isOperatingAt(
    DateTime hkTime,
    Set<String> holidays, {
    int boardGraceMin = 25,
  }) {
    if (schedules.isEmpty) return true;

    final yyyymmdd =
        '${hkTime.year}${hkTime.month.toString().padLeft(2, "0")}${hkTime.day.toString().padLeft(2, "0")}';
    final isHoliday = holidays.contains(yyyymmdd);
    // Dart weekday: Mon=1..Sat=6, Sun=7 -> our bit index: Sun/PH=0, Mon=1..Sat=6
    final dayBit = isHoliday ? 0 : (hkTime.weekday == 7 ? 0 : hkTime.weekday);
    final prevDayBit = (dayBit + 6) % 7;
    final curMin = hkTime.hour * 60 + hkTime.minute;

    for (final iv in schedules) {
      if (iv.length < 3) continue;
      final mask = iv[0];
      final startM = iv[1];
      final endM = iv[2] + boardGraceMin;

      // Same-day window (allow 15 min lead before first departure)
      if ((mask & (1 << dayBit)) != 0) {
        if (curMin >= startM - 15 && curMin <= endM) {
          return true;
        }
      }
      // Overnight wrap from previous day (e.g. 23:30..25:00 = 1410..1500 checked at 00:30 = 30)
      if (endM >= 1440 && (mask & (1 << prevDayBit)) != 0) {
        final wrappedEnd = endM - 1440;
        if (curMin <= wrappedEnd) {
          return true;
        }
      }
    }
    return false;
  }

  static String _fmtMin(int m) {
    final norm = m % 1440;
    final hh = (norm ~/ 60).toString().padLeft(2, '0');
    final mm = (norm % 60).toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  /// Concise Cantonese operating hours badge (e.g. "平日繁忙 07:05–08:40", "每日 05:10–00:05")
  String get scheduleSummary {
    if (mode == TransportMode.mtr) return '每日 05:50–00:55';
    if (schedules.isEmpty) return '常規服務';

    int combinedMask = 0;
    int minStart = 9999;
    int maxEnd = 0;
    for (final iv in schedules) {
      if (iv.length < 3) continue;
      combinedMask |= iv[0];
      if (iv[1] < minStart) minStart = iv[1];
      if (iv[2] > maxEnd) maxEnd = iv[2];
    }
    if (minStart == 9999) return '常規服務';

    String dayStr;
    if (combinedMask == 127) {
      dayStr = '每日';
    } else if (combinedMask == 62) {
      dayStr = '星期一至五';
    } else if (combinedMask == 126) {
      dayStr = '星期一至六';
    } else if (combinedMask == 1) {
      dayStr = '星期日及公眾假期';
    } else if (combinedMask == 65) {
      dayStr = '星期六、日及假期';
    } else if (combinedMask == 64) {
      dayStr = '星期六';
    } else {
      dayStr = '指定日子';
    }

    return '$dayStr ${_fmtMin(minStart)}–${_fmtMin(maxEnd)}';
  }

  /// Whether this route is a circular loop route (no opposite-bound counterpart)
  bool get isCircular =>
      destZh.contains('循環') ||
      origZh.contains('循環') ||
      (origZh.isNotEmpty && origZh == destZh);

  /// Earliest first departure time string (e.g. "06:30")
  String get firstDepartureStr {
    if (mode == TransportMode.mtr) return '05:50';
    int minStart = 9999;
    for (final iv in schedules) {
      if (iv.length >= 3 && iv[1] < minStart) minStart = iv[1];
    }
    return minStart == 9999 ? '06:00' : _fmtMin(minStart);
  }

  /// Compact service hours range (e.g. "06:30–00:45")
  String get serviceHoursRange {
    if (mode == TransportMode.mtr) return '05:50–00:55';
    int minStart = 9999;
    int maxEnd = 0;
    for (final iv in schedules) {
      if (iv.length < 3) continue;
      if (iv[1] < minStart) minStart = iv[1];
      if (iv[2] > maxEnd) maxEnd = iv[2];
    }
    if (minStart == 9999) return '常規服務';
    return '${_fmtMin(minStart)}–${_fmtMin(maxEnd)}';
  }

  /// Estimated headway frequency for the given Hong Kong time-of-day
  String estimatedHeadway(DateTime hkTime) {
    final h = hkTime.hour;
    final isWeekday = hkTime.weekday >= 1 && hkTime.weekday <= 5;
    final isPeak = isWeekday && ((h >= 7 && h <= 9) || (h >= 17 && h <= 19));
    final isLate = h >= 23 || h < 6;

    if (mode == TransportMode.mtr) {
      if (routeNo == 'AEL') return '約 10 分鐘一班';
      if (routeNo == 'DRL') return '約 10–20 分鐘一班';
      if (isPeak) return '約 2–4 分鐘一班';
      if (isLate) return '約 6–10 分鐘一班';
      return '約 4–6 分鐘一班';
    }

    if (routeNo.startsWith('N')) {
      return '約 20–30 分鐘一班';
    }

    // Special peak-only short-window routes
    if (serviceType != '1') {
      return '約 15–20 分鐘一班';
    }

    if (mode == TransportMode.gmb) {
      if (isPeak) return '約 6–10 分鐘一班';
      if (isLate) return '約 15–20 分鐘一班';
      return '約 10–15 分鐘一班';
    }

    if (isPeak) return '約 8–12 分鐘一班';
    if (isLate) return '約 18–25 分鐘一班';
    return '約 12–18 分鐘一班';
  }

  /// Unified service status + official operating hours + headway string
  String statusAndScheduleBanner(DateTime hkTime, Set<String> holidays) {
    final running = isOperatingAt(hkTime, holidays);
    final range = serviceHoursRange;
    if (running) {
      return '服務中 · $range · ${estimatedHeadway(hkTime)}';
    }
    return '現已收車 · 頭班車 $firstDepartureStr（$range）';
  }
}

/// Unified selectable location (either a real DB stop or a geocoded HK address)
class TransitPlace {
  final String id;
  final String nameZh;
  final String nameEn;
  final double lat;
  final double lng;
  final PlaceCategory category;
  final String subtitle;
  final int? dbStopIdx;
  final bool isGps;

  const TransitPlace({
    required this.id,
    required this.nameZh,
    required this.nameEn,
    required this.lat,
    required this.lng,
    required this.category,
    required this.subtitle,
    this.dbStopIdx,
    this.isGps = false,
  });

  factory TransitPlace.fromDbStop(DbStop s, {String? routePreview}) {
    final sub = routePreview != null && routePreview.isNotEmpty
        ? '${s.operatorSummary} · $routePreview'
        : '${s.operatorSummary} · ${s.nameEn}';
    return TransitPlace(
      id: 'stop-${s.stopId}',
      nameZh: s.isMtr ? '${s.nameZh}站 (港鐵)' : s.nameZh,
      nameEn: s.nameEn,
      lat: s.lat,
      lng: s.lng,
      category: s.primaryCategory,
      subtitle: sub,
      dbStopIdx: s.idx,
    );
  }
}

class MtrFareTuple {
  final double adult;
  final double student;
  final double joyYou60;
  final double child;

  const MtrFareTuple(this.adult, this.student, this.joyYou60, this.child);

  double forPassenger(PassengerType type) {
    switch (type) {
      case PassengerType.adult:
        return adult;
      case PassengerType.student:
        return student;
      case PassengerType.elderly:
        return joyYou60;
      case PassengerType.child:
        return child;
    }
  }
}

class EtaEntry {
  final int minutes;
  final String remark;
  final String? operatorTag; // e.g. '九巴' or '城巴' for joint cross-harbour routes
  final bool isLive;

  const EtaEntry({
    required this.minutes,
    this.remark = '',
    this.operatorTag,
    this.isLive = true,
  });

  String formatShort() {
    final base = minutes == 0 ? '即將到站' : '$minutes分鐘';
    if (operatorTag != null && operatorTag!.isNotEmpty) {
      return '$base($operatorTag)';
    }
    if (remark.isNotEmpty && remark.length <= 8) {
      return '$base($remark)';
    }
    return base;
  }
}

class RouteLeg {
  final TransportMode mode;
  final int? routeIdx;
  final int? stopIdx;
  final String routeNo;
  final String routeDisplay;
  final String fromName;
  final String toName;
  final int stopsCount;
  final int durationMin;
  final double adultFare;
  final double fullAdultFare;
  final String note;
  // Real DATA.GOV.HK identifiers for live ETA queries
  final String? stopId;
  final String? bound;
  final String? serviceType;
  final String? gtfsId;
  final String? mtrLine;
  final String? mtrFromSta;
  final String? mtrToSta;
  final MtrFareTuple? exactMtrFare;
  List<EtaEntry> etas;

  RouteLeg({
    required this.mode,
    this.routeIdx,
    this.stopIdx,
    required this.routeNo,
    required this.routeDisplay,
    required this.fromName,
    required this.toName,
    required this.stopsCount,
    required this.durationMin,
    required this.adultFare,
    double? fullAdultFare,
    required this.note,
    this.stopId,
    this.bound,
    this.serviceType,
    this.gtfsId,
    this.mtrLine,
    this.mtrFromSta,
    this.mtrToSta,
    this.exactMtrFare,
    this.etas = const [],
  }) : fullAdultFare = fullAdultFare ?? adultFare;

  bool get isSectionFare =>
      mode != TransportMode.walk &&
      mode != TransportMode.mtr &&
      mode != TransportMode.redVan &&
      fullAdultFare > adultFare + 0.05;
}

class RouteOption {
  final String id;
  final String title;
  final List<RouteLeg> legs;
  final int totalTimeMin;
  final double originalAdultFare;
  final double discountedAdultFare;
  final String? discountDescription;
  final bool hasLiveEta;

  const RouteOption({
    required this.id,
    required this.title,
    required this.legs,
    required this.totalTimeMin,
    required this.originalAdultFare,
    required this.discountedAdultFare,
    this.discountDescription,
    this.hasLiveEta = false,
  });

  int get transfers {
    final transitLegs = legs.where((l) => l.mode != TransportMode.walk).length;
    return transitLegs > 0 ? transitLegs - 1 : 0;
  }

  bool get hasSectionFare => legs.any((l) => l.isSectionFare);
}
