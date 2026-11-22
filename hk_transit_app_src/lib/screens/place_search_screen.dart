import 'dart:async';
import 'package:flutter/material.dart';
import '../data/hk_landmarks.dart';
import '../models/transit_models.dart';
import '../services/app_prefs.dart';
import '../services/hk_gov_api.dart';
import '../services/location_service.dart';
import '../services/transit_database.dart';

class PlaceSearchScreen extends StatefulWidget {
  final String title;
  final bool allowGps;

  const PlaceSearchScreen({
    super.key,
    required this.title,
    this.allowGps = false,
  });

  @override
  State<PlaceSearchScreen> createState() => _PlaceSearchScreenState();
}

class _PlaceSearchScreenState extends State<PlaceSearchScreen> {
  final TextEditingController _controller = TextEditingController();
  PlaceCategory? _selectedCategory;
  bool _favoritesOnly = false;
  List<TransitPlace> _localResults = [];
  List<TransitPlace> _addressResults = [];
  bool _isSearchingAddress = false;
  bool _isLocatingGps = false;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    AppPrefs.instance.addListener(_onPrefsChanged);
    _runLocalSearch('');
  }

  @override
  void dispose() {
    AppPrefs.instance.removeListener(_onPrefsChanged);
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onPrefsChanged() {
    if (mounted) setState(() {});
  }

  void _runLocalSearch(String q) {
    final db = TransitDatabase.instance;
    if (!db.isLoaded) return;
    setState(() {
      _localResults = db.searchStops(
        q,
        categoryFilter: _selectedCategory,
        limit: 70,
      );
    });
  }

  void _onQueryChanged(String q) {
    _runLocalSearch(q);
    _debounce?.cancel();
    if (!_favoritesOnly && q.trim().length >= 2) {
      final delayMs = AppPrefs.instance.ecoDataSaver ? 550 : 350;
      _debounce = Timer(Duration(milliseconds: delayMs), () async {
        setState(() => _isSearchingAddress = true);
        final res = await HkGovApi.searchHkAddress(q);
        if (mounted) {
          setState(() {
            _addressResults = res;
            _isSearchingAddress = false;
          });
        }
      });
    } else {
      setState(() => _addressResults = []);
    }
  }

  Future<void> _selectCurrentGps() async {
    if (_isLocatingGps) return;
    setState(() => _isLocatingGps = true);
    final res = await LocationService.detectCurrentOrigin();
    if (!mounted) return;
    setState(() => _isLocatingGps = false);
    if (res.place != null) {
      Navigator.pop(context, res.place);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(res.errorMessage ?? 'GPS 定位失敗')),
      );
    }
  }

  IconData _iconForCategory(PlaceCategory cat) {
    switch (cat) {
      case PlaceCategory.mtr:
        return Icons.subway;
      case PlaceCategory.busStop:
        return Icons.directions_bus;
      case PlaceCategory.minibusStop:
        return Icons.airport_shuttle;
      case PlaceCategory.landmark:
        return Icons.place;
    }
  }

  Color _colorForCategory(PlaceCategory cat) {
    switch (cat) {
      case PlaceCategory.mtr:
        return const Color(0xFF9F1239);
      case PlaceCategory.busStop:
        return const Color(0xFFDC2626);
      case PlaceCategory.minibusStop:
        return const Color(0xFF15803D);
      case PlaceCategory.landmark:
        return const Color(0xFF2563EB);
    }
  }

  @override
  Widget build(BuildContext context) {
    final db = TransitDatabase.instance;
    final prefs = AppPrefs.instance;
    final favPlaces = prefs.favoritePlaces;
    final normQ = normalizeSearchText(_controller.text);
    final expandedQ = kHkEnglishShorthands[normQ] ?? normQ;

    List<TransitPlace> combined;
    if (_favoritesOnly) {
      combined = normQ.isEmpty
          ? favPlaces
          : favPlaces.where((p) {
              final text = normalizeSearchText('${p.nameZh} ${p.nameEn} ${p.subtitle}');
              return text.contains(normQ) || text.contains(expandedQ);
            }).toList();
    } else {
      final seenIds = <String>{};
      combined = <TransitPlace>[];
      // Show matching favorite places at the very top when query is empty
      if (normQ.isEmpty && _selectedCategory == null) {
        for (final fp in favPlaces) {
          if (seenIds.add(fp.id)) combined.add(fp);
        }
      }
      for (final p in _localResults) {
        if (seenIds.add(p.id)) combined.add(p);
      }
      if (_selectedCategory == null ||
          _selectedCategory == PlaceCategory.landmark) {
        for (final p in _addressResults) {
          if (seenIds.add(p.id)) combined.add(p);
        }
      }
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title, style: const TextStyle(fontSize: 16)),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: TextField(
              controller: _controller,
              autofocus: true,
              onChanged: _onQueryChanged,
              decoration: InputDecoration(
                hintText: '中英文搜尋地標／車站（如 海港城、IFC、Sha Tin、TST）...',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _controller.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          _controller.clear();
                          _onQueryChanged('');
                        },
                      )
                    : null,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                contentPadding: const EdgeInsets.symmetric(horizontal: 12),
              ),
            ),
          ),
          if (widget.allowGps)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: ListTile(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(
                    color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.4),
                  ),
                ),
                tileColor: Theme.of(context)
                    .colorScheme
                    .primaryContainer
                    .withValues(alpha: 0.35),
                dense: true,
                leading: _isLocatingGps
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(Icons.my_location,
                        color: Theme.of(context).colorScheme.primary),
                title: Text(
                  _isLocatingGps ? '正在透過 GPS 偵測你現時位置...' : '使用現時 GPS 位置作為起點',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                ),
                subtitle: const Text(
                  '自動搜尋附近 1km 內所有巴士、小巴及港鐵站',
                  style: TextStyle(fontSize: 11),
                ),
                onTap: _selectCurrentGps,
              ),
            ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                FilterChip(
                  avatar: Icon(
                    Icons.star,
                    size: 16,
                    color: _favoritesOnly ? null : Colors.amber.shade700,
                  ),
                  label: Text('常用收藏 (${favPlaces.length})'),
                  selected: _favoritesOnly,
                  onSelected: (_) {
                    setState(() {
                      _favoritesOnly = !_favoritesOnly;
                      if (_favoritesOnly) _selectedCategory = null;
                    });
                  },
                ),
                const SizedBox(width: 8),
                FilterChip(
                  label: Text('全部 (${db.stops.length + kHkLandmarks.length})'),
                  selected: !_favoritesOnly && _selectedCategory == null,
                  onSelected: (_) {
                    _favoritesOnly = false;
                    _selectedCategory = null;
                    _runLocalSearch(_controller.text);
                  },
                ),
                const SizedBox(width: 8),
                FilterChip(
                  avatar: const Icon(Icons.place, size: 15),
                  label: Text('熱門地標 (${kHkLandmarks.length})'),
                  selected: !_favoritesOnly &&
                      _selectedCategory == PlaceCategory.landmark,
                  onSelected: (_) {
                    _favoritesOnly = false;
                    _selectedCategory = PlaceCategory.landmark;
                    _runLocalSearch(_controller.text);
                  },
                ),
                const SizedBox(width: 8),
                for (final cat in [
                  PlaceCategory.mtr,
                  PlaceCategory.busStop,
                  PlaceCategory.minibusStop,
                ])
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: FilterChip(
                      label: Text(cat.label),
                      selected: !_favoritesOnly && _selectedCategory == cat,
                      onSelected: (_) {
                        _favoritesOnly = false;
                        _selectedCategory = cat;
                        _runLocalSearch(_controller.text);
                      },
                    ),
                  ),
              ],
            ),
          ),
          if (_isSearchingAddress) const LinearProgressIndicator(minHeight: 2),
          const Divider(height: 1),
          Expanded(
            child: combined.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        _favoritesOnly
                            ? '暫未收藏常用站點或地標，點擊清單右側的星號即可收藏'
                            : '找不到相關地標或車站，請嘗試輸入商場、醫院、大學、站名或路線號',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.grey),
                      ),
                    ),
                  )
                : ListView.separated(
                    itemCount: combined.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, index) {
                      final p = combined[index];
                      final color = _colorForCategory(p.category);
                      final isFav = prefs.isPlaceFavorite(p.id);
                      return ListTile(
                        leading: CircleAvatar(
                          backgroundColor: color.withValues(alpha: 0.14),
                          child: Icon(_iconForCategory(p.category), color: color, size: 20),
                        ),
                        title: Row(
                          children: [
                            Expanded(
                              child: Text(
                                p.nameZh,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 14,
                                ),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: color.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                p.category.label,
                                style: TextStyle(
                                  fontSize: 10,
                                  color: color,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                        subtitle: Text(
                          (p.nameEn.isNotEmpty &&
                                  !p.subtitle
                                      .toLowerCase()
                                      .contains(p.nameEn.toLowerCase()))
                              ? '${p.nameEn}\n${p.subtitle}'
                              : p.subtitle,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12),
                        ),
                        trailing: IconButton(
                          tooltip: isFav ? '取消收藏' : '加入常用收藏',
                          icon: Icon(
                            isFav ? Icons.star : Icons.star_border,
                            color: isFav ? Colors.amber.shade700 : Colors.grey,
                          ),
                          onPressed: () async {
                            final added = await prefs.toggleFavoritePlace(p);
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(added
                                    ? '已收藏「${p.nameZh}」'
                                    : '已取消收藏「${p.nameZh}」'),
                                duration: const Duration(seconds: 1),
                              ),
                            );
                          },
                        ),
                        onTap: () => Navigator.pop(context, p),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
