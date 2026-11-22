import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import '../models/transit_models.dart';
import '../services/app_prefs.dart';
import '../services/bbi_rule_engine.dart';
import '../services/hk_gov_api.dart';
import '../services/transit_database.dart';
import '../widgets/hk_map_tiles.dart';

class RouteDetailScreen extends StatefulWidget {
  final DbRoute route;
  final LatLng? userGpsLocation;
  final void Function(TransitPlace place, bool isOrigin)? onPickPlaceForPlanner;

  const RouteDetailScreen({
    super.key,
    required this.route,
    this.userGpsLocation,
    this.onPickPlaceForPlanner,
  });

  @override
  State<RouteDetailScreen> createState() => _RouteDetailScreenState();
}

class _RouteDetailScreenState extends State<RouteDetailScreen>
    with WidgetsBindingObserver {
  final MapController _mapController = MapController();
  final TextEditingController _bbiSearchController = TextEditingController();
  late DbRoute _currentRoute;
  late List<RouteBbiDisplayItem> _cachedBbiItems;
  String _bbiSearchQuery = '';
  bool _showAllBbi = false;
  int? _selectedStopPos;
  final Map<int, List<EtaEntry>> _stopEtas = {};
  final Set<int> _loadingEtaPos = {};
  bool _showMap = true;
  Timer? _etaPollTimer;
  bool _isForeground = true;

  @override
  void initState() {
    super.initState();
    _currentRoute = widget.route;
    _cachedBbiItems = BbiRuleEngine.instance.getInterchangeInfoForRoute(_currentRoute);
    WidgetsBinding.instance.addObserver(this);
    AppPrefs.instance.addListener(_onPrefsChanged);
    _startForegroundPolling();
  }

  @override
  void dispose() {
    _etaPollTimer?.cancel();
    _bbiSearchController.dispose();
    WidgetsBinding.instance.removeObserver(this);
    AppPrefs.instance.removeListener(_onPrefsChanged);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _isForeground = state == AppLifecycleState.resumed;
    if (_isForeground) {
      _startForegroundPolling();
    } else {
      _etaPollTimer?.cancel();
      _etaPollTimer = null;
    }
  }

  void _startForegroundPolling() {
    _etaPollTimer?.cancel();
    _etaPollTimer = Timer.periodic(const Duration(seconds: 18), (_) {
      if (!mounted || !_isForeground || AppPrefs.instance.ecoDataSaver) return;
      final pos = _selectedStopPos;
      if (pos != null) {
        _fetchEtaForPosition(pos);
      }
    });
  }

  void _onPrefsChanged() {
    if (mounted) setState(() {});
  }

  void _switchDirection(DbRoute opposite) {
    final db = TransitDatabase.instance;
    setState(() {
      _currentRoute = opposite;
      _cachedBbiItems = BbiRuleEngine.instance.getInterchangeInfoForRoute(opposite);
      _bbiSearchController.clear();
      _bbiSearchQuery = '';
      _showAllBbi = false;
      _selectedStopPos = null;
      _stopEtas.clear();
      _loadingEtaPos.clear();
    });
    if (_showMap && opposite.stopIndices.isNotEmpty) {
      final midStop = db.stops[opposite.stopIndices[opposite.stopIndices.length ~/ 2]];
      try {
        _mapController.move(LatLng(midStop.lat, midStop.lng), 12.8);
      } catch (_) {}
    }
  }

  Future<void> _fetchEtaForPosition(int pos) async {
    if (_loadingEtaPos.contains(pos)) return;
    final db = TransitDatabase.instance;
    final r = _currentRoute;
    if (pos < 0 || pos >= r.stopIndices.length) return;
    final s = db.stops[r.stopIndices[pos]];

    setState(() => _loadingEtaPos.add(pos));
    final leg = RouteLeg(
      mode: r.mode,
      routeIdx: r.idx,
      stopIdx: s.idx,
      routeNo: r.routeNo,
      routeDisplay: db.routeDisplayName(r),
      fromName: s.nameZh,
      toName: r.destZh,
      stopsCount: 1,
      durationMin: 1,
      adultFare: r.fareAtPosition(pos),
      note: '',
      stopId: s.stopId,
      bound: r.bound,
      serviceType: r.serviceType,
      gtfsId: r.gtfsId,
      mtrLine: r.mode == TransportMode.mtr ? r.routeNo : null,
      mtrFromSta: r.mode == TransportMode.mtr ? s.stopId : null,
    );
    final etas = await HkGovApi.fetchEtaForLeg(leg, forceRefresh: true);
    if (!mounted || _currentRoute.idx != r.idx) return;
    setState(() {
      _loadingEtaPos.remove(pos);
      _stopEtas[pos] = etas;
    });
  }

  List<(int stopPos, String stopName, double fare)> _extractSectionFares(
    DbRoute r,
    List<DbStop> stops,
  ) {
    if (r.mode == TransportMode.mtr || r.fares.length <= 1) return [];
    final out = <(int, String, double)>[];
    double prev = r.fareAtPosition(0);
    for (int i = 1; i < stops.length; i++) {
      final f = r.fareAtPosition(i);
      if (f > 0 && f < prev - 0.05) {
        out.add((i, stops[i].nameZh, f));
        prev = f;
      }
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final db = TransitDatabase.instance;
    final prefs = AppPrefs.instance;
    final r = _currentRoute;
    final opposite = db.findOppositeRoute(r);
    final isFav = prefs.isRouteFavorite(r);
    final stops = r.stopIndices.map((idx) => db.stops[idx]).toList();
    final points = stops.map((s) => LatLng(s.lat, s.lng)).toList();
    final bbiItems = _cachedBbiItems;
    final sectionTiers = _extractSectionFares(r, stops);
    final sectionStartPositions = {for (final t in sectionTiers) t.$1: t.$3};
    final colorScheme = Theme.of(context).colorScheme;
    final fullFare = r.fares.isNotEmpty ? r.fares.first : 0.0;
    final nowHk = TransitDatabase.nowHongKong();
    final isNowRunning = db.isRouteOperating(r, nowHk);
    final statusBanner = r.statusAndScheduleBanner(nowHk, db.holidays);

    final center = points.isNotEmpty
        ? points[points.length ~/ 2]
        : const LatLng(22.3193, 114.1694);

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: r.mode.color,
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Text(
                    r.mode == TransportMode.mtr
                        ? db.routeDisplayName(r)
                        : '${r.mode.label} ${r.routeNo}',
                    style: TextStyle(
                      color: r.mode.textColor,
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '往 ${r.destZh}',
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            Row(
              children: [
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: isNowRunning ? const Color(0xFF059669) : Colors.grey,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    '$statusBanner${fullFare > 0 ? " · \$${fullFare.toStringAsFixed(1)}" : ""}',
                    style: TextStyle(
                      fontSize: 11,
                      color: colorScheme.onSurfaceVariant,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: isFav ? '取消收藏路線' : '收藏此路線',
            icon: Icon(
              isFav ? Icons.star : Icons.star_border,
              color: isFav ? Colors.amber.shade700 : null,
            ),
            onPressed: () async {
              final added = await prefs.toggleFavoriteRoute(r);
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(added
                      ? '已收藏 ${db.routeDisplayName(r)}（往${r.destZh}）'
                      : '已取消收藏路線'),
                  duration: const Duration(seconds: 1),
                ),
              );
            },
          ),
          IconButton(
            tooltip: _showMap ? '隱藏地圖' : '顯示地圖',
            icon: Icon(_showMap ? Icons.map : Icons.map_outlined),
            onPressed: () => setState(() => _showMap = !_showMap),
          ),
        ],
      ),
      body: Column(
        children: [
          if (_showMap && points.isNotEmpty)
            SizedBox(
              height: 215,
              child: Stack(
                children: [
                  FlutterMap(
                    mapController: _mapController,
                    options: MapOptions(
                      initialCenter: center,
                      initialZoom: 12.8,
                      minZoom: 11.0,
                      maxZoom: 18.5,
                      backgroundColor: HkMapTiles.darkMapBg,
                      interactionOptions: const InteractionOptions(
                        flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
                      ),
                    ),
                    children: [
                      ...HkMapTiles.buildTileLayers(
                        ecoDataSaver: prefs.ecoDataSaver,
                      ),
                      PolylineLayer(
                        polylines: [
                          Polyline(
                            points: points,
                            color: r.mode.color,
                            strokeWidth: 4.5,
                          ),
                        ],
                      ),
                      MarkerLayer(
                        markers: [
                          for (int i = 0; i < stops.length; i++)
                            if (i == 0 ||
                                i == stops.length - 1 ||
                                _selectedStopPos == i ||
                                sectionStartPositions.containsKey(i) ||
                                (stops.length <= 16))
                              Marker(
                                point: points[i],
                                width: _selectedStopPos == i ? 28 : 20,
                                height: _selectedStopPos == i ? 28 : 20,
                                child: GestureDetector(
                                  onTap: () {
                                    setState(() => _selectedStopPos = i);
                                    _fetchEtaForPosition(i);
                                  },
                                  child: Container(
                                    decoration: BoxDecoration(
                                      color: _selectedStopPos == i
                                          ? Colors.white
                                          : (sectionStartPositions.containsKey(i)
                                              ? const Color(0xFF0284C7)
                                              : r.mode.color),
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: _selectedStopPos == i
                                            ? const Color(0xFF14B8A6)
                                            : Colors.white,
                                        width: 2,
                                      ),
                                    ),
                                    alignment: Alignment.center,
                                    child: Text(
                                      '${i + 1}',
                                      style: TextStyle(
                                        fontSize: 9,
                                        fontWeight: FontWeight.bold,
                                        color: _selectedStopPos == i
                                            ? Colors.black87
                                            : Colors.white,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          if (widget.userGpsLocation != null)
                            Marker(
                              point: widget.userGpsLocation!,
                              width: 22,
                              height: 22,
                              child: Container(
                                decoration: BoxDecoration(
                                  color: Colors.blue,
                                  shape: BoxShape.circle,
                                  border: Border.all(color: Colors.white, width: 3),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                  Positioned(
                    top: 10,
                    right: 10,
                    child: HkMapTiles.northBadge(),
                  ),
                  Positioned(
                    left: 10,
                    bottom: 8,
                    child: HkMapTiles.attributionBadge(),
                  ),
                ],
              ),
            ),

          if (sectionTiers.isNotEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              color: const Color(0xFF0284C7).withValues(alpha: 0.09),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(top: 1),
                    child: Icon(
                      Icons.sell_outlined,
                      size: 13,
                      color: Color(0xFF0369A1),
                    ),
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      '分段收費：全程 \$${fullFare.toStringAsFixed(1)} → ${sectionTiers.map((t) => "${t.$2}起 \$${t.$3.toStringAsFixed(1)}").join(" → ")}',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF0369A1),
                      ),
                    ),
                  ),
                ],
              ),
            ),

          // Direction Info + Prominent ⇄ 往返切換 Capsule + Service Hours / Headway Bar
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '由 ${r.origZh} 開出 · 共 ${stops.length} 站',
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              color: isNowRunning
                                  ? const Color(0xFF059669)
                                  : Colors.grey,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 5),
                          Expanded(
                            child: Text(
                              statusBanner,
                              style: TextStyle(
                                fontSize: 11,
                                color: isNowRunning
                                    ? const Color(0xFF059669)
                                    : colorScheme.onSurfaceVariant,
                                fontWeight: FontWeight.w600,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                if (opposite != null)
                  FilledButton.tonalIcon(
                    onPressed: () => _switchDirection(opposite),
                    icon: const Icon(Icons.swap_horiz, size: 16),
                    label: const Text(
                      '往返切換',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                    ),
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      shape: const StadiumBorder(),
                    ),
                  )
                else
                  OutlinedButton(
                    onPressed: null,
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      shape: const StadiumBorder(),
                    ),
                    child: Text(
                      r.isCircular ? '循環線' : '單向線',
                      style: const TextStyle(fontSize: 11),
                    ),
                  ),
              ],
            ),
          ),

          Expanded(
            child: ListView(
              children: [
                if (bbiItems.isNotEmpty)
                  _buildBbiExpansionSection(context, db, bbiItems),
                const Divider(height: 1),
                for (int i = 0; i < stops.length; i++) ...[
                  if (sectionStartPositions.containsKey(i))
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                      color: const Color(0xFF0284C7).withValues(alpha: 0.14),
                      child: Text(
                        '▼ 分段收費起點：此站起登車收 \$${sectionStartPositions[i]!.toStringAsFixed(1)}（原全程 \$${fullFare.toStringAsFixed(1)}）',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF0369A1),
                        ),
                      ),
                    ),
                  _buildStopRow(i, stops[i], points[i], r, fullFare),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBbiExpansionSection(
    BuildContext context,
    TransitDatabase db,
    List<RouteBbiDisplayItem> bbiItems,
  ) {
    final colorScheme = Theme.of(context).colorScheme;
    final query = _bbiSearchQuery.trim().toLowerCase();
    final filtered = query.isEmpty
        ? bbiItems
        : bbiItems.where((it) {
            return it.partnerRouteNo.toLowerCase().contains(query) ||
                it.partnerDest.toLowerCase().contains(query) ||
                it.interchangeLocation.toLowerCase().contains(query) ||
                it.leg2FareLabel.toLowerCase().contains(query);
          }).toList();

    final displayCap = _showAllBbi ? filtered.length : 40;
    final shown = filtered.take(displayCap).toList();

    // Summarize up to 3 top named interchange stations in the collapsed subtitle
    final topHubs = <String>[];
    for (final it in bbiItems) {
      if (!it.interchangeLocation.startsWith('任何') &&
          !topHubs.contains(it.interchangeLocation)) {
        topHubs.add(it.interchangeLocation);
        if (topHubs.length >= 2) break;
      }
    }
    final subtitleText = topHubs.isNotEmpty
        ? '轉車站：${topHubs.join("、")}${bbiItems.length > 2 ? " 等" : ""}'
        : '點擊展開查閱可轉乘路線、第二程車資及轉車站';

    return ExpansionTile(
      dense: true,
      leading: const Icon(
        Icons.swap_horizontal_circle,
        color: Color(0xFFF59E0B),
        size: 22,
      ),
      title: Text(
        '轉乘優惠（可轉乘路線 · 第二程車資 · 轉車站）：${bbiItems.length} 項',
        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
      ),
      subtitle: Text(
        subtitleText,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 11, color: Colors.grey),
      ),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          child: TextField(
            controller: _bbiSearchController,
            onChanged: (val) => setState(() {
              _bbiSearchQuery = val;
              _showAllBbi = false;
            }),
            style: const TextStyle(fontSize: 12.5),
            decoration: InputDecoration(
              isDense: true,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              hintText: '搜尋可轉乘路線或轉車站（如 296A、隧道、港鐵）',
              hintStyle: const TextStyle(fontSize: 12),
              prefixIcon: const Icon(Icons.search, size: 17),
              suffixIcon: _bbiSearchQuery.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear, size: 16),
                      onPressed: () {
                        _bbiSearchController.clear();
                        setState(() {
                          _bbiSearchQuery = '';
                          _showAllBbi = false;
                        });
                      },
                    )
                  : null,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
          ),
        ),
        if (shown.isEmpty)
          const Padding(
            padding: EdgeInsets.fromLTRB(14, 4, 14, 14),
            child: Text(
              '找不到符合條件的轉乘優惠路線',
              style: TextStyle(fontSize: 12, color: Colors.grey),
            ),
          )
        else
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
            child: Column(
              children: [
                for (final item in shown)
                  _buildBbiItemCard(context, db, colorScheme, item),
                if (filtered.length > shown.length)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: TextButton.icon(
                      onPressed: () => setState(() => _showAllBbi = true),
                      icon: const Icon(Icons.expand_more, size: 16),
                      label: Text(
                        '顯示全部 ${filtered.length} 項轉乘優惠',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildBbiItemCard(
    BuildContext context,
    TransitDatabase db,
    ColorScheme colorScheme,
    RouteBbiDisplayItem item,
  ) {
    final isTram = item.partnerMode == null && item.partnerRouteNo == '香港電車';
    final badgeBg = isTram
        ? const Color(0xFF166534)
        : (item.partnerMode?.color ?? const Color(0xFF475569));
    final badgeFg = isTram
        ? Colors.white
        : (item.partnerMode?.textColor ?? Colors.white);
    final badgeLabel = isTram
        ? '電車'
        : (item.partnerMode == TransportMode.mtr
            ? '港鐵'
            : '${item.partnerMode?.label ?? ""} ${item.partnerRouteNo}'.trim());

    final isFreeOrRebate = item.leg2FareLabel.contains('免費') ||
        item.leg2FareLabel.contains('回贈');
    final pillColor =
        isFreeOrRebate ? const Color(0xFF059669) : const Color(0xFFD97706);

    final targetRoute = (item.partnerRouteIdx != null &&
            item.partnerRouteIdx! >= 0 &&
            item.partnerRouteIdx! < db.routes.length)
        ? db.routes[item.partnerRouteIdx!]
        : null;

    return Card(
      margin: const EdgeInsets.only(bottom: 6),
      elevation: 0,
      color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(
          color: colorScheme.outlineVariant.withValues(alpha: 0.45),
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: targetRoute == null
            ? null
            : () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => RouteDetailScreen(
                      route: targetRoute,
                      userGpsLocation: widget.userGpsLocation,
                      onPickPlaceForPlanner: widget.onPickPlaceForPlanner,
                    ),
                  ),
                );
              },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: badgeBg,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  badgeLabel,
                  style: TextStyle(
                    color: badgeFg,
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (item.partnerDest.isNotEmpty)
                      Text(
                        '往 ${item.partnerDest}',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    const SizedBox(height: 2),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 1.5),
                          child: Icon(
                            Icons.place_outlined,
                            size: 12,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(width: 3),
                        Expanded(
                          child: Text(
                            '轉車站：${item.interchangeLocation}',
                            style: TextStyle(
                              fontSize: 11,
                              color: colorScheme.onSurfaceVariant,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Icon(
                          Icons.schedule,
                          size: 11,
                          color: colorScheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 3),
                        Expanded(
                          child: Text(
                            '${item.timeLimitMinutes} 分鐘內 · ${item.sourceLabel}',
                            style: TextStyle(
                              fontSize: 10.5,
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(
                      color: pillColor.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: pillColor.withValues(alpha: 0.45),
                      ),
                    ),
                    child: Text(
                      item.leg2FareLabel,
                      style: TextStyle(
                        color: pillColor,
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  if (targetRoute != null)
                    const Padding(
                      padding: EdgeInsets.only(top: 4),
                      child: Icon(Icons.chevron_right, size: 15, color: Colors.grey),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStopRow(
    int i,
    DbStop s,
    LatLng point,
    DbRoute r,
    double fullFare,
  ) {
    final isSelected = _selectedStopPos == i;
    final fare = r.fareAtPosition(i);
    final isSection = r.mode != TransportMode.mtr && fullFare > fare + 0.05 && fare > 0;
    final etas = _stopEtas[i];
    final loadingEta = _loadingEtaPos.contains(i);
    final db = TransitDatabase.instance;

    return Container(
      color: isSelected
          ? Theme.of(context).colorScheme.primaryContainer.withValues(alpha: 0.35)
          : null,
      child: Column(
        children: [
          ListTile(
            dense: true,
            leading: CircleAvatar(
              radius: 13,
              backgroundColor: isSection ? const Color(0xFF0284C7) : r.mode.color,
              child: Text(
                '${i + 1}',
                style: TextStyle(
                  color: isSection ? Colors.white : r.mode.textColor,
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            title: Text(
              s.nameZh,
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
            ),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (s.nameEn.isNotEmpty)
                  Text(
                    s.nameEn,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11, color: Colors.grey),
                  ),
                if (loadingEta)
                  const Padding(
                    padding: EdgeInsets.only(top: 3),
                    child: Text('查詢即時到站時間中...',
                        style: TextStyle(fontSize: 11, color: Colors.blue)),
                  )
                else if (etas != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Row(
                      children: [
                        if (etas.isNotEmpty) ...[
                          Container(
                            width: 6,
                            height: 6,
                            decoration: const BoxDecoration(
                              color: Color(0xFF059669),
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 5),
                        ],
                        Expanded(
                          child: Text(
                            etas.isEmpty
                                ? '暫無即時班次資料（可能非服務時間）'
                                : '即時到站：${etas.map((e) => e.formatShort()).join(" / ")}',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: etas.isEmpty
                                  ? Colors.grey
                                  : const Color(0xFF059669),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            trailing: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (r.mode != TransportMode.mtr && fare > 0)
                  Text(
                    '\$${fare.toStringAsFixed(1)}',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                      color: isSection ? const Color(0xFF0369A1) : null,
                    ),
                  )
                else if (r.mode == TransportMode.mtr)
                  const Text('港鐵站', style: TextStyle(fontSize: 11, color: Colors.grey)),
                if (isSection)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0284C7).withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: const Text(
                      '分段收費',
                      style: TextStyle(
                        fontSize: 9,
                        color: Color(0xFF0369A1),
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
              ],
            ),
            onTap: () {
              setState(() => _selectedStopPos = i);
              if (_showMap) {
                _mapController.move(point, 16.0);
              }
              _fetchEtaForPosition(i);
            },
          ),
          if (isSelected && widget.onPickPlaceForPlanner != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(56, 0, 14, 8),
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  OutlinedButton.icon(
                    onPressed: () {
                      final place = TransitPlace.fromDbStop(
                        s,
                        routePreview: db.routePreviewForStop(s.idx),
                      );
                      widget.onPickPlaceForPlanner!(place, true);
                      Navigator.pop(context);
                    },
                    icon: const Icon(Icons.trip_origin, size: 14),
                    label: const Text('設為起點', style: TextStyle(fontSize: 12)),
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: () {
                      final place = TransitPlace.fromDbStop(
                        s,
                        routePreview: db.routePreviewForStop(s.idx),
                      );
                      widget.onPickPlaceForPlanner!(place, false);
                      Navigator.pop(context);
                    },
                    icon: const Icon(Icons.flag, size: 14),
                    label: const Text('設為目的地', style: TextStyle(fontSize: 12)),
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                  Builder(builder: (ctx) {
                    final place = TransitPlace.fromDbStop(
                      s,
                      routePreview: db.routePreviewForStop(s.idx),
                    );
                    final isFav = AppPrefs.instance.isPlaceFavorite(place.id);
                    return OutlinedButton.icon(
                      onPressed: () async {
                        final added =
                            await AppPrefs.instance.toggleFavoritePlace(place);
                        if (!ctx.mounted) return;
                        ScaffoldMessenger.of(ctx).showSnackBar(
                          SnackBar(
                            content: Text(added
                                ? '已收藏車站「${s.nameZh}」'
                                : '已取消收藏車站「${s.nameZh}」'),
                            duration: const Duration(seconds: 1),
                          ),
                        );
                      },
                      icon: Icon(
                        isFav ? Icons.star : Icons.star_border,
                        size: 14,
                        color: isFav ? Colors.amber.shade700 : null,
                      ),
                      label: Text(
                        isFav ? '已收藏' : '收藏車站',
                        style: const TextStyle(fontSize: 12),
                      ),
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                    );
                  }),
                ],
              ),
            ),
          const Divider(height: 1),
        ],
      ),
    );
  }
}
