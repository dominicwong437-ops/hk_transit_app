import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import '../data/red_van_data.dart';
import '../models/transit_models.dart';
import '../services/app_prefs.dart';
import '../services/transit_database.dart';
import '../widgets/hk_map_tiles.dart';
import 'route_detail_screen.dart';

class RouteSearchTab extends StatefulWidget {
  final LatLng? userGpsLocation;
  final void Function(TransitPlace place, bool isOrigin) onPickPlaceForPlanner;

  const RouteSearchTab({
    super.key,
    required this.userGpsLocation,
    required this.onPickPlaceForPlanner,
  });

  @override
  State<RouteSearchTab> createState() => _RouteSearchTabState();
}

class _RouteSearchTabState extends State<RouteSearchTab> {
  final TextEditingController _ctrl = TextEditingController();
  TransportMode? _modeFilter;
  bool _favoritesOnly = false;
  List<DbRoute> _results = [];

  @override
  void initState() {
    super.initState();
    AppPrefs.instance.addListener(_onPrefsChanged);
    _search();
  }

  @override
  void dispose() {
    AppPrefs.instance.removeListener(_onPrefsChanged);
    _ctrl.dispose();
    super.dispose();
  }

  void _onPrefsChanged() {
    if (mounted) {
      _search();
    }
  }

  void _search() {
    final db = TransitDatabase.instance;
    if (!db.isLoaded) return;
    setState(() {
      if (_favoritesOnly) {
        final favKeys =
            AppPrefs.instance.favoriteRoutes.map((e) => e.key).toSet();
        final q = _ctrl.text.trim().toLowerCase();
        _results = db.routes.where((r) {
          final k = '${r.opCode}|${r.routeNo}|${r.bound}|${r.serviceType}';
          if (!favKeys.contains(k)) return false;
          if (q.isEmpty) return true;
          return r.routeNo.toLowerCase().contains(q) ||
              r.origZh.toLowerCase().contains(q) ||
              r.destZh.toLowerCase().contains(q);
        }).toList();
      } else if (_modeFilter == TransportMode.redVan) {
        _results = [];
      } else {
        _results = db.searchRoutes(
          _ctrl.text,
          modeFilter: _modeFilter,
          limit: 120,
        );
      }
    });
  }

  List<RedVanRoute> _filteredRedVans() {
    final q = _ctrl.text.trim().toLowerCase();
    if (q.isEmpty) return kMajorRedVanRoutes;
    return kMajorRedVanRoutes.where((rv) {
      if (rv.codeName.toLowerCase().contains(q) ||
          rv.origZh.toLowerCase().contains(q) ||
          rv.destZh.toLowerCase().contains(q) ||
          rv.district.toLowerCase().contains(q)) {
        return true;
      }
      return rv.stops.any((s) => s.nameZh.toLowerCase().contains(q));
    }).toList();
  }

