import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import '../models/transit_models.dart';
import '../services/app_prefs.dart';
import '../services/location_service.dart';
import '../services/transit_database.dart';
import '../widgets/hk_map_tiles.dart';
import 'route_detail_screen.dart';

class _StopCluster {
  final double lat;
  final double lng;
  final List<DbStop> stops;
  final double minDistM;

  const _StopCluster({
    required this.lat,
    required this.lng,
    required this.stops,
    required this.minDistM,
  });
}

class NearbyMapTab extends StatefulWidget {
  final LatLng initialCenter;
  final LatLng? userGpsLocation;
  final double searchRadiusMeters;
  final ValueChanged<double> onRadiusChanged;
  final ValueChanged<LatLng> onUserGpsUpdated;
  final void Function(TransitPlace place, bool isOrigin) onPickPlaceForPlanner;

  const NearbyMapTab({
    super.key,
    required this.initialCenter,
    required this.userGpsLocation,
    required this.searchRadiusMeters,
    required this.onRadiusChanged,
    required this.onUserGpsUpdated,
    required this.onPickPlaceForPlanner,
  });

  @override
  State<NearbyMapTab> createState() => _NearbyMapTabState();
}

class _NearbyMapTabState extends State<NearbyMapTab> {
  final MapController _mapController = MapController();
  late LatLng _searchCenter;
  bool _locating = false;
  int _bottomTab = 0; // 0 = stops, 1 = routes
  bool _majorHubsOnly = true;
  DbStop? _selectedStop;
  List<DbStop>? _selectedClusterStops;

  final Set<TransportMode> _enabledModes = {
    TransportMode.kmb,
    TransportMode.ctb,
    TransportMode.mtr,
    TransportMode.lwb,
    TransportMode.gmb,
  };

  @override
  void initState() {
    super.initState();
    _searchCenter = widget.userGpsLocation ?? widget.initialCenter;
  }

