import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import 'models/transit_models.dart';
import 'screens/mtr_fare_saver_screen.dart';
import 'screens/nearby_map_screen.dart';
import 'screens/place_search_screen.dart';
import 'screens/route_detail_screen.dart';
import 'screens/route_search_screen.dart';
import 'screens/traffic_news_screen.dart';
import 'services/app_prefs.dart';
import 'services/fare_calculator.dart';
import 'services/hk_gov_api.dart';
import 'services/hot_update_service.dart';
import 'services/location_service.dart';
import 'services/route_planner.dart';
import 'services/transit_database.dart';

void main() {
  runApp(const HkTransitApp());
}

class HkTransitApp extends StatefulWidget {
  const HkTransitApp({super.key});

  @override
  State<HkTransitApp> createState() => _HkTransitAppState();
}

class _HkTransitAppState extends State<HkTransitApp> {
  @override
  void initState() {
    super.initState();
    AppPrefs.instance.ensureLoaded().then((_) {
      HotUpdateService.instance.init();
    });
    AppPrefs.instance.addListener(_onPrefsChanged);
  }

  @override
  void dispose() {
    AppPrefs.instance.removeListener(_onPrefsChanged);
    super.dispose();
  }

  void _onPrefsChanged() {
    if (mounted) setState(() {});
  }

  ThemeData _buildLightTheme() {
    const primary = Color(0xFF0F5257);
    const canvas = Color(0xFFF3F5F7);
    const cardBg = Color(0xFFFFFFFF);
    const border = Color(0xFFE2E8F0);
    const ink = Color(0xFF0F172A);
    const muted = Color(0xFF64748B);

    final scheme = ColorScheme.fromSeed(
      seedColor: primary,
      brightness: Brightness.light,
    ).copyWith(
      primary: primary,
      onPrimary: Colors.white,
      surface: cardBg,
      onSurface: ink,
      onSurfaceVariant: muted,
      surfaceContainerHighest: const Color(0xFFEDF1F5),
      outlineVariant: border,
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: canvas,
      appBarTheme: const AppBarTheme(
        backgroundColor: cardBg,
        foregroundColor: ink,
        elevation: 0,
        scrolledUnderElevation: 0.5,
        surfaceTintColor: Colors.transparent,
        centerTitle: false,
      ),
      cardTheme: CardThemeData(
        color: cardBg,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: const BorderSide(color: border, width: 0.8),
        ),
      ),
      dividerTheme: const DividerThemeData(
        color: Color(0xFFE5E9F0),
        thickness: 0.8,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: const Color(0xFFF8FAFC),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(9),
          borderSide: const BorderSide(color: border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(9),
          borderSide: const BorderSide(color: border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(9),
          borderSide: const BorderSide(color: primary, width: 1.4),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: cardBg,
        selectedColor: primary.withValues(alpha: 0.12),
        side: const BorderSide(color: border, width: 0.8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        showCheckmark: false,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: primary,
          foregroundColor: Colors.white,
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
          minimumSize: const Size(0, 44),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: ink,
          side: const BorderSide(color: border),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 64,
        backgroundColor: cardBg,
        surfaceTintColor: Colors.transparent,
        indicatorColor: primary.withValues(alpha: 0.12),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final active = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 11,
            fontWeight: active ? FontWeight.w700 : FontWeight.w500,
            color: active ? primary : muted,
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final active = states.contains(WidgetState.selected);
          return IconThemeData(
            size: 21,
            color: active ? primary : muted,
          );
        }),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          visualDensity: VisualDensity.compact,
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          ),
          side: const WidgetStatePropertyAll(BorderSide(color: border)),
        ),
      ),
    );
  }

  ThemeData _buildDarkTheme() {
    const primary = Color(0xFF2DD4BF);
    const canvas = Color(0xFF0D1117);
    const cardBg = Color(0xFF161B22);
    const border = Color(0xFF2B3440);
    const ink = Color(0xFFF0F6FC);
    const muted = Color(0xFF8B949E);

    final scheme = ColorScheme.fromSeed(
      seedColor: primary,
      brightness: Brightness.dark,
    ).copyWith(
      primary: primary,
      onPrimary: const Color(0xFF042F2E),
      surface: cardBg,
      onSurface: ink,
      onSurfaceVariant: muted,
      surfaceContainerHighest: const Color(0xFF21262D),
      outlineVariant: border,
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: canvas,
      appBarTheme: const AppBarTheme(
        backgroundColor: cardBg,
        foregroundColor: ink,
        elevation: 0,
        scrolledUnderElevation: 0.5,
        surfaceTintColor: Colors.transparent,
        centerTitle: false,
      ),
      cardTheme: CardThemeData(
        color: cardBg,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: const BorderSide(color: border, width: 0.8),
        ),
      ),
      dividerTheme: const DividerThemeData(
        color: border,
        thickness: 0.8,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: const Color(0xFF0D1117),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(9),
          borderSide: const BorderSide(color: border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(9),
          borderSide: const BorderSide(color: border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(9),
          borderSide: const BorderSide(color: primary, width: 1.4),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: cardBg,
        selectedColor: primary.withValues(alpha: 0.18),
        side: const BorderSide(color: border, width: 0.8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        showCheckmark: false,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: primary,
          foregroundColor: const Color(0xFF042F2E),
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
          minimumSize: const Size(0, 44),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: ink,
          side: const BorderSide(color: border),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 64,
        backgroundColor: cardBg,
        surfaceTintColor: Colors.transparent,
        indicatorColor: primary.withValues(alpha: 0.16),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final active = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 11,
            fontWeight: active ? FontWeight.w700 : FontWeight.w500,
            color: active ? primary : muted,
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final active = states.contains(WidgetState.selected);
          return IconThemeData(
            size: 21,
            color: active ? primary : muted,
          );
        }),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          visualDensity: VisualDensity.compact,
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          ),
          side: const WidgetStatePropertyAll(BorderSide(color: border)),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scale = AppPrefs.instance.fontSize.scaleFactor;
    return MaterialApp(
      title: '香港交通智選',
      debugShowCheckedModeBanner: false,
      builder: (context, child) {
        final mq = MediaQuery.of(context);
        return MediaQuery(
          data: mq.copyWith(textScaler: TextScaler.linear(scale)),
          child: child ?? const SizedBox.shrink(),
        );
      },
      theme: _buildLightTheme(),
      darkTheme: _buildDarkTheme(),
      home: const TransitHomePage(),
    );
  }
}

class TransitHomePage extends StatefulWidget {
  const TransitHomePage({super.key});

  @override
  State<TransitHomePage> createState() => _TransitHomePageState();
}

class _TransitHomePageState extends State<TransitHomePage> {
  int _currentTab = 0; // 0: 規劃, 1: 路線, 2: 特惠站, 3: 地圖, 4: 消息