  void _openRedVanDetail(RedVanRoute rv) {
    final points = rv.stops.map((s) => LatLng(s.lat, s.lng)).toList();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) {
        return DraggableScrollableSheet(
          initialChildSize: 0.82,
          minChildSize: 0.5,
          maxChildSize: 0.95,
          expand: false,
          builder: (_, scrollCtrl) {
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: TransportMode.redVan.color,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Text(
                          '紅 Van',
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 12,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          rv.codeName,
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: () => Navigator.pop(ctx),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Card(
                    elevation: 0,
                    color: TransportMode.redVan.color.withValues(alpha: 0.08),
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '大概車費：日間約 \$${rv.approxFare.toStringAsFixed(1)}${rv.nightFare != null ? " · 通宵約 \$${rv.nightFare!.toStringAsFixed(1)}" : ""}',
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                          ),
                          const SizedBox(height: 3),
                          Text('服務時間：${rv.serviceHours} · 預計車程約 ${rv.approxTimeMin} 分鐘',
                              style: const TextStyle(fontSize: 12)),
                          Text('付款方式：${rv.paymentNote}',
                              style: const TextStyle(fontSize: 11, color: Colors.grey)),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 175,
                  child: Stack(
                    children: [
                      FlutterMap(
                        options: MapOptions(
                          initialCenter: points[points.length ~/ 2],
                          initialZoom: 12.2,
                          minZoom: 11.0,
                          maxZoom: 18.0,
                          backgroundColor: HkMapTiles.darkMapBg,
                          interactionOptions: const InteractionOptions(
                            flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
                          ),
                        ),
                        children: [
                          ...HkMapTiles.buildTileLayers(),
                          PolylineLayer(
                            polylines: [
                              Polyline(
                                points: points,
                                color: TransportMode.redVan.color,
                                strokeWidth: 3.5,
                              ),
                            ],
                          ),
                          MarkerLayer(
                            markers: [
                              for (int i = 0; i < rv.stops.length; i++)
                                Marker(
                                  point: points[i],
                                  width: 24,
                                  height: 24,
                                  child: Container(
                                    decoration: BoxDecoration(
                                      color: TransportMode.redVan.color,
                                      shape: BoxShape.circle,
                                      border: Border.all(color: Colors.white, width: 2),
                                    ),
                                    alignment: Alignment.center,
                                    child: Text(
                                      '${i + 1}',
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 10,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                      Positioned(top: 6, right: 6, child: HkMapTiles.northBadge()),
                      Positioned(left: 6, bottom: 4, child: HkMapTiles.attributionBadge(useOsm: false)),
                    ],
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 10, 16, 4),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '主要上落客點（沿途非禁區亦可截車／叫「有落」）',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
                Expanded(
                  child: ListView.separated(
                    controller: scrollCtrl,
                    itemCount: rv.stops.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (_, idx) {
                      final st = rv.stops[idx];
                      return ListTile(
                        dense: true,
                        leading: CircleAvatar(
                          radius: 13,
                          backgroundColor: TransportMode.redVan.color,
                          child: Text(
                            '${idx + 1}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        title: Text(st.nameZh, style: const TextStyle(fontWeight: FontWeight.w600)),
                        subtitle: st.tip.isNotEmpty ? Text(st.tip, style: const TextStyle(fontSize: 11)) : null,
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            TextButton(
                              onPressed: () {
                                widget.onPickPlaceForPlanner(
                                  TransitPlace(
                                    id: 'rv-stop-${rv.id}-$idx',
                                    nameZh: st.nameZh,
                                    nameEn: '',
                                    lat: st.lat,
                                    lng: st.lng,
                                    category: PlaceCategory.minibusStop,
                                    subtitle: '紅 Van 上落點 · ${rv.codeName}',
                                  ),
                                  true,
                                );
                                Navigator.pop(ctx);
                              },
                              child: const Text('起點', style: TextStyle(fontSize: 11)),
                            ),
                            TextButton(
                              onPressed: () {
                                widget.onPickPlaceForPlanner(
                                  TransitPlace(
                                    id: 'rv-stop-${rv.id}-$idx',
                                    nameZh: st.nameZh,
                                    nameEn: '',
                                    lat: st.lat,
                                    lng: st.lng,
                                    category: PlaceCategory.minibusStop,
                                    subtitle: '紅 Van 上落點 · ${rv.codeName}',
                                  ),
                                  false,
                                );
                                Navigator.pop(ctx);
                              },
                              child: const Text('終點', style: TextStyle(fontSize: 11)),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final db = TransitDatabase.instance;
    final nowHk = TransitDatabase.nowHongKong();
    final redVans = _filteredRedVans();
    final showRedVanMode = _modeFilter == TransportMode.redVan;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
          child: TextField(
            controller: _ctrl,
            onChanged: (_) => _search(),
            decoration: InputDecoration(
              hintText: '搜尋路線編號、總站或紅 Van（如：258D、68K、旺角）',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: _ctrl.text.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear),
                      onPressed: () {
                        _ctrl.clear();
                        _search();
                      },
                    )
                  : null,
              isDense: true,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
        ),
        ShaderMask(
          shaderCallback: (Rect bounds) {
            return const LinearGradient(
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
              colors: [Colors.white, Colors.white, Colors.transparent],
              stops: [0.0, 0.90, 1.0],
            ).createShader(bounds);
          },
          blendMode: BlendMode.dstIn,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(14, 4, 28, 4),
            child: Row(
              children: [
                FilterChip(
                  avatar: Icon(
                    Icons.star,
                    size: 15,
                    color: _favoritesOnly ? null : Colors.amber.shade700,
                  ),
                  label: Text(
                    '已收藏 (${AppPrefs.instance.favoriteRoutes.length})',
                    style: const TextStyle(fontSize: 12),
                  ),
                  selected: _favoritesOnly,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) {
                    _favoritesOnly = !_favoritesOnly;
                    if (_favoritesOnly) _modeFilter = null;
                    _search();
                  },
                ),
                const SizedBox(width: 6),
                FilterChip(
                  label: Text('全部 (${db.routes.length})', style: const TextStyle(fontSize: 12)),
                  selected: !_favoritesOnly && _modeFilter == null,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) {
                    _favoritesOnly = false;
                    _modeFilter = null;
                    _search();
                  },
                ),
                const SizedBox(width: 6),
                for (final m in [
                  TransportMode.kmb,
                  TransportMode.ctb,
                  TransportMode.mtr,
                  TransportMode.lwb,
                  TransportMode.gmb,
                  TransportMode.redVan,
                ])
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: FilterChip(
                      label: Text(
                        m == TransportMode.redVan
                            ? '紅 Van (${kMajorRedVanRoutes.length})'
                            : m.label,
                        style: const TextStyle(fontSize: 12),
                      ),
                      selected: !_favoritesOnly && _modeFilter == m,
                      visualDensity: VisualDensity.compact,
                      onSelected: (_) {
                        _favoritesOnly = false;
                        _modeFilter = m;
                        _search();
                      },
                    ),
                  ),
              ],
            ),
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: (!_favoritesOnly && showRedVanMode)
              ? (redVans.isEmpty
                  ? const Center(child: Text('找不到符合的紅 Van 路線'))
                  : ListView.separated(
                      itemCount: redVans.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, idx) {
                        final rv = redVans[idx];
                        final running = rv.isOperatingAt(nowHk);
                        return ListTile(
                          dense: true,
                          leading: Container(
                            width: 58,
                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 5),
                            decoration: BoxDecoration(
                              color: TransportMode.redVan.color,
                              borderRadius: BorderRadius.circular(7),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              '紅 Van\n${rv.district}',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.bold,
                                fontSize: 10,
                                height: 1.15,
                              ),
                            ),
                          ),
                          title: Text(
                            rv.codeName,
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                          ),
                          subtitle: Row(
                            children: [
                              Container(
                                width: 6,
                                height: 6,
                                decoration: BoxDecoration(
                                  color: running ? const Color(0xFF059669) : Colors.grey,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 5),
                              Expanded(
                                child: Text(
                                  '${running ? "服務中" : "非服務時段"} · ${rv.serviceHours} · ${rv.stops.length} 站',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 11),
                                ),
                              ),
                            ],
                          ),
                          trailing: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                '約 \$${rv.fareAt(nowHk).toStringAsFixed(0)}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13,
                                ),
                              ),
                              Text(
                                '約 ${rv.approxTimeMin} 分鐘',
                                style: const TextStyle(fontSize: 10, color: Colors.grey),
                              ),
                            ],
                          ),
                          onTap: () => _openRedVanDetail(rv),
                        );
                      },
                    ))
              : (_results.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          _favoritesOnly
                              ? '暫未收藏常用路線，點擊路線右側星號即可加入收藏'
                              : '找不到符合的路線，請嘗試其他路線號或總站名',
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.grey),
                        ),
                      ),
                    )
                  : ListView.separated(
                      itemCount: _results.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, idx) {
                        final r = _results[idx];
                        final disp = db.routeDisplayName(r);
                        final fullFare = r.fares.isNotEmpty ? r.fares.first : 0.0;
                        final running = db.isRouteOperating(r, nowHk);
                        final isFav = AppPrefs.instance.isRouteFavorite(r);

                        return ListTile(
                          dense: true,
                          leading: Container(
                            width: 66,
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                            decoration: BoxDecoration(
                              color: running
                                  ? r.mode.color
                                  : r.mode.color.withValues(alpha: 0.45),
                              borderRadius: BorderRadius.circular(7),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              r.mode == TransportMode.mtr ? disp : r.routeNo,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: r.mode.textColor,
                                fontWeight: FontWeight.bold,
                                fontSize: 12,
                              ),
                            ),
                          ),
                          title: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '往 ${r.destZh}',
                                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (r.hasSectionFares)
                                Container(
                                  margin: const EdgeInsets.only(left: 4),
                                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF0284C7).withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: const Text(
                                    '分段',
                                    style: TextStyle(
                                      fontSize: 9,
                                      fontWeight: FontWeight.bold,
                                      color: Color(0xFF0369A1),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          subtitle: Row(
                            children: [
                              Container(
                                width: 6,
                                height: 6,
                                decoration: BoxDecoration(
                                  color: running ? const Color(0xFF059669) : Colors.grey,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 5),
                              Expanded(
                                child: Text(
                                  '由 ${r.origZh} 開出 · ${r.serviceHoursRange} (${r.stopIndices.length}站)',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 11),
                                ),
                              ),
                            ],
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  if (fullFare > 0)
                                    Text(
                                      '\$${fullFare.toStringAsFixed(1)}',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 13,
                                      ),
                                    )
                                  else
                                    const Text('港鐵', style: TextStyle(fontSize: 11, color: Colors.grey)),
                                  Text(
                                    '約 ${r.jtMin} 分鐘',
                                    style: const TextStyle(fontSize: 10, color: Colors.grey),
                                  ),
                                ],
                              ),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                                tooltip: isFav ? '取消收藏' : '收藏路線',
                                icon: Icon(
                                  isFav ? Icons.star : Icons.star_border,
                                  size: 19,
                                  color: isFav ? Colors.amber.shade700 : Colors.grey,
                                ),
                                onPressed: () => AppPrefs.instance.toggleFavoriteRoute(r),
                              ),
                            ],
                          ),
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