  Future<void> _locateMe() async {
    if (_locating) return;
    setState(() => _locating = true);
    final res = await LocationService.detectCurrentOrigin(forceRefresh: true);
    if (!mounted) return;
    setState(() => _locating = false);

    if (res.place != null) {
      final pt = LatLng(res.place!.lat, res.place!.lng);
      setState(() {
        _searchCenter = pt;
        _selectedStop = null;
        _selectedClusterStops = null;
      });
      widget.onUserGpsUpdated(pt);
      _mapController.move(pt, 16.0);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('已定位至：${res.place!.nameZh}'),
          duration: const Duration(seconds: 2),
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(res.errorMessage ?? 'GPS 定位失敗')),
      );
    }
  }

  void _zoomBy(double delta) {
    final cam = _mapController.camera;
    final next = (cam.zoom + delta).clamp(11.0, 18.5);
    _mapController.move(cam.center, next);
  }

  Color _colorForStop(DbStop s) {
    if (s.isMtr) return TransportMode.mtr.color;
    if (s.isGmb && !s.isKmb && !s.isCtb && !s.isLwb) return TransportMode.gmb.color;
    if (s.isLwb && !s.isKmb) return TransportMode.lwb.color;
    if (s.isCtb && !s.isKmb) return TransportMode.ctb.color;
    return TransportMode.kmb.color;
  }

  List<_StopCluster> _buildCleanClusters(
    List<(DbStop, double)> stops,
    TransitDatabase db,
  ) {
    var source = stops;
    if (_majorHubsOnly && stops.length > 18) {
      final filtered = stops.where((e) {
        final s = e.$1;
        return s.isMtr || db.stopToRoutes[s.idx].length >= 5;
      }).toList();
      if (filtered.length >= 4) {
        source = filtered;
      }
    }

    const clusterRadiusM = 65.0;
    final clusters = <_StopCluster>[];
    final used = <int>{};

    for (int i = 0; i < source.length && clusters.length < 26; i++) {
      if (used.contains(i)) continue;
      final seed = source[i].$1;
      final seedDist = source[i].$2;
      final members = <DbStop>[seed];
      used.add(i);

      if (!seed.isMtr) {
        for (int j = i + 1; j < source.length; j++) {
          if (used.contains(j) || source[j].$1.isMtr) continue;
          final d = TransitDatabase.distanceMeters(
            seed.lat,
            seed.lng,
            source[j].$1.lat,
            source[j].$1.lng,
          );
          if (d <= clusterRadiusM) {
            members.add(source[j].$1);
            used.add(j);
          }
        }
      }

      double avgLat = 0, avgLng = 0;
      for (final m in members) {
        avgLat += m.lat;
        avgLng += m.lng;
      }
      clusters.add(_StopCluster(
        lat: avgLat / members.length,
        lng: avgLng / members.length,
        stops: members,
        minDistM: seedDist,
      ));
    }
    return clusters;
  }

  @override
  Widget build(BuildContext context) {
    final db = TransitDatabase.instance;
    final prefs = AppPrefs.instance;
    final colorScheme = Theme.of(context).colorScheme;
    final radius = widget.searchRadiusMeters.clamp(150.0, 1000.0);
    final nowHk = TransitDatabase.nowHongKong();

    final found = db.findStopsAndRoutesInRadius(
      _searchCenter.latitude,
      _searchCenter.longitude,
      radius,
      enabledModes: _enabledModes,
    );
    final nearbyStops = found.nearbyStops;
    final nearbyRoutes = found.nearbyRoutes
        .where((e) => db.isRouteOperating(e.$1, nowHk))
        .toList();

    final clusters = _buildCleanClusters(nearbyStops, db);

    return Column(
      children: [
        // Minimalist Dark Map Area (OpenStreetMap + Dark Mode ColorFilter)
        Expanded(
          flex: 5,
          child: Stack(
            children: [
              FlutterMap(
                mapController: _mapController,
                options: MapOptions(
                  initialCenter: _searchCenter,
                  initialZoom: 16.0,
                  minZoom: 11.0,
                  maxZoom: 18.5,
                  backgroundColor: HkMapTiles.darkMapBg,
                  interactionOptions: const InteractionOptions(
                    flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
                  ),
                  onTap: (_, latlng) {
                    setState(() {
                      _searchCenter = latlng;
                      _selectedStop = null;
                      _selectedClusterStops = null;
                    });
                  },
                ),
                children: [
                  ...HkMapTiles.buildTileLayers(
                    ecoDataSaver: prefs.ecoDataSaver,
                  ),
                  CircleLayer(
                    circles: [
                      CircleMarker(
                        point: _searchCenter,
                        radius: radius,
                        useRadiusInMeter: true,
                        color: const Color(0xFF14B8A6).withValues(alpha: 0.14),
                        borderColor: const Color(0xFF2DD4BF).withValues(alpha: 0.78),
                        borderStrokeWidth: 2,
                      ),
                    ],
                  ),
                  MarkerLayer(
                    markers: [
                      for (final c in clusters)
                        Marker(
                          point: LatLng(c.lat, c.lng),
                          width: c.stops.length > 1 ? 30 : (c.stops.first.isMtr ? 30 : 24),
                          height: c.stops.length > 1 ? 30 : (c.stops.first.isMtr ? 30 : 24),
                          child: GestureDetector(
                            onTap: () {
                              setState(() {
                                if (c.stops.length == 1) {
                                  _selectedStop = c.stops.first;
                                  _selectedClusterStops = null;
                                } else {
                                  _selectedClusterStops = c.stops;
                                  _selectedStop = c.stops.first;
                                }
                              });
                            },
                            child: c.stops.length > 1
                                ? Container(
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF14B8A6),
                                      shape: BoxShape.circle,
                                      border: Border.all(color: Colors.white, width: 2.2),
                                      boxShadow: const [
                                        BoxShadow(color: Colors.black54, blurRadius: 5),
                                      ],
                                    ),
                                    alignment: Alignment.center,
                                    child: Text(
                                      '${c.stops.length}',
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  )
                                : Container(
                                    decoration: BoxDecoration(
                                      color: _selectedStop?.idx == c.stops.first.idx
                                          ? Colors.white
                                          : _colorForStop(c.stops.first),
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: _selectedStop?.idx == c.stops.first.idx
                                            ? const Color(0xFF14B8A6)
                                            : Colors.white,
                                        width: 2.2,
                                      ),
                                      boxShadow: const [
                                        BoxShadow(color: Colors.black54, blurRadius: 5),
                                      ],
                                    ),
                                    child: Icon(
                                      c.stops.first.isMtr
                                          ? Icons.subway
                                          : (c.stops.first.isGmb &&
                                                  !c.stops.first.isKmb &&
                                                  !c.stops.first.isCtb
                                              ? Icons.airport_shuttle
                                              : Icons.directions_bus),
                                      size: c.stops.first.isMtr ? 15 : 12,
                                      color: _selectedStop?.idx == c.stops.first.idx
                                          ? Colors.black87
                                          : Colors.white,
                                    ),
                                  ),
                          ),
                        ),
                      if (widget.userGpsLocation == null ||
                          TransitDatabase.distanceMeters(
                                _searchCenter.latitude,
                                _searchCenter.longitude,
                                widget.userGpsLocation!.latitude,
                                widget.userGpsLocation!.longitude,
                              ) >
                              25)
                        Marker(
                          point: _searchCenter,
                          width: 32,
                          height: 32,
                          child: const Icon(
                            Icons.location_pin,
                            color: Color(0xFF2DD4BF),
                            size: 32,
                          ),
                        ),
                      if (widget.userGpsLocation != null)
                        Marker(
                          point: widget.userGpsLocation!,
                          width: 24,
                          height: 24,
                          child: Container(
                            decoration: BoxDecoration(
                              color: Colors.blue,
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.white, width: 3.5),
                              boxShadow: const [
                                BoxShadow(color: Colors.blueAccent, blurRadius: 8),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),

              // Top-left Translucent Stats & Legend Overlay (spaced generously away from right controls)
              Positioned(
                top: 12,
                left: 12,
                right: 78,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                  decoration: BoxDecoration(
                    color: const Color(0xFF141820).withValues(alpha: 0.86),
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(color: Colors.white12),
                    boxShadow: const [BoxShadow(color: Colors.black45, blurRadius: 6)],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '半徑 ${radius.round()}m：${nearbyStops.length} 站 · ${nearbyRoutes.length} 條服務中路線',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 8,
                        runSpacing: 2,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          for (final item in const [
                            (Color(0xFF9F1239), '港鐵'),
                            (Color(0xFFDC2626), '九巴'),
                            (Color(0xFFEAB308), '城巴'),
                            (Color(0xFF15803D), '小巴'),
                            (Color(0xFF2563EB), '位置'),
                          ])
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 7,
                                  height: 7,
                                  decoration: BoxDecoration(
                                    color: item.$1,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 3),
                                Text(
                                  item.$2,
                                  style: const TextStyle(
                                    fontSize: 10,
                                    color: Colors.white70,
                                  ),
                                ),
                              ],
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),

              // Right-side Map Controls: Compass (North), GPS, Zoom +/-
              Positioned(
                top: 12,
                right: 12,
                child: Column(
                  children: [
                    HkMapTiles.northBadge(),
                    const SizedBox(height: 10),
                    FloatingActionButton.small(
                      heroTag: 'nearby_map_gps_btn',
                      backgroundColor: const Color(0xFF181C24).withValues(alpha: 0.92),
                      foregroundColor: const Color(0xFF2DD4BF),
                      tooltip: 'GPS 定位目前位置',
                      onPressed: _locating ? null : _locateMe,
                      child: _locating
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.my_location),
                    ),
                    const SizedBox(height: 10),
                    Container(
                      decoration: BoxDecoration(
                        color: const Color(0xFF181C24).withValues(alpha: 0.92),
                        borderRadius: BorderRadius.circular(9),
                        border: Border.all(color: Colors.white24),
                        boxShadow: const [BoxShadow(color: Colors.black45, blurRadius: 6)],
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          InkWell(
                            borderRadius: const BorderRadius.vertical(top: Radius.circular(9)),
                            onTap: () => _zoomBy(1.0),
                            child: const Padding(
                              padding: EdgeInsets.all(7),
                              child: Icon(Icons.add, size: 18, color: Colors.white),
                            ),
                          ),
                          const Divider(height: 1, thickness: 1, color: Colors.white12),
                          InkWell(
                            borderRadius: const BorderRadius.vertical(bottom: Radius.circular(9)),
                            onTap: () => _zoomBy(-1.0),
                            child: const Padding(
                              padding: EdgeInsets.all(7),
                              child: Icon(Icons.remove, size: 18, color: Colors.white),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              // Attribution bottom-left (© OpenStreetMap contributors)
              Positioned(
                left: 10,
                bottom: _selectedStop != null ? 122 : 10,
                child: HkMapTiles.attributionBadge(),
              ),

              // Selected Stop / Cluster Card
              if (_selectedStop != null)
                Positioned(
                  left: 10,
                  right: 10,
                  bottom: 8,
                  child: Card(
                    elevation: 4,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_selectedClusterStops != null &&
                              _selectedClusterStops!.length > 1)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 4),
                              child: SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                child: Row(
                                  children: _selectedClusterStops!.map((st) {
                                    final active = st.idx == _selectedStop!.idx;
                                    return Padding(
                                      padding: const EdgeInsets.only(right: 6),
                                      child: ChoiceChip(
                                        label: Text(st.nameZh, style: const TextStyle(fontSize: 11)),
                                        selected: active,
                                        visualDensity: VisualDensity.compact,
                                        onSelected: (_) => setState(() => _selectedStop = st),
                                      ),
                                    );
                                  }).toList(),
                                ),
                              ),
                            ),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  _selectedStop!.nameZh,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 14,
                                  ),
                                ),
                              ),
                              Builder(builder: (ctx) {
                                final place = TransitPlace.fromDbStop(
                                  _selectedStop!,
                                  routePreview: db.routePreviewForStop(_selectedStop!.idx),
                                );
                                final isFav = prefs.isPlaceFavorite(place.id);
                                return IconButton(
                                  tooltip: isFav ? '取消收藏車站' : '收藏此車站',
                                  visualDensity: VisualDensity.compact,
                                  icon: Icon(
                                    isFav ? Icons.star : Icons.star_border,
                                    size: 19,
                                    color: isFav ? Colors.amber.shade700 : Colors.grey,
                                  ),
                                  onPressed: () async {
                                    final added = await prefs.toggleFavoritePlace(place);
                                    if (!mounted) return;
                                    setState(() {});
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(added
                                            ? '已收藏「${_selectedStop!.nameZh}」'
                                            : '已取消收藏「${_selectedStop!.nameZh}」'),
                                        duration: const Duration(seconds: 1),
                                      ),
                                    );
                                  },
                                );
                              }),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                icon: const Icon(Icons.close, size: 18),
                                onPressed: () => setState(() {
                                  _selectedStop = null;
                                  _selectedClusterStops = null;
                                }),
                              ),
                            ],
                          ),
                          Text(
                            '${_selectedStop!.operatorSummary} · 途經：${db.routePreviewForStop(_selectedStop!.idx, maxRoutes: 8)}',
                            style: const TextStyle(fontSize: 11, color: Colors.grey),
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              OutlinedButton.icon(
                                onPressed: () {
                                  final place = TransitPlace.fromDbStop(
                                    _selectedStop!,
                                    routePreview: db.routePreviewForStop(_selectedStop!.idx),
                                  );
                                  widget.onPickPlaceForPlanner(place, true);
                                },
                                icon: const Icon(Icons.trip_origin, size: 14),
                                label: const Text('設為起點', style: TextStyle(fontSize: 11)),
                                style: OutlinedButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                ),
                              ),
                              const SizedBox(width: 8),
                              OutlinedButton.icon(
                                onPressed: () {
                                  final place = TransitPlace.fromDbStop(
                                    _selectedStop!,
                                    routePreview: db.routePreviewForStop(_selectedStop!.idx),
                                  );
                                  widget.onPickPlaceForPlanner(place, false);
                                },
                                icon: const Icon(Icons.flag, size: 14),
                                label: const Text('設為目的地', style: TextStyle(fontSize: 11)),
                                style: OutlinedButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),

        // Controls
        Container(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
          decoration: BoxDecoration(
            color: colorScheme.surface,
            border: Border(top: BorderSide(color: colorScheme.outlineVariant)),
          ),
          child: Column(
            children: [
              Row(
                children: [
                  Text(
                    '步行範圍：${radius.round()}m',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                  ),
                  Expanded(
                    child: Slider(
                      value: radius.clamp(150, 1000),
                      min: 150,
                      max: 1000,
                      divisions: 17,
                      label: '${radius.round()}m',
                      onChanged: (v) => widget.onRadiusChanged(v),
                    ),
                  ),
                  FilterChip(
                    label: const Text('精簡顯示', style: TextStyle(fontSize: 11)),
                    selected: _majorHubsOnly,
                    visualDensity: VisualDensity.compact,
                    onSelected: (v) => setState(() => _majorHubsOnly = v),
                  ),
                ],
              ),
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final m in [
                      TransportMode.kmb,
                      TransportMode.ctb,
                      TransportMode.mtr,
                      TransportMode.lwb,
                      TransportMode.gmb,
                    ])
                      FilterChip(
                        label: Text(m.label, style: const TextStyle(fontSize: 11)),
                        selected: _enabledModes.contains(m),
                        visualDensity: VisualDensity.compact,
                        onSelected: (v) {
                          setState(() {
                            if (v) {
                              _enabledModes.add(m);
                            } else if (_enabledModes.length > 1) {
                              _enabledModes.remove(m);
                            }
                          });
                        },
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 4),
              SegmentedButton<int>(
                segments: [
                  ButtonSegment(
                    value: 0,
                    label: Text('範圍內車站 (${nearbyStops.length})', style: const TextStyle(fontSize: 12)),
                  ),
                  ButtonSegment(
                    value: 1,
                    label: Text('服務中路線 (${nearbyRoutes.length})', style: const TextStyle(fontSize: 12)),
                  ),
                ],
                selected: {_bottomTab},
                onSelectionChanged: (s) => setState(() => _bottomTab = s.first),
              ),
            ],
          ),
        ),

        // Bottom List
        Expanded(
          flex: 4,
          child: _bottomTab == 0
              ? (nearbyStops.isEmpty
                  ? const Center(child: Text('此範圍內未找到車站，請調大搜尋範圍'))
                  : ListView.separated(
                      itemCount: nearbyStops.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, idx) {
                        final s = nearbyStops[idx].$1;
                        final d = nearbyStops[idx].$2.round();
                        return ListTile(
                          dense: true,
                          leading: CircleAvatar(
                            radius: 15,
                            backgroundColor: _colorForStop(s).withValues(alpha: 0.16),
                            child: Icon(
                              s.isMtr
                                  ? Icons.subway
                                  : (s.isGmb && !s.isKmb && !s.isCtb
                                      ? Icons.airport_shuttle
                                      : Icons.directions_bus),
                              size: 16,
                              color: _colorForStop(s),
                            ),
                          ),
                          title: Text(s.nameZh, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                          subtitle: Text(
                            '${s.operatorSummary} · ${db.routePreviewForStop(s.idx)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 11),
                          ),
                          trailing: Text(
                            '${d}m',
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                          ),
                          onTap: () {
                            setState(() {
                              _selectedStop = s;
                              _selectedClusterStops = null;
                            });
                            _mapController.move(LatLng(s.lat, s.lng), 16.5);
                          },
                        );
                      },
                    ))
              : (nearbyRoutes.isEmpty
                  ? const Center(child: Text('此範圍內暫無服務中路線，請調大搜尋範圍'))
                  : ListView.separated(
                      itemCount: nearbyRoutes.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, idx) {
                        final r = nearbyRoutes[idx].$1;
                        final nearStop = nearbyRoutes[idx].$2;
                        final distM = nearbyRoutes[idx].$3.round();
                        final disp = db.routeDisplayName(r);
                        final fullFare = r.fares.isNotEmpty ? r.fares.first : 0.0;

                        return ListTile(
                          dense: true,
                          leading: Container(
                            width: 62,
                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
                            decoration: BoxDecoration(
                              color: r.mode.color,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              r.mode == TransportMode.mtr ? disp : r.routeNo,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: r.mode.textColor,
                                fontWeight: FontWeight.bold,
                                fontSize: 11,
                              ),
                            ),
                          ),
                          title: Text(
                            '往 ${r.destZh}',
                            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                          ),
                          subtitle: Text(
                            '最近站：${nearStop.nameZh} (${distM}m) · ${r.scheduleSummary}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 11),
                          ),
                          trailing: fullFare > 0
                              ? Text('\$${fullFare.toStringAsFixed(1)}',
                                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12))
                              : const Icon(Icons.chevron_right, size: 18),
                          onTap: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => RouteDetailScreen(
                                  route: r,
                                  userGpsLocation: widget.userGpsLocation,
                                  onPickPlaceForPlanner: widget.onPickPlaceForPlanner,
                                ),
                              ),
                            );
                          },
                        );
                      },
                    )),
        ),
      ],
    );
  }
}
