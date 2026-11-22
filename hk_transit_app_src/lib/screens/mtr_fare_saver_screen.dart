import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import '../data/mtr_fare_savers.dart';
import '../models/transit_models.dart';
import '../services/app_prefs.dart';
import '../services/location_service.dart';
import '../services/transit_database.dart';
import '../widgets/hk_map_tiles.dart';

class MtrFareSaverTab extends StatefulWidget {
  final LatLng? userGpsLocation;
  final ValueChanged<LatLng> onUserGpsUpdated;
  final void Function(TransitPlace place, bool isOrigin) onPickPlaceForPlanner;

  const MtrFareSaverTab({
    super.key,
    required this.userGpsLocation,
    required this.onUserGpsUpdated,
    required this.onPickPlaceForPlanner,
  });

  @override
  State<MtrFareSaverTab> createState() => _MtrFareSaverTabState();
}

class _MtrFareSaverTabState extends State<MtrFareSaverTab> {
  final MapController _mapController = MapController();
  final TextEditingController _searchCtrl = TextEditingController();
  String _selectedRegion = '全部';
  String _query = '';
  bool _showMap = true;
  bool _sortByNearest = false;
  bool _locating = false;
  bool _showRules = false;
  String? _selectedId;

  static const Color _mtrBurgundy = Color(0xFFA61C3C);

  @override
  void initState() {
    super.initState();
    if (widget.userGpsLocation != null) {
      _sortByNearest = true;
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _locateMe() async {
    if (_locating) return;
    setState(() => _locating = true);
    final res = await LocationService.detectCurrentOrigin(forceRefresh: true);
    if (!mounted) return;
    setState(() => _locating = false);

    if (res.place != null) {
      final pt = LatLng(res.place!.lat, res.place!.lng);
      widget.onUserGpsUpdated(pt);
      setState(() {
        _sortByNearest = true;
        _selectedRegion = '全部';
      });
      if (_showMap) {
        try {
          _mapController.move(pt, 14.5);
        } catch (_) {}
      }
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(res.errorMessage ?? '無法取得 GPS 位置')),
      );
    }
  }

  double? _distanceMeters(MtrFareSaver fs) {
    final gps = widget.userGpsLocation;
    if (gps == null) return null;
    return TransitDatabase.distanceMeters(gps.latitude, gps.longitude, fs.lat, fs.lng);
  }

  String _formatDistance(double meters) {
    if (meters < 1000) return '${meters.round()}m';
    return '${(meters / 1000.0).toStringAsFixed(1)}km';
  }

  List<MtrFareSaver> _filteredSavers() {
    final q = _query.trim().toLowerCase();
    final list = kMtrFareSavers.where((fs) {
      if (_selectedRegion != '全部' && fs.region != _selectedRegion) {
        return false;
      }
      if (q.isEmpty) return true;
      return fs.nameZh.toLowerCase().contains(q) ||
          fs.nameEn.toLowerCase().contains(q) ||
          fs.spotDetail.toLowerCase().contains(q) ||
          fs.region.toLowerCase().contains(q) ||
          fs.stationNamesZh.any((s) => s.toLowerCase().contains(q)) ||
          fs.stationCodes.any((c) => c.toLowerCase() == q);
    }).toList();

    if (_sortByNearest && widget.userGpsLocation != null) {
      list.sort((a, b) {
        final da = _distanceMeters(a) ?? double.infinity;
        final db = _distanceMeters(b) ?? double.infinity;
        return da.compareTo(db);
      });
    }
    return list;
  }

