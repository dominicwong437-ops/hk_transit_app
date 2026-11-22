import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../models/transit_models.dart';

enum AppFontSize { small, medium, large }

extension AppFontSizeX on AppFontSize {
  String get label {
    switch (this) {
      case AppFontSize.small:
        return '小';
      case AppFontSize.medium:
        return '中';
      case AppFontSize.large:
        return '大';
    }
  }

  double get scaleFactor {
    switch (this) {
      case AppFontSize.small:
        return 0.88;
      case AppFontSize.medium:
        return 1.0;
      case AppFontSize.large:
        return 1.18;
    }
  }
}

class FavoriteRouteEntry {
  final int opCode;
  final String routeNo;
  final String bound;
  final String serviceType;
  final String origZh;
  final String destZh;

  const FavoriteRouteEntry({
    required this.opCode,
    required this.routeNo,
    required this.bound,
    required this.serviceType,
    required this.origZh,
    required this.destZh,
  });

  String get key => '$opCode|$routeNo|$bound|$serviceType';

  factory FavoriteRouteEntry.fromDbRoute(DbRoute r) => FavoriteRouteEntry(
        opCode: r.opCode,
        routeNo: r.routeNo,
        bound: r.bound,
        serviceType: r.serviceType,
        origZh: r.origZh,
        destZh: r.destZh,
      );

  Map<String, dynamic> toJson() => {
        'op': opCode,
        'no': routeNo,
        'b': bound,
        'st': serviceType,
        'o': origZh,
        'd': destZh,
      };

  factory FavoriteRouteEntry.fromJson(Map<String, dynamic> m) =>
      FavoriteRouteEntry(
        opCode: (m['op'] as num?)?.toInt() ?? 0,
        routeNo: (m['no'] ?? '').toString(),
        bound: (m['b'] ?? '').toString(),
        serviceType: (m['st'] ?? '1').toString(),
        origZh: (m['o'] ?? '').toString(),
        destZh: (m['d'] ?? '').toString(),
      );
}

class RecentTripRecord {
  final TransitPlace origin;
  final TransitPlace dest;
  final int timestampMs;

  const RecentTripRecord({
    required this.origin,
    required this.dest,
    required this.timestampMs,
  });

  String get key => '${origin.id}=>${dest.id}';

  Map<String, dynamic> toJson() => {
        'o': AppPrefs.placeToJson(origin),
        'd': AppPrefs.placeToJson(dest),
        'ts': timestampMs,
      };

  factory RecentTripRecord.fromJson(Map<String, dynamic> m) => RecentTripRecord(
        origin: AppPrefs.placeFromJson(m['o'] as Map<String, dynamic>),
        dest: AppPrefs.placeFromJson(m['d'] as Map<String, dynamic>),
        timestampMs: (m['ts'] as num?)?.toInt() ?? 0,
      );
}

/// Persistent user preferences:
/// - Font size (小 / 中 / 大)
/// - Eco / Battery & Data Saver mode
/// - Favorite stops / landmarks
/// - Favorite transit routes
/// - Last 4 search history records
class AppPrefs extends ChangeNotifier {
  AppPrefs._();
  static final AppPrefs instance = AppPrefs._();

  static const MethodChannel _channel =
      MethodChannel('com.hktransit.hk_transit_app/location');
  static const String _storageKey = 'hk_transit_app_state_v1';
  static const int maxRecentTrips = 4;

  bool _loaded = false;
  AppFontSize _fontSize = AppFontSize.medium;
  bool _ecoDataSaver = false;
  final List<TransitPlace> _favoritePlaces = [];
  final List<FavoriteRouteEntry> _favoriteRoutes = [];
  final List<RecentTripRecord> _recentTrips = [];

  AppFontSize get fontSize => _fontSize;
  bool get ecoDataSaver => _ecoDataSaver;
  List<TransitPlace> get favoritePlaces => List.unmodifiable(_favoritePlaces);
  List<FavoriteRouteEntry> get favoriteRoutes =>
      List.unmodifiable(_favoriteRoutes);
  List<RecentTripRecord> get recentTrips => List.unmodifiable(_recentTrips);

  static Map<String, dynamic> placeToJson(TransitPlace p) => {
        'id': p.id,
        'zh': p.nameZh,
        'en': p.nameEn,
        'lat': p.lat,
        'lng': p.lng,
        'cat': p.category.index,
        'sub': p.subtitle,
        'idx': p.dbStopIdx,
      };

  static TransitPlace placeFromJson(Map<String, dynamic> m) {
    final catIdx = (m['cat'] as num?)?.toInt() ?? 0;
    final safeCat =
        (catIdx >= 0 && catIdx < PlaceCategory.values.length) ? catIdx : 0;
    return TransitPlace(
      id: (m['id'] ?? '').toString(),
      nameZh: (m['zh'] ?? '').toString(),
      nameEn: (m['en'] ?? '').toString(),
      lat: (m['lat'] as num?)?.toDouble() ?? 22.3193,
      lng: (m['lng'] as num?)?.toDouble() ?? 114.1694,
      category: PlaceCategory.values[safeCat],
      subtitle: (m['sub'] ?? '').toString(),
      dbStopIdx: (m['idx'] as num?)?.toInt(),
    );
  }

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final raw = await _channel.invokeMethod<String>(
        'getPref',
        {'key': _storageKey},
      );
      if (raw == null || raw.isEmpty) return;
      final map = jsonDecode(raw) as Map<String, dynamic>;

      final fsIdx = (map['fontSize'] as num?)?.toInt() ?? 1;
      if (fsIdx >= 0 && fsIdx < AppFontSize.values.length) {
        _fontSize = AppFontSize.values[fsIdx];
      }
      _ecoDataSaver = map['ecoDataSaver'] == true;

