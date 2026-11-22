import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';

/// Free, API-key-free OpenStreetMap official tile layer styled via Flutter
/// [ColorFiltered] matrix (invert + 180° hue preserve + soft desaturation)
/// into a clean, minimalist dark slate basemap so transit polylines and
/// station markers stand out crisply with zero watermarks.
class HkMapTiles {
  static const Color darkMapBg = Color(0xFF16181D);

  static const String osmUrl =
      'https://tile.openstreetmap.org/{z}/{x}/{y}.png';

  /// Invert + 180° hue rotation + 35% saturation + gentle dark-slate contrast:
  /// - Land (#F2EFE9) -> #191A1C (charcoal)
  /// - Water (#AAD3DF) -> #2D3C45 (deep slate-blue)
  /// - Parks (#C8FACC) -> #102117 (muted dark green)
  /// - Street labels (#333333) -> #BEC0C8 (crisp off-white)
  static const List<double> darkModeColorMatrix = <double>[
    0.0547, -0.8493, -0.0854, 0.0, 234.4,
    -0.2533, -0.5413, -0.0854, 0.0, 236.4,
    -0.2590, -0.8686, 0.2276, 0.0, 245.5,
    0.0, 0.0, 0.0, 1.0, 0.0,
  ];

  static List<Widget> buildTileLayers({
    bool useOsm = true,
    bool ecoDataSaver = false,
  }) {
    final keepBuf = ecoDataSaver ? 0 : 1;
    return [
      ColorFiltered(
        colorFilter: const ColorFilter.matrix(darkModeColorMatrix),
        child: TileLayer(
          urlTemplate: osmUrl,
          userAgentPackageName: 'com.hktransit.hk_transit_app',
          maxNativeZoom: 19,
          keepBuffer: keepBuf,
          panBuffer: 0,
        ),
      ),
    ];
  }

  /// Dark-styled North Compass indicator matching the dark basemap
  static Widget northBadge() {
    return Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        color: const Color(0xFF181C24).withValues(alpha: 0.92),
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white24),
        boxShadow: const [BoxShadow(color: Colors.black45, blurRadius: 6)],
      ),
      child: const Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.navigation, size: 14, color: Color(0xFFEF4444)),
          Text(
            '北',
            style: TextStyle(
              fontSize: 9,
              fontWeight: FontWeight.w900,
              color: Colors.white,
              height: 1.0,
            ),
          ),
        ],
      ),
    );
  }

  /// Minimal dark copyright attribution badge for OpenStreetMap
  static Widget attributionBadge({bool useOsm = true}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: const Color(0xFF141820).withValues(alpha: 0.82),
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: Colors.white12),
      ),
      child: const Text(
        '© OpenStreetMap contributors',
        style: TextStyle(fontSize: 9, color: Colors.white70),
      ),
    );
  }
}