  void _focusOnMap(MtrFareSaver fs) {
    setState(() {
      _selectedId = _selectedId == fs.id ? null : fs.id;
    });
    if (_showMap) {
      try {
        _mapController.move(LatLng(fs.lat, fs.lng), 15.8);
      } catch (_) {}
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final prefs = AppPrefs.instance;
    final savers = _filteredSavers();
    final gps = widget.userGpsLocation;

    final initialCenter = gps ?? const LatLng(22.3260, 114.1700);

    return Column(
      children: [
        // Collapsible Dark Minimalist Map of all MTR Fare Savers
        if (_showMap)
          SizedBox(
            height: 205,
            child: Stack(
              children: [
                FlutterMap(
                  mapController: _mapController,
                  options: MapOptions(
                    initialCenter: initialCenter,
                    initialZoom: gps != null ? 13.6 : 11.4,
                    minZoom: 10.2,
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
                    MarkerLayer(
                      markers: [
                        for (final fs in savers)
                          Marker(
                            point: LatLng(fs.lat, fs.lng),
                            width: _selectedId == fs.id ? 42 : 32,
                            height: _selectedId == fs.id ? 26 : 22,
                            child: GestureDetector(
                              onTap: () => _focusOnMap(fs),
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 160),
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: _selectedId == fs.id
                                      ? Colors.white
                                      : _mtrBurgundy,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(
                                    color: _selectedId == fs.id
                                        ? _mtrBurgundy
                                        : Colors.white.withValues(alpha: 0.9),
                                    width: _selectedId == fs.id ? 2.2 : 1.4,
                                  ),
                                ),
                                child: Text(
                                  '-\$${fs.discountHkd}',
                                  style: TextStyle(
                                    fontSize: _selectedId == fs.id ? 11 : 10,
                                    fontWeight: FontWeight.w800,
                                    color: _selectedId == fs.id
                                        ? _mtrBurgundy
                                        : Colors.white,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        if (gps != null)
                          Marker(
                            point: gps,
                            width: 18,
                            height: 18,
                            child: Container(
                              decoration: BoxDecoration(
                                color: const Color(0xFF2563EB),
                                shape: BoxShape.circle,
                                border: Border.all(color: Colors.white, width: 2.5),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
                Positioned(
                  top: 8,
                  right: 8,
                  child: Column(
                    children: [
                      HkMapTiles.northBadge(),
                      const SizedBox(height: 6),
                      Material(
                        color: const Color(0xDD111827),
                        borderRadius: BorderRadius.circular(8),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(8),
                          onTap: _locating ? null : _locateMe,
                          child: Padding(
                            padding: const EdgeInsets.all(7),
                            child: _locating
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Icon(
                                    Icons.my_location,
                                    size: 16,
                                    color: Colors.white,
                                  ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Positioned(
                  left: 8,
                  bottom: 6,
                  child: HkMapTiles.attributionBadge(),
                ),
              ],
            ),
          ),

        // Search + Map/Nearest controls
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchCtrl,
                  onChanged: (v) => setState(() => _query = v),
                  style: const TextStyle(fontSize: 13),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: '搜尋商場、地區或適用港鐵站',
                    hintStyle: const TextStyle(fontSize: 12.5),
                    prefixIcon: const Icon(Icons.search, size: 18),
                    suffixIcon: _query.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.close, size: 16),
                            onPressed: () {
                              _searchCtrl.clear();
                              setState(() => _query = '');
                            },
                          )
                        : null,
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              IconButton.outlined(
                tooltip: _showMap ? '收起地圖' : '顯示地圖',
                visualDensity: VisualDensity.compact,
                onPressed: () => setState(() => _showMap = !_showMap),
                icon: Icon(
                  _showMap ? Icons.map : Icons.map_outlined,
                  size: 18,
                ),
              ),
            ],
          ),
        ),

        // Region chips + Nearest toggle
        SizedBox(
          height: 36,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: FilterChip(
                  avatar: Icon(
                    Icons.near_me_outlined,
                    size: 14,
                    color: _sortByNearest && gps != null
                        ? colorScheme.primary
                        : null,
                  ),
                  label: const Text('最近優先', style: TextStyle(fontSize: 12)),
                  selected: _sortByNearest && gps != null,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) {
                    if (gps == null) {
                      _locateMe();
                    } else {
                      setState(() => _sortByNearest = !_sortByNearest);
                    }
                  },
                ),
              ),
              for (final region in kFareSaverRegions) ...[
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(
                      region == '全部'
                          ? '全部 (${kMtrFareSavers.length})'
                          : region,
                      style: const TextStyle(fontSize: 12),
                    ),
                    selected: _selectedRegion == region,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) => setState(() => _selectedRegion = region),
                  ),
                ),
              ],
            ],
          ),
        ),

        // Concise collapsible rules notice
        InkWell(
          onTap: () => setState(() => _showRules = !_showRules),
          child: Container(
            width: double.infinity,
            margin: const EdgeInsets.fromLTRB(12, 6, 12, 4),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: colorScheme.outlineVariant.withValues(alpha: 0.55),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.info_outline,
                      size: 14,
                      color: colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '成人八達通拍卡後，即日於指定港鐵站入閘即減 \$2（福田口岸減 \$3）',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    Icon(
                      _showRules
                          ? Icons.keyboard_arrow_up
                          : Icons.keyboard_arrow_down,
                      size: 16,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ],
                ),
                if (_showRules)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      '• 優惠只適用於拍卡當日由指定港鐵站出發的付費車程；若於其他港鐵站入閘，已拍卡的優惠將作廢。\n'
                      '• 不適用於小童／長者八達通、學生／殘疾人士個人八達通、都會票及機場快綫。\n'
                      '• 60–64 歲樂悠咭只適用於往來羅湖、落馬洲及馬場站車程（含福田口岸特惠站）。\n'
                      '• 可與早晨折扣優惠並用；如多於一次拍卡，僅以最後一次為準。',
                      style: TextStyle(
                        fontSize: 11,
                        height: 1.45,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),

        // Fare Saver list
        Expanded(
          child: savers.isEmpty
              ? const Center(
                  child: Text(
                    '找不到符合條件的港鐵特惠站',
                    style: TextStyle(fontSize: 13, color: Colors.grey),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
                  itemCount: savers.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 6),
                  itemBuilder: (context, index) {
                    final fs = savers[index];
                    final isSelected = _selectedId == fs.id;
                    final distM = _distanceMeters(fs);

                    return Container(
                      decoration: BoxDecoration(
                        color: colorScheme.surface,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: isSelected
                              ? _mtrBurgundy.withValues(alpha: 0.75)
                              : colorScheme.outlineVariant.withValues(alpha: 0.7),
                          width: isSelected ? 1.4 : 0.8,
                        ),
                      ),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: () => _focusOnMap(fs),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Container(
                                    width: 44,
                                    padding: const EdgeInsets.symmetric(vertical: 5),
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: _mtrBurgundy.withValues(alpha: 0.1),
                                      borderRadius: BorderRadius.circular(7),
                                      border: Border.all(
                                        color: _mtrBurgundy.withValues(alpha: 0.28),
                                      ),
                                    ),
                                    child: Text(
                                      '-\$${fs.discountHkd}',
                                      style: const TextStyle(
                                        color: _mtrBurgundy,
                                        fontSize: 13,
                                        fontWeight: FontWeight.w800,
                                        fontFeatures: [FontFeature.tabularFigures()],
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                fs.nameZh,
                                                style: const TextStyle(
                                                  fontSize: 14,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 6),
                                            Text(
                                              distM != null
                                                  ? _formatDistance(distM)
                                                  : fs.region,
                                              style: TextStyle(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w600,
                                                color: distM != null
                                                    ? colorScheme.primary
                                                    : colorScheme.onSurfaceVariant,
                                                fontFeatures: const [
                                                  FontFeature.tabularFigures()
                                                ],
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 3),
                                        Row(
                                          children: [
                                            Icon(
                                              Icons.place_outlined,
                                              size: 13,
                                              color: colorScheme.onSurfaceVariant,
                                            ),
                                            const SizedBox(width: 3),
                                            Expanded(
                                              child: Text(
                                                fs.spotDetail,
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  color: colorScheme.onSurfaceVariant,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 6),
                                        Wrap(
                                          spacing: 5,
                                          runSpacing: 4,
                                          crossAxisAlignment: WrapCrossAlignment.center,
                                          children: [
                                            Text(
                                              '適用入閘站',
                                              style: TextStyle(
                                                fontSize: 11,
                                                color: colorScheme.onSurfaceVariant,
                                              ),
                                            ),
                                            for (final sta in fs.stationNamesZh)
                                              Container(
                                                padding: const EdgeInsets.symmetric(
                                                  horizontal: 6,
                                                  vertical: 2,
                                                ),
                                                decoration: BoxDecoration(
                                                  color: colorScheme
                                                      .surfaceContainerHighest
                                                      .withValues(alpha: 0.7),
                                                  borderRadius:
                                                      BorderRadius.circular(5),
                                                ),
                                                child: Text(
                                                  '$sta站',
                                                  style: const TextStyle(
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                              ),
                                          ],
                                        ),
                                        if (fs.note != null) ...[
                                          const SizedBox(height: 5),
                                          Text(
                                            fs.note!,
                                            style: TextStyle(
                                              fontSize: 11,
                                              color: colorScheme.onSurfaceVariant,
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              if (isSelected) ...[
                                const Divider(height: 16),
                                Row(
                                  children: [
                                    Expanded(
                                      child: OutlinedButton.icon(
                                        onPressed: () =>
                                            widget.onPickPlaceForPlanner(
                                          fs.toTransitPlace(),
                                          true,
                                        ),
                                        icon: const Icon(Icons.trip_origin, size: 14),
                                        label: const Text(
                                          '設為起點',
                                          style: TextStyle(fontSize: 12),
                                        ),
                                        style: OutlinedButton.styleFrom(
                                          visualDensity: VisualDensity.compact,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: OutlinedButton.icon(
                                        onPressed: () =>
                                            widget.onPickPlaceForPlanner(
                                          fs.toTransitPlace(),
                                          false,
                                        ),
                                        icon: const Icon(Icons.flag_outlined, size: 14),
                                        label: const Text(
                                          '設為目的地',
                                          style: TextStyle(fontSize: 12),
                                        ),
                                        style: OutlinedButton.styleFrom(
                                          visualDensity: VisualDensity.compact,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