      _favoritePlaces.clear();
      for (final item in (map['favPlaces'] as List<dynamic>? ?? const [])) {
        _favoritePlaces.add(placeFromJson(item as Map<String, dynamic>));
      }

      _favoriteRoutes.clear();
      for (final item in (map['favRoutes'] as List<dynamic>? ?? const [])) {
        _favoriteRoutes
            .add(FavoriteRouteEntry.fromJson(item as Map<String, dynamic>));
      }

      _recentTrips.clear();
      for (final item in (map['recentTrips'] as List<dynamic>? ?? const [])) {
        _recentTrips
            .add(RecentTripRecord.fromJson(item as Map<String, dynamic>));
      }
      if (_recentTrips.length > maxRecentTrips) {
        _recentTrips.removeRange(maxRecentTrips, _recentTrips.length);
      }
      notifyListeners();
    } catch (_) {
      // Safe fallback in unit tests or non-Android hosts
    }
  }

  bool get ecoMode => _ecoDataSaver;

  bool _badWeatherMode = false;
  bool get badWeatherMode => _badWeatherMode;

  TransitPlace? _homePlace;
  TransitPlace? get homePlace => _homePlace;

  TransitPlace? _workPlace;
  TransitPlace? get workPlace => _workPlace;

  final Map<String, String> _otaCache = {};

  String? getString(String key) => _otaCache[key];
  Future<void> setString(String key, String value) async {
    _otaCache[key] = value;
    try {
      await _channel.invokeMethod<bool>('setPref', {'key': key, 'value': value});
    } catch (_) {}
  }

  int? getInt(String key) => int.tryParse(_otaCache[key] ?? '');
  Future<void> setInt(String key, int value) async {
    await setString(key, value.toString());
  }

  Future<void> _persist() async {
    try {
      final payload = jsonEncode({
        'fontSize': _fontSize.index,
        'ecoDataSaver': _ecoDataSaver,
        'badWeatherMode': _badWeatherMode,
        if (_homePlace != null) 'homePlace': placeToJson(_homePlace!),
        if (_workPlace != null) 'workPlace': placeToJson(_workPlace!),
        'favPlaces': _favoritePlaces.map(placeToJson).toList(),
        'favRoutes': _favoriteRoutes.map((e) => e.toJson()).toList(),
        'recentTrips': _recentTrips.map((e) => e.toJson()).toList(),
      });
      await _channel.invokeMethod<bool>(
        'setPref',
        {'key': _storageKey, 'value': payload},
      );
    } catch (_) {
      // Ignore in unit tests
    }
  }

  Future<void> setFontSize(AppFontSize size) async {
    if (_fontSize == size) return;
    _fontSize = size;
    notifyListeners();
    await _persist();
  }

  Future<void> setEcoDataSaver(bool enabled) async {
    if (_ecoDataSaver == enabled) return;
    _ecoDataSaver = enabled;
    notifyListeners();
    await _persist();
  }

  Future<void> setBadWeatherMode(bool enabled) async {
    if (_badWeatherMode == enabled) return;
    _badWeatherMode = enabled;
    notifyListeners();
    await _persist();
  }

  Future<void> setHomePlace(TransitPlace? place) async {
    _homePlace = place;
    notifyListeners();
    await _persist();
  }

  Future<void> setWorkPlace(TransitPlace? place) async {
    _workPlace = place;
    notifyListeners();
    await _persist();
  }

  bool isPlaceFavorite(String placeId) =>
      _favoritePlaces.any((p) => p.id == placeId);

  Future<bool> toggleFavoritePlace(TransitPlace place) async {
    final idx = _favoritePlaces.indexWhere((p) => p.id == place.id);
    bool added;
    if (idx >= 0) {
      _favoritePlaces.removeAt(idx);
      added = false;
    } else {
      _favoritePlaces.insert(0, place);
      if (_favoritePlaces.length > 30) {
        _favoritePlaces.removeLast();
      }
      added = true;
    }
    notifyListeners();
    await _persist();
    return added;
  }

  bool isRouteFavorite(DbRoute route) {
    final k = '${route.opCode}|${route.routeNo}|${route.bound}|${route.serviceType}';
    return _favoriteRoutes.any((r) => r.key == k);
  }

  Future<bool> toggleFavoriteRoute(DbRoute route) async {
    final entry = FavoriteRouteEntry.fromDbRoute(route);
    final idx = _favoriteRoutes.indexWhere((r) => r.key == entry.key);
    bool added;
    if (idx >= 0) {
      _favoriteRoutes.removeAt(idx);
      added = false;
    } else {
      _favoriteRoutes.insert(0, entry);
      if (_favoriteRoutes.length > 30) {
        _favoriteRoutes.removeLast();
      }
      added = true;
    }
    notifyListeners();
    await _persist();
    return added;
  }

  Future<void> recordRecentTrip(TransitPlace origin, TransitPlace dest) async {
    // Do not save ephemeral raw GPS IDs without stable names if identical
    final rec = RecentTripRecord(
      origin: origin,
      dest: dest,
      timestampMs: DateTime.now().millisecondsSinceEpoch,
    );
    _recentTrips.removeWhere(
      (r) =>
          r.key == rec.key ||
          (r.origin.nameZh == origin.nameZh && r.dest.nameZh == dest.nameZh),
    );
    _recentTrips.insert(0, rec);
    if (_recentTrips.length > maxRecentTrips) {
      _recentTrips.removeRange(maxRecentTrips, _recentTrips.length);
    }
    notifyListeners();
    await _persist();
  }

  Future<void> clearRecentTrips() async {
    _recentTrips.clear();
    notifyListeners();
    await _persist();
  }
}
