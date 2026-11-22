import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import '../data/hk_landmarks.dart';
import '../data/mtr_exits_official.dart';
import 'app_prefs.dart';

/// Lightweight OTA hot-update service for static transit datasets
/// (landmarks & MTR exits). Falls back to bundled `assets/*.json`
/// and compiled-in constants so the app works 100% offline.
class HotUpdateService {
  HotUpdateService._();
  static final HotUpdateService instance = HotUpdateService._();

  /// Remote manifest URL (GitHub Pages / Cloudflare R2 / Firebase Hosting).
  /// Expected JSON: {"landmarks_version": 1, "landmarks_url": "...", "exits_version": 1, "exits_url": "..."}
  static const String defaultManifestUrl =
      'https://hk-transit-data.pages.dev/version.json';

  static const String _prefLandmarksJson = 'ota_landmarks_json';
  static const String _prefLandmarksVer = 'ota_landmarks_ver';
  static const String _prefExitsJson = 'ota_exits_json';
  static const String _prefExitsVer = 'ota_exits_ver';

  bool _initialized = false;
  int landmarksVersion = 1;
  int exitsVersion = 1;

  List<HkLandmark>? _overrideLandmarks;
  Map<String, List<OfficialMtrExit>>? _overrideExits;

  List<HkLandmark> get activeLandmarks => _overrideLandmarks ?? kHkLandmarks;
  Map<String, List<OfficialMtrExit>> get activeMtrExits =>
      _overrideExits ?? kOfficialMtrExits;

  Future<void> init({bool checkRemote = true}) async {
    if (_initialized) return;
    _initialized = true;

    final prefs = AppPrefs.instance;

    // 1. Load cached OTA landmarks if present, else bundled assets/hk_landmarks.json
    try {
      final cachedLm = prefs.getString(_prefLandmarksJson);
      if (cachedLm != null && cachedLm.isNotEmpty) {
        _applyLandmarksJson(cachedLm);
      } else {
        final assetLm = await rootBundle.loadString('assets/hk_landmarks.json');
        _applyLandmarksJson(assetLm);
      }
    } catch (e) {
      debugPrint('HotUpdate landmarks fallback to built-in: $e');
    }

    // 2. Load cached OTA MTR exits if present, else bundled assets/mtr_exits_official.json
    try {
      final cachedEx = prefs.getString(_prefExitsJson);
      if (cachedEx != null && cachedEx.isNotEmpty) {
        _applyExitsJson(cachedEx);
      } else {
        final assetEx =
            await rootBundle.loadString('assets/mtr_exits_official.json');
        _applyExitsJson(assetEx);
      }
    } catch (e) {
      debugPrint('HotUpdate MTR exits fallback to built-in: $e');
    }

    // 3. Silent background version check (skipped in Eco/Data Saver mode)
    if (checkRemote && !prefs.ecoMode) {
      _checkRemoteUpdates();
    }
  }

  void _applyLandmarksJson(String raw) {
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    final ver = (decoded['version'] as num?)?.toInt() ?? 1;
    final list = decoded['landmarks'] as List<dynamic>?;
    if (list == null || list.isEmpty) return;
    final parsed = list.map((e) {
      final m = e as Map<String, dynamic>;
      return HkLandmark(
        id: m['id'] as String,
        nameZh: m['nameZh'] as String,
        nameEn: m['nameEn'] as String,
        district: m['district'] as String,
        districtEn: (m['districtEn'] as String?) ?? '',
        tag: m['tag'] as String,
        lat: (m['lat'] as num).toDouble(),
        lng: (m['lng'] as num).toDouble(),
        aliases: ((m['aliases'] as List<dynamic>?) ?? const [])
            .map((a) => a.toString())
            .toList(),
      );
    }).toList();
    if (parsed.isNotEmpty) {
      _overrideLandmarks = parsed;
      landmarksVersion = ver;
    }
  }

  void _applyExitsJson(String raw) {
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    final ver = (decoded['version'] as num?)?.toInt() ?? 1;
    final exitsObj = decoded['exits'] as Map<String, dynamic>?;
    if (exitsObj == null || exitsObj.isEmpty) return;
    final parsed = <String, List<OfficialMtrExit>>{};
    for (final entry in exitsObj.entries) {
      final arr = entry.value as List<dynamic>;
      parsed[entry.key] = arr.map((e) {
        final m = e as Map<String, dynamic>;
        return OfficialMtrExit(
          m['code'] as String,
          (m['lat'] as num).toDouble(),
          (m['lng'] as num).toDouble(),
        );
      }).toList();
    }
    if (parsed.isNotEmpty) {
      _overrideExits = parsed;
      exitsVersion = ver;
    }
  }

  Future<void> _checkRemoteUpdates() async {
    try {
      final resp = await http
          .get(Uri.parse(defaultManifestUrl))
          .timeout(const Duration(seconds: 4));
      if (resp.statusCode != 200) return;
      final manifest = jsonDecode(resp.body) as Map<String, dynamic>;
      final prefs = AppPrefs.instance;

      final remoteLmVer = (manifest['landmarks_version'] as num?)?.toInt() ?? 0;
      final remoteLmUrl = manifest['landmarks_url'] as String?;
      final currentLmVer = prefs.getInt(_prefLandmarksVer) ?? landmarksVersion;
      if (remoteLmVer > currentLmVer &&
          remoteLmUrl != null &&
          remoteLmUrl.isNotEmpty) {
        final lmResp = await http
            .get(Uri.parse(remoteLmUrl))
            .timeout(const Duration(seconds: 8));
        if (lmResp.statusCode == 200) {
          _applyLandmarksJson(lmResp.body);
          await prefs.setString(_prefLandmarksJson, lmResp.body);
          await prefs.setInt(_prefLandmarksVer, remoteLmVer);
        }
      }

      final remoteExVer = (manifest['exits_version'] as num?)?.toInt() ?? 0;
      final remoteExUrl = manifest['exits_url'] as String?;
      final currentExVer = prefs.getInt(_prefExitsVer) ?? exitsVersion;
      if (remoteExVer > currentExVer &&
          remoteExUrl != null &&
          remoteExUrl.isNotEmpty) {
        final exResp = await http
            .get(Uri.parse(remoteExUrl))
            .timeout(const Duration(seconds: 8));
        if (exResp.statusCode == 200) {
          _applyExitsJson(exResp.body);
          await prefs.setString(_prefExitsJson, exResp.body);
          await prefs.setInt(_prefExitsVer, remoteExVer);
        }
      }
    } catch (_) {
      // Silent failure: offline / unreachable manifest simply keeps cached/bundled data.
    }
  }
}