  bool _dbReady = false;
  String? _dbError;
  TransitPlace? _origin;
  TransitPlace? _dest;
  LatLng? _userGpsLocation;
  double _searchRadiusMeters = 400; // Walking search radius up to 1 km (1000m)

  PassengerType _passengerType = PassengerType.adult;
  PaymentMethod _paymentMethod = PaymentMethod.octopus;
  DateTime? _customDepartureHk;

  final Set<TransportMode> _enabledModes = {
    TransportMode.kmb,
    TransportMode.ctb,
    TransportMode.mtr,
    TransportMode.lwb,
    TransportMode.gmb,
    TransportMode.kmbCtb,
    TransportMode.redVan,
  };

  String _sortBy = 'balanced'; // balanced, cheapest, fastest, transfers
  bool _showAdvancedFilters = false;
  final ScrollController _plannerScrollCtrl = ScrollController();
  final GlobalKey _routeListKey = GlobalKey();
  List<RouteOption> _routes = [];
  bool _hasSearched = false;
  bool _isPlanning = false;
  bool _isLocatingGps = false;
  DateTime? _lastUpdated;
  final Set<String> _expandedIds = {};
  final Set<String> _loadingEtaRouteIds = {};

  @override
  void initState() {
    super.initState();
    AppPrefs.instance.addListener(_onPrefsChanged);
    _initDatabase();
  }

  @override
  void dispose() {
    _plannerScrollCtrl.dispose();
    AppPrefs.instance.removeListener(_onPrefsChanged);
    super.dispose();
  }

  void _onPrefsChanged() {
    if (mounted) setState(() {});
  }

  void _focusHighlightedRoute({
    required String sortKey,
    required RouteOption target,
  }) {
    setState(() {
      _sortBy = sortKey;
      _expandedIds
        ..clear()
        ..add(target.id);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _routeListKey.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(
          ctx,
          duration: const Duration(milliseconds: 350),
          curve: Curves.easeOutCubic,
          alignment: 0.04,
        );
      }
    });
  }

  String _advancedFilterSummary() {
    const coreModes = [
      TransportMode.kmb,
      TransportMode.ctb,
      TransportMode.mtr,
      TransportMode.lwb,
      TransportMode.gmb,
      TransportMode.redVan,
    ];
    final activeCount = coreModes.where(_enabledModes.contains).length;
    final modeText = activeCount == coreModes.length
        ? '全部交通工具'
        : '已選 $activeCount 種交通';
    final weatherText = AppPrefs.instance.badWeatherMode ? ' · 惡劣天氣' : '';
    return '${_searchRadiusMeters.round()}m · $modeText$weatherText';
  }

  Future<void> _initDatabase() async {
    try {
      await AppPrefs.instance.ensureLoaded();
      final db = TransitDatabase.instance;
      await db.ensureLoaded();
      if (!mounted) return;
      setState(() {
        _dbReady = true;
        _dbError = null;
        _origin = db.getStopPlaceById('SHT') ??
            TransitPlace.fromDbStop(db.stops.first);
        _dest = db.getStopPlaceById('CEN') ??
            TransitPlace.fromDbStop(db.stops.last);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _dbError = '載入車站資料失敗：$e';
      });
    }
  }

  DateTime _effectiveDepartureHk() =>
      _customDepartureHk ?? TransitDatabase.nowHongKong();

  String _formatDepartureLabel() {
    if (_customDepartureHk == null) {
      final now = TransitDatabase.nowHongKong();
      return '現在出發 (${now.hour.toString().padLeft(2, "0")}:${now.minute.toString().padLeft(2, "0")})';
    }
    final dt = _customDepartureHk!;
    const days = ['日', '一', '二', '三', '四', '五', '六', '日'];
    final dName = days[dt.weekday];
    final now = TransitDatabase.nowHongKong();
    final isToday =
        dt.year == now.year && dt.month == now.month && dt.day == now.day;
    final datePart = isToday
        ? '今日(星期$dName)'
        : '${dt.month}/${dt.day}(星期$dName)';
    return '$datePart ${dt.hour.toString().padLeft(2, "0")}:${dt.minute.toString().padLeft(2, "0")}';
  }

  Future<void> _pickDepartureTime() async {
    final now = TransitDatabase.nowHongKong();
    final current = _customDepartureHk ?? now;

    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(
              title: Text(
                '選擇出發時間（自動過濾該日及時段不服務路線）',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.access_time_filled),
              title: const Text('現在出發'),
              subtitle: const Text('使用即時香港時間及實時到站時間'),
              onTap: () => Navigator.pop(ctx, 'NOW'),
            ),
            ListTile(
              leading: const Icon(Icons.calendar_month),
              title: const Text('自訂日期及時間'),
              subtitle: const Text('可選擇今日或其他日子（星期一至日／公眾假期）及出發時間'),
              onTap: () => Navigator.pop(ctx, 'CUSTOM'),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );

    if (choice == null || !mounted) return;
    if (choice == 'NOW') {
      setState(() => _customDepartureHk = null);
    } else if (choice == 'CUSTOM') {
      final todayLocal = DateTime(now.year, now.month, now.day);
      final initialDate = DateTime(current.year, current.month, current.day);
      final pickedDate = await showDatePicker(
        context: context,
        initialDate: initialDate.isBefore(todayLocal.subtract(const Duration(days: 7)))
            ? todayLocal
            : initialDate,
        firstDate: todayLocal.subtract(const Duration(days: 7)),
        lastDate: todayLocal.add(const Duration(days: 90)),
        helpText: '選擇出發日期',
      );
      if (pickedDate == null || !mounted) return;

      final pickedTime = await showTimePicker(
        context: context,
        initialTime: TimeOfDay(hour: current.hour, minute: current.minute),
        helpText: '選擇出發時間',
      );
      if (pickedTime == null || !mounted) return;

      setState(() {
        _customDepartureHk = DateTime.utc(
          pickedDate.year,
          pickedDate.month,
          pickedDate.day,
          pickedTime.hour,
          pickedTime.minute,
        );
      });
    }
  }

  Future<void> _planRoutes({bool explicitRefresh = false}) async {
    if (_origin == null || _dest == null || _isPlanning) return;
    setState(() {
      _isPlanning = true;
      _hasSearched = true;
    });
    await AppPrefs.instance.recordRecentTrip(_origin!, _dest!);
    final shouldFetchEta = !AppPrefs.instance.ecoDataSaver || explicitRefresh;
    final options = await RoutePlanner.planRoutes(
      _origin!,
      _dest!,
      searchRadiusMeters: _searchRadiusMeters.clamp(150.0, 1000.0),
      departureTimeHk: _effectiveDepartureHk(),
      paymentMethod: _paymentMethod,
      enabledModes: _enabledModes.length < 6 ? _enabledModes : null,
      includeRedVan: _enabledModes.contains(TransportMode.redVan),
      fetchLiveEta: shouldFetchEta,
      forceRefreshEta: explicitRefresh,
    );
    if (!mounted) return;
    setState(() {
      _routes = options;
      _isPlanning = false;
      _lastUpdated = DateTime.now();
      final visible = _getFilteredSortedRoutes();
      _expandedIds
        ..clear()
        ..addAll(visible.isNotEmpty ? [visible.first.id] : []);
    });
  }

  Future<void> _fetchLiveEtaForSingleRoute(RouteOption opt) async {
    if (_loadingEtaRouteIds.contains(opt.id)) return;
    setState(() => _loadingEtaRouteIds.add(opt.id));
    final transitLegs = opt.legs
        .where((l) => l.mode != TransportMode.walk && l.mode != TransportMode.redVan)
        .toList();
    await Future.wait(transitLegs.map((leg) async {
      final liveEtas = await HkGovApi.fetchEtaForLeg(leg, forceRefresh: true);
      if (liveEtas.isNotEmpty) {
        leg.etas = liveEtas;
      }
    }));
    if (!mounted) return;
    setState(() => _loadingEtaRouteIds.remove(opt.id));
  }

  void _openSettingsSheet() {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        return AnimatedBuilder(
          animation: AppPrefs.instance,
          builder: (context, _) {
            final prefs = AppPrefs.instance;
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 4, 18, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '顯示字體與省電設定',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 14),
                    const Text(
                      '字體大小（即時套用至全應用程式）',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<AppFontSize>(
                        segments: const [
                          ButtonSegment(
                            value: AppFontSize.small,
                            label: Text('小字體'),
                          ),
                          ButtonSegment(
                            value: AppFontSize.medium,
                            label: Text('中（標準）'),
                          ),
                          ButtonSegment(
                            value: AppFontSize.large,
                            label: Text('大字體'),
                          ),
                        ],
                        selected: {prefs.fontSize},
                        onSelectionChanged: (s) => prefs.setFontSize(s.first),
                      ),
                    ),
                    const SizedBox(height: 14),
                    const Divider(height: 1),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      secondary: Icon(
                        prefs.ecoDataSaver ? Icons.eco : Icons.eco_outlined,
                        color: prefs.ecoDataSaver
                            ? const Color(0xFF059669)
                            : Colors.grey,
                      ),
                      title: const Text(
                        '省電省數據模式',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: const Text(
                        '首次規劃不自動抓取 ETA（按「重新分析路線／更新班次」或展開路線時抓取一次）、地圖改用單層低流量圖磚、延長交通消息及 GPS 快取。',
                        style: TextStyle(fontSize: 12),
                      ),
                      value: prefs.ecoDataSaver,
                      onChanged: (v) => prefs.setEcoDataSaver(v),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _useGpsAsOrigin() async {
    if (_isLocatingGps) return;
    setState(() => _isLocatingGps = true);
    final res = await LocationService.detectCurrentOrigin();
    if (!mounted) return;
    setState(() => _isLocatingGps = false);

    if (res.place != null) {
      setState(() {
        _origin = res.place;
        _userGpsLocation = LatLng(res.place!.lat, res.place!.lng);
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('已用 GPS 設定起點：${res.place!.nameZh}'),
          duration: const Duration(seconds: 2),
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res.errorMessage ?? 'GPS 定位失敗'),
          duration: const Duration(seconds: 3),
        ),
      );
    }
  }

  Future<void> _pickPlace(bool isOrigin) async {
    if (!_dbReady) return;
    final picked = await Navigator.push<TransitPlace>(
      context,
      MaterialPageRoute(
        builder: (_) => PlaceSearchScreen(
          title: isOrigin ? '選擇起點（地標/港鐵/巴士/小巴）' : '選擇目的地（地標/港鐵/巴士/小巴）',
          allowGps: isOrigin,
        ),
      ),
    );
    if (picked != null) {
      setState(() {
        if (isOrigin) {
          _origin = picked;
          if (picked.isGps) {
            _userGpsLocation = LatLng(picked.lat, picked.lng);
          }
        } else {
          _dest = picked;
        }
      });
    }
  }

  void _setPlaceFromSubTab(TransitPlace place, bool isOrigin) {
    setState(() {
      if (isOrigin) {
        _origin = place;
      } else {
        _dest = place;
      }
      _currentTab = 0;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('已將「${place.nameZh}」設為${isOrigin ? "起點" : "目的地"}'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  void _swapPlaces() {
    if (_origin == null || _dest == null) return;
    setState(() {
      final tmp = _origin;
      _origin = _dest;
      _dest = tmp;
    });
  }

  double _fareFor(RouteOption opt) =>
      FareCalculator.calculateOptionFare(opt, _passengerType, applyDiscount: true);

  double _origFareFor(RouteOption opt) =>
      FareCalculator.calculateOptionFare(opt, _passengerType, applyDiscount: false);

  bool _modeEnabled(TransportMode mode) {
    if (mode == TransportMode.walk) return true;
    if (mode == TransportMode.kmbCtb) {
      return _enabledModes.contains(TransportMode.kmb) ||
          _enabledModes.contains(TransportMode.ctb);
    }
    return _enabledModes.contains(mode);
  }

  List<RouteOption> _getFilteredSortedRoutes() {
    final filtered = _routes.where((r) {
      return r.legs.every((l) => _modeEnabled(l.mode));
    }).toList();

    filtered.sort((a, b) {
      final fa = _fareFor(a);
      final fb = _fareFor(b);
      if (_sortBy == 'cheapest') {
        return fa != fb ? fa.compareTo(fb) : a.totalTimeMin.compareTo(b.totalTimeMin);
      }
      if (_sortBy == 'fastest') {
        return a.totalTimeMin != b.totalTimeMin
            ? a.totalTimeMin.compareTo(b.totalTimeMin)
            : fa.compareTo(fb);
      }
      if (_sortBy == 'transfers') {
        return a.transfers != b.transfers
            ? a.transfers.compareTo(b.transfers)
            : a.totalTimeMin.compareTo(b.totalTimeMin);
      }
      final sa = fa * 1.4 + a.totalTimeMin * 0.85 + a.transfers * 4;
      final sb = fb * 1.4 + b.totalTimeMin * 0.85 + b.transfers * 4;
      return sa.compareTo(sb);
    });
    return filtered;
  }

  Widget _buildActiveBody(BuildContext context, TransitDatabase db) {
    switch (_currentTab) {
      case 0:
        return _buildPlannerTab(context, db);
      case 1:
        return RouteSearchTab(
          userGpsLocation: _userGpsLocation,
          onPickPlaceForPlanner: _setPlaceFromSubTab,
        );
      case 2:
        return MtrFareSaverTab(
          userGpsLocation: _userGpsLocation,
          onUserGpsUpdated: (pt) => setState(() => _userGpsLocation = pt),
          onPickPlaceForPlanner: _setPlaceFromSubTab,
        );
      case 3:
        // Mounted directly when active so FlutterMap initializes with real viewport size & loads tiles immediately!
        return NearbyMapTab(
          initialCenter: LatLng(
            _origin?.lat ?? 22.3193,
            _origin?.lng ?? 114.1694,
          ),
          userGpsLocation: _userGpsLocation,
          searchRadiusMeters: _searchRadiusMeters,
          onRadiusChanged: (v) => setState(() => _searchRadiusMeters = v),
          onUserGpsUpdated: (pt) => setState(() => _userGpsLocation = pt),
          onPickPlaceForPlanner: _setPlaceFromSubTab,
        );
      case 4:
        return const TrafficNewsTab();
      default:
        return _buildPlannerTab(context, db);
    }
  }

  @override
  Widget build(BuildContext context) {
    final db = TransitDatabase.instance;

    if (_dbError != null) {
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.error_outline, size: 42, color: Colors.red),
                const SizedBox(height: 12),
                Text(_dbError!, textAlign: TextAlign.center),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: () {
                    setState(() => _dbError = null);
                    _initDatabase();
                  },
                  child: const Text('重試'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (!_dbReady) {
      return const Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(strokeWidth: 2.5),
              SizedBox(height: 14),
              Text('載入車站資料中...', style: TextStyle(fontSize: 13)),
            ],
          ),
        ),
      );
    }

    const tabTitles = [
      '香港交通智選',
      '路線及車站',
      '港鐵特惠站',
      '附近地圖',
      '特別交通消息',
    ];
    final prefs = AppPrefs.instance;
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 52,
        title: Text(
          tabTitles[_currentTab],
          style: const TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 17,
            letterSpacing: -0.2,
          ),
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(0.8),
          child: Divider(
            height: 0.8,
            thickness: 0.8,
            color: colorScheme.outlineVariant,
          ),
        ),
        actions: [
          if (prefs.ecoDataSaver)
            Tooltip(
              message: '省電模式',
              child: Padding(
                padding: const EdgeInsets.only(right: 4),
                child: Icon(Icons.eco_outlined, size: 17, color: Colors.green.shade700),
              ),
            ),
          IconButton(
            tooltip: '顯示及設定（字體：${prefs.fontSize.label}）',
            icon: const Icon(Icons.tune, size: 20),
            onPressed: _openSettingsSheet,
          ),
          if (_currentTab == 0 && _hasSearched)
            IconButton(
              tooltip: '更新班次',
              icon: const Icon(Icons.refresh, size: 20),
              onPressed: () => _planRoutes(explicitRefresh: true),
            ),
        ],
      ),
      body: _buildActiveBody(context, db),
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: colorScheme.outlineVariant, width: 0.8),
          ),
        ),
        child: NavigationBar(
          selectedIndex: _currentTab,
          onDestinationSelected: (idx) => setState(() => _currentTab = idx),
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.alt_route_outlined),
              selectedIcon: Icon(Icons.alt_route),
              label: '規劃',
            ),
            NavigationDestination(
              icon: Icon(Icons.directions_bus_outlined),
              selectedIcon: Icon(Icons.directions_bus),
              label: '路線',
            ),
            NavigationDestination(
              icon: Icon(Icons.confirmation_number_outlined),
              selectedIcon: Icon(Icons.confirmation_number),
              label: '特惠站',
            ),
            NavigationDestination(
              icon: Icon(Icons.map_outlined),
              selectedIcon: Icon(Icons.map),
              label: '地圖',
            ),
            NavigationDestination(
              icon: Icon(Icons.notifications_none),
              selectedIcon: Icon(Icons.notifications),
              label: '消息',
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPlannerTab(BuildContext context, TransitDatabase db) {
    final colorScheme = Theme.of(context).colorScheme;
    final prefs = AppPrefs.instance;
    final visibleRoutes = _getFilteredSortedRoutes();

    RouteOption? cheapest;
    RouteOption? fastest;
    if (visibleRoutes.isNotEmpty) {
      final cheapestList = [...visibleRoutes]
        ..sort((a, b) => _fareFor(a).compareTo(_fareFor(b)));
      final fastestList = [...visibleRoutes]
        ..sort((a, b) => a.totalTimeMin.compareTo(b.totalTimeMin));
      cheapest = cheapestList.first;
      fastest = fastestList.first;
    }

    final originFav = _origin != null && prefs.isPlaceFavorite(_origin!.id);
    final destFav = _dest != null && prefs.isPlaceFavorite(_dest!.id);

    return RefreshIndicator(
      onRefresh: () => _planRoutes(explicitRefresh: true),
      child: ListView(
        controller: _plannerScrollCtrl,
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 20),
        children: [
          // Origin -> Destination Transit Input Card
          Container(
            decoration: BoxDecoration(
              color: colorScheme.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: colorScheme.outlineVariant, width: 0.8),
            ),
            padding: const EdgeInsets.fromLTRB(12, 10, 10, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    // Vertical transit route track connecting origin to destination
                    SizedBox(
                      width: 16,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 9,
                            height: 9,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: const Color(0xFF059669),
                                width: 2.2,
                              ),
                            ),
                          ),
                          Container(
                            width: 1.5,
                            height: 36,
                            margin: const EdgeInsets.symmetric(vertical: 3),
                            color: colorScheme.outlineVariant,
                          ),
                          Container(
                            width: 9,
                            height: 9,
                            decoration: const BoxDecoration(
                              color: Color(0xFFDC2626),
                              shape: BoxShape.circle,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        children: [
                          SizedBox(
                            height: 44,
                            child: Row(
                              children: [
                                Expanded(
                                  child: _buildPlaceTile(
                                    label: _origin!.isGps
                                        ? '起點 · 目前位置'
                                        : '搜尋起點 / 地標 / 車站',
                                    place: _origin!,
                                    onTap: () => _pickPlace(true),
                                  ),
                                ),
                                if (!_origin!.isGps)
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    constraints: const BoxConstraints(
                                      minWidth: 30,
                                      minHeight: 30,
                                    ),
                                    padding: EdgeInsets.zero,
                                    tooltip: originFav ? '取消收藏起點' : '收藏此起點',
                                    icon: Icon(
                                      originFav ? Icons.star : Icons.star_border,
                                      size: 17,
                                      color: originFav
                                          ? Colors.amber.shade700
                                          : colorScheme.onSurfaceVariant,
                                    ),
                                    onPressed: () =>
                                        prefs.toggleFavoritePlace(_origin!),
                                  ),
                                IconButton(
                                  visualDensity: VisualDensity.compact,
                                  constraints: const BoxConstraints(
                                    minWidth: 32,
                                    minHeight: 32,
                                  ),
                                  padding: EdgeInsets.zero,
                                  tooltip: '使用目前 GPS 位置',
                                  onPressed: _isLocatingGps ? null : _useGpsAsOrigin,
                                  icon: _isLocatingGps
                                      ? const SizedBox(
                                          width: 15,
                                          height: 15,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : Icon(
                                          Icons.my_location,
                                          size: 17,
                                          color: colorScheme.primary,
                                        ),
                                ),
                              ],
                            ),
                          ),
                          const Divider(height: 6),
                          SizedBox(
                            height: 44,
                            child: Row(
                              children: [
                                Expanded(
                                  child: _buildPlaceTile(
                                    label: '搜尋目的地 / 商場 / 屋苑',
                                    place: _dest!,
                                    onTap: () => _pickPlace(false),
                                  ),
                                ),
                                IconButton(
                                  visualDensity: VisualDensity.compact,
                                  constraints: const BoxConstraints(
                                    minWidth: 30,
                                    minHeight: 30,
                                  ),
                                  padding: EdgeInsets.zero,
                                  tooltip: destFav ? '取消收藏目的地' : '收藏此目的地',
                                  icon: Icon(
                                    destFav ? Icons.star : Icons.star_border,
                                    size: 17,
                                    color: destFav
                                        ? Colors.amber.shade700
                                        : colorScheme.onSurfaceVariant,
                                  ),
                                  onPressed: () =>
                                      prefs.toggleFavoritePlace(_dest!),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 4),
                    IconButton(
                      onPressed: _swapPlaces,
                      tooltip: '互換起點與目的地',
                      style: IconButton.styleFrom(
                        backgroundColor: colorScheme.surfaceContainerHighest
                            .withValues(alpha: 0.7),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      icon: const Icon(Icons.swap_vert, size: 19),
                    ),
                  ],
                ),
                const SizedBox(height: 10),

                // Uniform compact control bar (time · payment · passenger)
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _compactControlPill(
                        context,
                        icon: Icons.schedule,
                        label: _formatDepartureLabel(),
                        onTap: _pickDepartureTime,
                      ),
                      const SizedBox(width: 6),
                      _compactDropdownPill<PaymentMethod>(
                        context,
                        value: _paymentMethod,
                        items: PaymentMethod.values
                            .map((p) => DropdownMenuItem(
                                  value: p,
                                  child: Text(
                                    p.shortLabel,
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                ))
                            .toList(),
                        onChanged: (v) {
                          if (v != null) setState(() => _paymentMethod = v);
                        },
                      ),
                      const SizedBox(width: 6),
                      _compactDropdownPill<PassengerType>(
                        context,
                        value: _passengerType,
                        items: PassengerType.values
                            .map((t) => DropdownMenuItem(
                                  value: t,
                                  child: Text(
                                    t.label,
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                ))
                            .toList(),
                        onChanged: (v) {
                          if (v != null) setState(() => _passengerType = v);
                        },
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),

                // Collapsible Advanced Filters toggle
                InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => setState(
                    () => _showAdvancedFilters = !_showAdvancedFilters,
                  ),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                    decoration: BoxDecoration(
                      color: _showAdvancedFilters
                          ? colorScheme.primary.withValues(alpha: 0.1)
                          : colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: _showAdvancedFilters
                            ? colorScheme.primary.withValues(alpha: 0.4)
                            : colorScheme.outlineVariant,
                        width: 0.8,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.tune, size: 13, color: colorScheme.primary),
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            '篩選條件 ${_showAdvancedFilters ? "▴" : "▾"} · ${_advancedFilterSummary()}',
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                AnimatedSize(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  child: !_showAdvancedFilters
                      ? const SizedBox.shrink()
                      : Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    Icons.directions_walk,
                                    size: 15,
                                    color: colorScheme.primary,
                                  ),
                                  const SizedBox(width: 5),
                                  Text(
                                    '步行範圍：${_searchRadiusMeters.round()}m',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Expanded(
                                    child: Slider(
                                      value: _searchRadiusMeters.clamp(150, 1000),
                                      min: 150,
                                      max: 1000,
                                      divisions: 17,
                                      label: '${_searchRadiusMeters.round()}m',
                                      onChanged: (v) =>
                                          setState(() => _searchRadiusMeters = v),
                                    ),
                                  ),
                                ],
                              ),
                              Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                children: [
                                  for (final m in [
                                    TransportMode.kmb,
                                    TransportMode.ctb,
                                    TransportMode.mtr,
                                    TransportMode.lwb,
                                    TransportMode.gmb,
                                    TransportMode.redVan,
                                  ])
                                    FilterChip(
                                      label: Text(
                                        m.label,
                                        style: const TextStyle(fontSize: 11.5),
                                      ),
                                      selected: _enabledModes.contains(m),
                                      visualDensity: VisualDensity.compact,
                                      onSelected: (val) {
                                        setState(() {
                                          if (val) {
                                            _enabledModes.add(m);
                                          } else if (_enabledModes.length > 1) {
                                            _enabledModes.remove(m);
                                          }
                                        });
                                        if (_hasSearched &&
                                            _origin != null &&
                                            _dest != null &&
                                            _getFilteredSortedRoutes().isEmpty) {
                                          _planRoutes();
                                        }
                                      },
                                    ),
                                  FilterChip(
                                    avatar: const Icon(Icons.umbrella_outlined, size: 14),
                                    label: const Text(
                                      '少步行模式',
                                      style: TextStyle(fontSize: 11.5),
                                    ),
                                    selected: prefs.badWeatherMode,
                                    visualDensity: VisualDensity.compact,
                                    onSelected: (val) =>
                                        prefs.setBadWeatherMode(val),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                ),

                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _isPlanning
                        ? null
                        : () => _planRoutes(explicitRefresh: _hasSearched),
                    child: _isPlanning
                        ? const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SizedBox(
                                width: 15,
                                height: 15,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              ),
                              SizedBox(width: 8),
                              Text(
                                '搜尋路線中...',
                                style: TextStyle(fontWeight: FontWeight.w600),
                              ),
                            ],
                          )
                        : Text(
                            _hasSearched ? '更新路線及班次' : '搜尋路線',
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 14.5,
                            ),
                          ),
                  ),
                ),
              ],
            ),
          ),

          // Recent search history
          if (prefs.recentTrips.isNotEmpty) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Text(
                  '最近搜尋',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                const Spacer(),
                TextButton(
                  onPressed: prefs.clearRecentTrips,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                  ),
                  child: const Text('清除', style: TextStyle(fontSize: 11.5)),
                ),
              ],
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
                padding: const EdgeInsets.only(right: 20),
                child: Row(
                  children: prefs.recentTrips.map((rec) {
                    return Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ActionChip(
                        visualDensity: VisualDensity.compact,
                        label: Text(
                          '${rec.origin.nameZh} → ${rec.dest.nameZh}',
                          style: const TextStyle(fontSize: 11.5),
                        ),
                        onPressed: () {
                          setState(() {
                            _origin = rec.origin;
                            _dest = rec.dest;
                          });
                          _planRoutes();
                        },
                      ),
                    );
                  }).toList(),
                ),
              ),
            ),
          ],
          const SizedBox(height: 10),

          if (!_hasSearched) ...[
            // Clean understated prompt + quick link to MTR Fare Savers
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: colorScheme.surface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: colorScheme.outlineVariant, width: 0.8),
              ),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: const Color(0xFFA61C3C).withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(
                      Icons.confirmation_number_outlined,
                      size: 19,
                      color: Color(0xFFA61C3C),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          '港鐵特惠站位置一覽',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '全港 42 個拍卡即減 \$2／\$3 位置及地圖',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  TextButton(
                    onPressed: () => setState(() => _currentTab = 2),
                    child: const Text('查看'),
                  ),
                ],
              ),
            ),
          ] else ...[
            if (!_isPlanning && cheapest != null && fastest != null) ...[
              Row(
                children: [
                  Expanded(
                    child: _buildHighlightCard(
                      icon: Icons.savings_outlined,
                      title: '最平',
                      routeTitle: cheapest.title,
                      bigStat: '\$${_fareFor(cheapest).toStringAsFixed(1)}',
                      subStat: '約 ${cheapest.totalTimeMin} 分鐘',
                      accent: const Color(0xFF059669),
                      isSelected: _sortBy == 'cheapest',
                      onTap: () => _focusHighlightedRoute(
                        sortKey: 'cheapest',
                        target: cheapest!,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _buildHighlightCard(
                      icon: Icons.bolt,
                      title: '最快',
                      routeTitle: fastest.title,
                      bigStat: '${fastest.totalTimeMin} 分鐘',
                      subStat: '\$${_fareFor(fastest).toStringAsFixed(1)}',
                      accent: const Color(0xFF2563EB),
                      isSelected: _sortBy == 'fastest',
                      onTap: () => _focusHighlightedRoute(
                        sortKey: 'fastest',
                        target: fastest!,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
            ],

            Container(
              key: _routeListKey,
              child: SegmentedButton<String>(
                segments: const [
                  ButtonSegment(
                    value: 'balanced',
                    label: Text('綜合', style: TextStyle(fontSize: 12)),
                  ),
                  ButtonSegment(
                    value: 'cheapest',
                    label: Text('最平', style: TextStyle(fontSize: 12)),
                  ),
                  ButtonSegment(
                    value: 'fastest',
                    label: Text('最快', style: TextStyle(fontSize: 12)),
                  ),
                  ButtonSegment(
                    value: 'transfers',
                    label: Text('少轉車', style: TextStyle(fontSize: 12)),
                  ),
                ],
                selected: {_sortBy},
                onSelectionChanged: (s) => setState(() => _sortBy = s.first),
              ),
            ),
            if (_lastUpdated != null && !_isPlanning)
              Padding(
                padding: const EdgeInsets.only(top: 6, bottom: 8),
                child: Text(
                  '${_formatDepartureLabel()} · ${_paymentMethod.shortLabel} · 共 ${visibleRoutes.length} 個方案',
                  style: TextStyle(
                    fontSize: 11,
                    color: colorScheme.onSurfaceVariant,
                  ),
                  textAlign: TextAlign.right,
                ),
              )
            else
              const SizedBox(height: 10),

            if (_isPlanning)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 32),
                child: Center(child: CircularProgressIndicator(strokeWidth: 2.5)),
              )
            else if (visibleRoutes.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 16),
                child: Center(
                  child: Text(
                    '此條件下暫無合適路線，可嘗試放寬步行範圍或調整交通工具篩選。',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              )
            else
              ...visibleRoutes.map((r) => _buildRouteCard(
                    r,
                    isCheapest: r.id == cheapest?.id,
                    isFastest: r.id == fastest?.id,
                  )),
          ],
        ],
      ),
    );
  }

  Widget _compactControlPill(
    BuildContext context, {
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: 9),
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: colorScheme.outlineVariant, width: 0.8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: colorScheme.onSurfaceVariant),
            const SizedBox(width: 5),
            Text(
              label,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    );
  }

  Widget _compactDropdownPill<T>(
    BuildContext context, {
    required T value,
    required List<DropdownMenuItem<T>> items,
    required ValueChanged<T?> onChanged,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colorScheme.outlineVariant, width: 0.8),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value,
          isDense: true,
          icon: Icon(
            Icons.keyboard_arrow_down,
            size: 16,
            color: colorScheme.onSurfaceVariant,
          ),
          items: items,
          onChanged: onChanged,
        ),
      ),
    );
  }

  Widget _buildPlaceTile({
    required String label,
    required TransitPlace place,
    required VoidCallback onTap,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 10,
                      color: colorScheme.onSurfaceVariant,
                      height: 1.15,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    place.nameZh,
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                      height: 1.25,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            Icon(
              Icons.chevron_right,
              size: 17,
              color: colorScheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHighlightCard({
    required IconData icon,
    required String title,
    required String routeTitle,
    required String bigStat,
    required String subStat,
    required Color accent,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isSelected ? accent : colorScheme.outlineVariant,
          width: isSelected ? 1.4 : 0.8,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: IntrinsicHeight(
          child: Row(
            children: [
              Container(
                width: 3.5,
                decoration: BoxDecoration(
                  color: accent,
                  borderRadius: const BorderRadius.only(
                    topLeft: Radius.circular(10),
                    bottomLeft: Radius.circular(10),
                  ),
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 9, 10, 9),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(icon, size: 13, color: accent),
                          const SizedBox(width: 4),
                          Text(
                            title,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: accent,
                            ),
                          ),
                          const Spacer(),
                          Text(
                            subStat,
                            style: TextStyle(
                              fontSize: 11,
                              color: colorScheme.onSurfaceVariant,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        bigStat,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        routeTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildRouteCard(
    RouteOption r, {
    required bool isCheapest,
    required bool isFastest,
  }) {
    final db = TransitDatabase.instance;
    final colorScheme = Theme.of(context).colorScheme;
    final expanded = _expandedIds.contains(r.id);
    final fare = _fareFor(r);
    final origFare = _origFareFor(r);
    final totalDiscount = (origFare - fare).clamp(0.0, 999.0);
    final formula = FareCalculator.buildFareFormula(r, _passengerType);
    final transitLegs = r.legs.where((l) => l.mode != TransportMode.walk).toList();
    final paidLegsCount = transitLegs
        .where((l) => FareCalculator.legFareForPassenger(l, _passengerType) > 0)
        .length;
    final firstEta = transitLegs.isNotEmpty && transitLegs.first.etas.isNotEmpty
        ? transitLegs.first.etas.first
        : null;

    int transitIdxCounter = 0;

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(
          color: expanded
              ? colorScheme.primary.withValues(alpha: 0.45)
              : colorScheme.outlineVariant,
          width: expanded ? 1.2 : 0.8,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(11),
        onTap: () {
          setState(() {
            if (expanded) {
              _expandedIds.remove(r.id);
            } else {
              _expandedIds.add(r.id);
            }
          });
        },
        child: Padding(
          padding: const EdgeInsets.fromLTRB(13, 12, 13, 11),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 4,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (transitLegs.isEmpty)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: TransportMode.walk.color,
                                  borderRadius: BorderRadius.circular(5),
                                ),
                                child: const Text(
                                  '步行直達',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              )
                            else
                              for (int i = 0; i < transitLegs.length; i++) ...[
                                if (i > 0)
                                  Icon(
                                    Icons.chevron_right,
                                    size: 14,
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 2.5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: transitLegs[i].mode.color,
                                    borderRadius: BorderRadius.circular(5),
                                  ),
                                  child: Text(
                                    transitLegs[i].mode == TransportMode.mtr ||
                                            transitLegs[i].mode ==
                                                TransportMode.redVan
                                        ? transitLegs[i].routeDisplay
                                        : '${transitLegs[i].mode.label} ${transitLegs[i].routeNo}',
                                    style: TextStyle(
                                      color: transitLegs[i].mode.textColor,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            if (isCheapest) _pill('最平', const Color(0xFF059669)),
                            if (isFastest) _pill('最快', const Color(0xFF2563EB)),
                            if (r.hasSectionFare)
                              _pill('分段', const Color(0xFF0284C7)),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          r.title,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 4),
                        if (transitLegs.isEmpty)
                          Text(
                            '經街道／行人天橋步行直達',
                            style: TextStyle(
                              fontSize: 12,
                              color: colorScheme.onSurfaceVariant,
                            ),
                          )
                        else if (firstEta != null)
                          Row(
                            children: [
                              Container(
                                width: 6,
                                height: 6,
                                decoration: const BoxDecoration(
                                  color: Color(0xFF059669),
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 5),
                              Expanded(
                                child: Text(
                                  '${transitLegs.first.etas.take(2).map((e) => e.formatShort()).join(" / ")} · 轉乘 ${r.transfers} 次',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: Color(0xFF059669),
                                    fontWeight: FontWeight.w600,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          )
                        else
                          Text(
                            '轉乘 ${r.transfers} 次${_customDepartureHk != null ? " · 預約時段" : ""}',
                            style: TextStyle(
                              fontSize: 12,
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          if (origFare > fare + 0.05)
                            Padding(
                              padding: const EdgeInsets.only(right: 4),
                              child: Text(
                                '\$${origFare.toStringAsFixed(1)}',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: colorScheme.onSurfaceVariant,
                                  decoration: TextDecoration.lineThrough,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures()
                                  ],
                                ),
                              ),
                            ),
                          Text(
                            '\$${fare.toStringAsFixed(1)}',
                            style: const TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.w800,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 1),
                      Text(
                        '${r.totalTimeMin} 分鐘',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: colorScheme.primary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(height: 2),
                      Icon(
                        expanded
                            ? Icons.keyboard_arrow_up
                            : Icons.keyboard_arrow_down,
                        size: 16,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ],
                  ),
                ],
              ),

              if (paidLegsCount > 1 || totalDiscount > 0.05) ...[
                const SizedBox(height: 6),
                Text(
                  formula,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    color: colorScheme.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],

              if (r.discountDescription != null) ...[
                const SizedBox(height: 6),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                  decoration: BoxDecoration(
                    color: const Color(0xFFD97706).withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(6),
                    border: const Border(
                      left: BorderSide(color: Color(0xFFD97706), width: 2.5),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Padding(
                        padding: EdgeInsets.only(top: 1),
                        child: Icon(
                          Icons.local_offer_outlined,
                          size: 13,
                          color: Color(0xFFB45309),
                        ),
                      ),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Text(
                          r.discountDescription!,
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],

              if (expanded) ...[
                const Divider(height: 18),
                if (AppPrefs.instance.ecoDataSaver &&
                    _customDepartureHk == null &&
                    transitLegs.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: OutlinedButton.icon(
                        onPressed: _loadingEtaRouteIds.contains(r.id)
                            ? null
                            : () => _fetchLiveEtaForSingleRoute(r),
                        icon: _loadingEtaRouteIds.contains(r.id)
                            ? const SizedBox(
                                width: 13,
                                height: 13,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.access_time, size: 14),
                        label: Text(
                          _loadingEtaRouteIds.contains(r.id)
                              ? '查詢到站時間中...'
                              : '更新即時班次',
                          style: const TextStyle(fontSize: 11.5),
                        ),
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                      ),
                    ),
                  ),
                for (int legIdx = 0; legIdx < r.legs.length; legIdx++)
                  Builder(builder: (context) {
                    final l = r.legs[legIdx];
                    final isLastLeg = legIdx == r.legs.length - 1;
                    final legFare =
                        FareCalculator.legFareForPassenger(l, _passengerType);
                    final legFullFare = FareCalculator.legFullFareForPassenger(
                      l,
                      _passengerType,
                    );
                    final isTransit = l.mode != TransportMode.walk;
                    final currentTransitIdx =
                        isTransit ? transitIdxCounter++ : -1;
                    final isDiscountedSecondLeg =
                        currentTransitIdx == 1 && totalDiscount > 0.05;
                    final netLeg2Fare = isDiscountedSecondLeg
                        ? (legFare - totalDiscount).clamp(0.0, legFare)
                        : legFare;

                    String fareLabel;
                    if (l.mode == TransportMode.walk) {
                      if (l.routeNo == '站內轉線') {
                        fareLabel = '站內轉線';
                      } else if (l.routeNo == '轉車') {
                        fareLabel = '轉乘候車';
                      } else {
                        fareLabel = '步行';
                      }
                    } else if (l.mode == TransportMode.mtr && legFare <= 0.05) {
                      fareLabel = '站內轉乘';
                    } else if (l.mode == TransportMode.redVan) {
                      fareLabel = '約 \$${legFare.toStringAsFixed(0)}';
                    } else {
                      fareLabel = '\$${legFare.toStringAsFixed(1)}';
                    }

                    final dbRoute = (l.routeIdx != null &&
                            l.routeIdx! >= 0 &&
                            l.routeIdx! < db.routes.length)
                        ? db.routes[l.routeIdx!]
                        : null;

                    return IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // Vertical itinerary timeline rail
                          SizedBox(
                            width: 14,
                            child: Column(
                              children: [
                                Container(
                                  width: 8,
                                  height: 8,
                                  margin: const EdgeInsets.only(top: 5),
                                  decoration: BoxDecoration(
                                    color: l.mode == TransportMode.walk
                                        ? Colors.transparent
                                        : l.mode.color,
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: l.mode == TransportMode.walk
                                          ? colorScheme.onSurfaceVariant
                                          : l.mode.color,
                                      width: 1.8,
                                    ),
                                  ),
                                ),
                                if (!isLastLeg)
                                  Expanded(
                                    child: Container(
                                      width: 1.5,
                                      margin: const EdgeInsets.symmetric(
                                        vertical: 2,
                                      ),
                                      color: l.mode == TransportMode.walk
                                          ? colorScheme.outlineVariant
                                          : l.mode.color.withValues(alpha: 0.4),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Padding(
                              padding: EdgeInsets.only(bottom: isLastLeg ? 2 : 12),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            GestureDetector(
                                              onTap: dbRoute == null
                                                  ? null
                                                  : () {
                                                      Navigator.push(
                                                        context,
                                                        MaterialPageRoute(
                                                          builder: (_) =>
                                                              RouteDetailScreen(
                                                            route: dbRoute,
                                                            userGpsLocation:
                                                                _userGpsLocation,
                                                            onPickPlaceForPlanner:
                                                                _setPlaceFromSubTab,
                                                          ),
                                                        ),
                                                      );
                                                    },
                                              child: Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 6,
                                                  vertical: 2,
                                                ),
                                                decoration: BoxDecoration(
                                                  color: l.mode ==
                                                          TransportMode.walk
                                                      ? colorScheme
                                                          .surfaceContainerHighest
                                                      : l.mode.color,
                                                  borderRadius:
                                                      BorderRadius.circular(4),
                                                ),
                                                child: Text(
                                                  l.mode == TransportMode.mtr ||
                                                          l.mode ==
                                                              TransportMode
                                                                  .redVan
                                                      ? l.routeDisplay
                                                      : (l.mode ==
                                                              TransportMode.walk
                                                          ? (l.routeNo == '站內轉線'
                                                              ? '站內轉線'
                                                              : (l.routeNo ==
                                                                      '轉車'
                                                                  ? '轉車'
                                                                  : '步行'))
                                                          : '${l.mode.label} ${l.routeNo}'),
                                                  style: TextStyle(
                                                    color: l.mode ==
                                                            TransportMode.walk
                                                        ? colorScheme
                                                            .onSurfaceVariant
                                                        : l.mode.textColor,
                                                    fontSize: 10.5,
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 6),
                                            Text(
                                              '${l.durationMin} 分鐘',
                                              style: TextStyle(
                                                fontSize: 11.5,
                                                color:
                                                    colorScheme.onSurfaceVariant,
                                                fontFeatures: const [
                                                  FontFeature.tabularFigures()
                                                ],
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 3),
                                        Text(
                                          '${l.fromName} → ${l.toName}',
                                          style: const TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        if (l.note.isNotEmpty)
                                          Text(
                                            l.note,
                                            style: TextStyle(
                                              fontSize: 11,
                                              color:
                                                  colorScheme.onSurfaceVariant,
                                            ),
                                          ),
                                        if (dbRoute != null)
                                          Padding(
                                            padding:
                                                const EdgeInsets.only(top: 2),
                                            child: Row(
                                              children: [
                                                Icon(
                                                  Icons.schedule,
                                                  size: 11.5,
                                                  color: colorScheme
                                                      .onSurfaceVariant,
                                                ),
                                                const SizedBox(width: 3),
                                                Expanded(
                                                  child: Text(
                                                    dbRoute
                                                        .statusAndScheduleBanner(
                                                      _effectiveDepartureHk(),
                                                      db.holidays,
                                                    ),
                                                    style: TextStyle(
                                                      fontSize: 11,
                                                      color: colorScheme
                                                          .onSurfaceVariant,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        if (l.isSectionFare)
                                          Padding(
                                            padding:
                                                const EdgeInsets.only(top: 3),
                                            child: Row(
                                              children: [
                                                const Icon(
                                                  Icons.sell_outlined,
                                                  size: 12,
                                                  color: Color(0xFF0369A1),
                                                ),
                                                const SizedBox(width: 4),
                                                Expanded(
                                                  child: Text(
                                                    '此站分段收費 \$${legFare.toStringAsFixed(1)}（本線全程 \$${legFullFare.toStringAsFixed(1)}）',
                                                    style: const TextStyle(
                                                      fontSize: 11,
                                                      color: Color(0xFF0369A1),
                                                      fontWeight:
                                                          FontWeight.w600,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        if (l.etas.isNotEmpty)
                                          Padding(
                                            padding:
                                                const EdgeInsets.only(top: 3),
                                            child: Text(
                                              '即時班次：${l.etas.map((e) => e.formatShort()).join(" / ")}',
                                              style: const TextStyle(
                                                fontSize: 11,
                                                color: Color(0xFF059669),
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ),
                                        if (dbRoute != null)
                                          Padding(
                                            padding:
                                                const EdgeInsets.only(top: 4),
                                            child: GestureDetector(
                                              onTap: () {
                                                Navigator.push(
                                                  context,
                                                  MaterialPageRoute(
                                                    builder: (_) =>
                                                        RouteDetailScreen(
                                                      route: dbRoute,
                                                      userGpsLocation:
                                                          _userGpsLocation,
                                                      onPickPlaceForPlanner:
                                                          _setPlaceFromSubTab,
                                                    ),
                                                  ),
                                                );
                                              },
                                              child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Text(
                                                    '查看路線車站及轉乘',
                                                    style: TextStyle(
                                                      fontSize: 11.5,
                                                      color:
                                                          colorScheme.primary,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                    ),
                                                  ),
                                                  Icon(
                                                    Icons.chevron_right,
                                                    size: 14,
                                                    color: colorScheme.primary,
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Column(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      Text(
                                        fareLabel,
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w700,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures()
                                          ],
                                          decoration: isDiscountedSecondLeg
                                              ? TextDecoration.lineThrough
                                              : null,
                                          color: l.mode == TransportMode.walk
                                              ? colorScheme.onSurfaceVariant
                                              : (l.isSectionFare
                                                  ? const Color(0xFF0369A1)
                                                  : null),
                                        ),
                                      ),
                                      if (isDiscountedSecondLeg)
                                        Padding(
                                          padding:
                                              const EdgeInsets.only(top: 2),
                                          child: Text(
                                            netLeg2Fare <= 0.05
                                                ? '轉乘免費'
                                                : '折後 \$${netLeg2Fare.toStringAsFixed(1)}',
                                            style: const TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w700,
                                              color: Color(0xFF059669),
                                              fontFeatures: [
                                                FontFeature.tabularFigures()
                                              ],
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _pill(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}
