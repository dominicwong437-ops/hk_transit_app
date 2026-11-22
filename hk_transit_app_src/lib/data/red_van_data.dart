/// Directory of Major Hong Kong Red Minibus (紅 Van / 紅色公共小巴) Routes
/// Includes approximate daytime/overnight fares, service hours, payment methods,
/// and real major pickup/dropoff points with coordinates.
class RedVanStop {
  final String nameZh;
  final double lat;
  final double lng;
  final String tip;

  const RedVanStop({
    required this.nameZh,
    required this.lat,
    required this.lng,
    this.tip = '',
  });
}

class RedVanRoute {
  final String id;
  final String codeName;
  final String origZh;
  final String destZh;
  final String district; // 九龍 / 新界 / 過海 / 港島
  final double approxFare;
  final double? nightFare;
  final int approxTimeMin;
  final String serviceHours;
  final int startMin; // minutes from midnight (0..1440)
  final int endMin;   // can exceed 1440 for overnight (e.g. 1680 = 04:00)
  final bool is24Hours;
  final String paymentNote;
  final List<RedVanStop> stops;

  const RedVanRoute({
    required this.id,
    required this.codeName,
    required this.origZh,
    required this.destZh,
    required this.district,
    required this.approxFare,
    this.nightFare,
    required this.approxTimeMin,
    required this.serviceHours,
    this.startMin = 360,
    this.endMin = 1500,
    this.is24Hours = false,
    this.paymentNote = '現金為主（部分車輛支援八達通／支付寶）',
    required this.stops,
  });

  bool isOperatingAt(DateTime hkTime) {
    if (is24Hours) return true;
    final m = hkTime.hour * 60 + hkTime.minute;
    if (endMin > 1440) {
      return m >= startMin || m <= (endMin - 1440);
    }
    return m >= startMin && m <= endMin;
  }

  double fareAt(DateTime hkTime) {
    if (nightFare != null && (hkTime.hour >= 23 || hkTime.hour < 6)) {
      return nightFare!;
    }
    return approxFare;
  }
}

const List<RedVanRoute> kMajorRedVanRoutes = [
  RedVanRoute(
    id: 'rv-mk-kt',
    codeName: '旺角 ⇄ 觀塘（先達／宜安街）',
    origZh: '旺角（先達廣場）',
    destZh: '觀塘（宜安街／裕民坊）',
    district: '九龍',
    approxFare: 10.0,
    nightFare: 12.0,
    approxTimeMin: 22,
    serviceHours: '24 小時通宵服務',
    is24Hours: true,
    paymentNote: '現金及八達通均適用（落車講「有落」）',
    stops: [
      RedVanStop(nameZh: '旺角先達廣場（亞皆老街）', lat: 22.3198, lng: 114.1704, tip: '主要上客總站'),
      RedVanStop(nameZh: '九龍城（太子道東／富豪東方）', lat: 22.3282, lng: 114.1912, tip: '沿途可上落'),
      RedVanStop(nameZh: '新蒲崗／彩虹邨', lat: 22.3348, lng: 114.2035, tip: '太子道東站'),
      RedVanStop(nameZh: '九龍灣（淘大花園／德福）', lat: 22.3238, lng: 114.2152, tip: '牛頭角道落客'),
      RedVanStop(nameZh: '牛頭角下邨／定安街', lat: 22.3170, lng: 114.2192, tip: '沿途可落車'),
      RedVanStop(nameZh: '觀塘宜安街／裕民坊', lat: 22.3135, lng: 114.2252, tip: '觀塘總站'),
    ],
  ),
  RedVanRoute(
    id: 'rv-mk-lt',
    codeName: '旺角 ⇄ 藍田／油塘',
    origZh: '旺角（朗豪坊／登打士街）',
    destZh: '藍田（啟田）／油塘',
    district: '九龍',
    approxFare: 11.5,
    nightFare: 13.5,
    approxTimeMin: 28,
    serviceHours: '06:00 – 02:30',
    startMin: 360,
    endMin: 1590,
    stops: [
      RedVanStop(nameZh: '旺角朗豪坊／登打士街', lat: 22.3175, lng: 114.1690, tip: '旺角總站'),
      RedVanStop(nameZh: '九龍灣（觀塘道）', lat: 22.3230, lng: 114.2140, tip: '中途上落'),
      RedVanStop(nameZh: '觀塘市中心（同仁街）', lat: 22.3125, lng: 114.2260, tip: '近觀塘站'),
      RedVanStop(nameZh: '藍田站／匯景花園', lat: 22.3069, lng: 114.2333, tip: '鯉魚門道'),
      RedVanStop(nameZh: '油塘中心／鯉魚門廣場', lat: 22.2970, lng: 114.2382, tip: '油塘落客點'),
    ],
  ),
  RedVanRoute(
    id: 'rv-mk-tw',
    codeName: '旺角 ⇄ 荃灣（朗豪坊／福來邨）',
    origZh: '旺角（朗豪坊／上海街）',
    destZh: '荃灣（千色匯／福來邨）',
    district: '新界',
    approxFare: 11.0,
    nightFare: 14.0,
    approxTimeMin: 22,
    serviceHours: '24 小時通宵服務',
    is24Hours: true,
    paymentNote: '多數支援八達通及現金',
    stops: [
      RedVanStop(nameZh: '旺角朗豪坊（上海街）', lat: 22.3182, lng: 114.1680, tip: '旺角總站'),
      RedVanStop(nameZh: '深水埗／長沙灣（青山道）', lat: 22.3345, lng: 114.1585, tip: '沿途可上落'),
      RedVanStop(nameZh: '美孚（荔枝角道）', lat: 22.3375, lng: 114.1390, tip: '中途站'),
      RedVanStop(nameZh: '葵涌／大窩口（青山公路）', lat: 22.3700, lng: 114.1252, tip: '沿途可落'),
      RedVanStop(nameZh: '荃灣眾安街／千色匯／福來邨', lat: 22.3720, lng: 114.1170, tip: '荃灣總站'),
    ],
  ),
  RedVanRoute(
    id: 'rv-mk-tm',
    codeName: '旺角 ⇄ 屯門（置樂／屯門市中心）',
    origZh: '旺角（新填地街／快富街）',
    destZh: '屯門（市中心／置樂／大興方向）',
    district: '新界',
    approxFare: 19.0,
    nightFare: 22.0,
    approxTimeMin: 36,
    serviceHours: '24 小時（夜間班次較密）',
    is24Hours: true,
    stops: [
      RedVanStop(nameZh: '旺角快富街／新填地街', lat: 22.3204, lng: 114.1680, tip: '旺角總站'),
      RedVanStop(nameZh: '美孚（葵涌道）', lat: 22.3385, lng: 114.1375, tip: '上公路前最後上客'),
      RedVanStop(nameZh: '屯門置樂花園（青山公路）', lat: 22.3845, lng: 113.9785, tip: '屯門首個主要落客點'),
      RedVanStop(nameZh: '屯門市中心（華都／屯門時代廣場）', lat: 22.3928, lng: 113.9772, tip: '市中心核心點'),
      RedVanStop(nameZh: '屯門站／大興邨方向（紅橋）', lat: 22.3988, lng: 113.9752, tip: '紅橋／建生方向落客'),
    ],
  ),
  RedVanRoute(
    id: 'rv-mk-yl',
    codeName: '旺角 ⇄ 元朗（大馬路）',
    origZh: '旺角（水渠道／西洋菜南街）',
    destZh: '元朗（大馬路／開心廣場）',
    district: '新界',
    approxFare: 20.0,
    nightFare: 24.0,
    approxTimeMin: 38,
    serviceHours: '24 小時通宵服務',
    is24Hours: true,
    stops: [
      RedVanStop(nameZh: '旺角西洋菜南街／太子水渠道', lat: 22.3228, lng: 114.1695, tip: '旺角／太子總站'),
      RedVanStop(nameZh: '深水埗／美孚', lat: 22.3365, lng: 114.1420, tip: '沿途上客'),
      RedVanStop(nameZh: '元朗形點 YOHO MALL', lat: 22.4455, lng: 114.0355, tip: '入元朗首站'),
      RedVanStop(nameZh: '元朗大馬路（又新街／開心廣場）', lat: 22.4445, lng: 114.0278, tip: '元朗總站'),
    ],
  ),
  RedVanRoute(
    id: 'rv-mk-tp',
    codeName: '旺角 ⇄ 大埔（廣福道／大埔墟）',
    origZh: '旺角（朗豪坊／弼街）',
    destZh: '大埔（廣福道／大埔墟）',
    district: '新界',
    approxFare: 16.0,
    nightFare: 19.0,
    approxTimeMin: 30,
    serviceHours: '24 小時（經獅隧特快）',
    is24Hours: true,
    stops: [
      RedVanStop(nameZh: '旺角弼街／朗豪坊', lat: 22.3210, lng: 114.1692, tip: '旺角總站'),
      RedVanStop(nameZh: '九龍塘（窩打老道）', lat: 22.3360, lng: 114.1765, tip: '入獅隧前'),
      RedVanStop(nameZh: '沙田（第一城／乙明邨方向吐露港前）', lat: 22.3820, lng: 114.1960, tip: '中途可落'),
      RedVanStop(nameZh: '大埔廣福邨／廣福道', lat: 22.4480, lng: 114.1685, tip: '大埔主要落客區'),
      RedVanStop(nameZh: '大埔墟（寶鄉街／太和）', lat: 22.4512, lng: 114.1652, tip: '大埔總站'),
    ],
  ),
  RedVanRoute(
    id: 'rv-mk-ss',
    codeName: '旺角 ⇄ 上水／粉嶺（通宵特快）',
    origZh: '旺角（西洋菜南街／弼街）',
    destZh: '粉嶺（聯和墟）／上水（新豐路）',
    district: '新界',
    approxFare: 20.0,
    nightFare: 23.0,
    approxTimeMin: 36,
    serviceHours: '18:00 – 06:00（傍晚至通宵）',
    startMin: 1080,
    endMin: 1800,
    stops: [
      RedVanStop(nameZh: '旺角弼街（近太子）', lat: 22.3215, lng: 114.1693, tip: '旺角上客站'),
      RedVanStop(nameZh: '粉嶺名都／祥華邨', lat: 22.4920, lng: 114.1390, tip: '粉嶺主要落客點'),
      RedVanStop(nameZh: '上水新豐路／上水廣場', lat: 22.5025, lng: 114.1275, tip: '上水總站'),
    ],
  ),
  RedVanRoute(
    id: 'rv-mk-sk',
    codeName: '旺角 ⇄ 西貢市中心',
    origZh: '旺角（登打士街／家樂坊）',
    destZh: '西貢市中心（宜春街）',
    district: '新界',
    approxFare: 18.0,
    nightFare: 22.0,
    approxTimeMin: 32,
    serviceHours: '06:30 – 02:00',
    startMin: 390,
    endMin: 1560,
    stops: [
      RedVanStop(nameZh: '旺角登打士街（家樂坊旁）', lat: 22.3156, lng: 114.1698, tip: '旺角總站'),
      RedVanStop(nameZh: '彩虹站（清水灣道口）', lat: 22.3348, lng: 114.2090, tip: '上山前上客'),
      RedVanStop(nameZh: '西貢市中心（宜春街／碼頭）', lat: 22.3818, lng: 114.2712, tip: '西貢總站'),
    ],
  ),
  RedVanRoute(
    id: 'rv-mk-cwb',
    codeName: '旺角 ⇄ 銅鑼灣／灣仔（紅隧過海）',
    origZh: '旺角（登打士街／朗豪坊）',
    destZh: '銅鑼灣（鵝頸橋／駱克道）',
    district: '過海',
    approxFare: 13.0,
    nightFare: 15.0,
    approxTimeMin: 22,
    serviceHours: '24 小時（通宵極受歡迎）',
    is24Hours: true,
    stops: [
      RedVanStop(nameZh: '旺角登打士街／西洋菜南街', lat: 22.3158, lng: 114.1700, tip: '旺角過海站'),
      RedVanStop(nameZh: '紅磡海底隧道收費廣場', lat: 22.3025, lng: 114.1810, tip: '過海前'),
      RedVanStop(nameZh: '銅鑼灣鵝頸橋／景隆街', lat: 22.2798, lng: 114.1818, tip: '銅鑼灣總站'),
      RedVanStop(nameZh: '灣仔修頓球場（軒尼詩道）', lat: 22.2775, lng: 114.1725, tip: '灣仔落客'),
    ],
  ),
  RedVanRoute(
    id: 'rv-mk-abd',
    codeName: '旺角 ⇄ 香港仔（經西隧／紅隧）',
    origZh: '旺角（金雞廣場／登打士街）',
    destZh: '香港仔（湖北街）',
    district: '過海',
    approxFare: 16.0,
    nightFare: 19.0,
    approxTimeMin: 30,
    serviceHours: '06:30 – 03:30',
    startMin: 390,
    endMin: 1650,
    stops: [
      RedVanStop(nameZh: '旺角金雞廣場（洗衣街）', lat: 22.3168, lng: 114.1715, tip: '旺角上客站'),
      RedVanStop(nameZh: '西環／薄扶林道（瑪麗醫院）', lat: 22.2704, lng: 114.1312, tip: '經西隧線途經'),
      RedVanStop(nameZh: '香港仔中心／湖北街', lat: 22.2480, lng: 114.1552, tip: '香港仔總站'),
    ],
  ),
  RedVanRoute(
    id: 'rv-mk-tws',
    codeName: '旺角 ⇄ 慈雲山／黃大仙',
    origZh: '旺角（先達／通菜街）',
    destZh: '慈雲山中心／雙鳳街',
    district: '九龍',
    approxFare: 8.5,
    nightFare: 10.5,
    approxTimeMin: 20,
    serviceHours: '24 小時通宵服務',
    is24Hours: true,
    stops: [
      RedVanStop(nameZh: '旺角先達廣場（通菜街）', lat: 22.3198, lng: 114.1706, tip: '旺角總站'),
      RedVanStop(nameZh: '黃大仙（龍翔道／鳳德）', lat: 22.3422, lng: 114.1942, tip: '中途站'),
      RedVanStop(nameZh: '慈雲山中心／雙鳳街', lat: 22.3482, lng: 114.2005, tip: '慈雲山總站'),
    ],
  ),
  RedVanRoute(
    id: 'rv-jor-yt',
    codeName: '佐敦／尖沙咀 ⇄ 觀塘／藍田／油塘',
    origZh: '佐敦（寧波街／白加士街）',
    destZh: '觀塘／藍田／油塘（鯉魚門）',
    district: '九龍',
    approxFare: 11.0,
    nightFare: 13.0,
    approxTimeMin: 25,
    serviceHours: '06:00 – 02:00',
    startMin: 360,
    endMin: 1560,
    stops: [
      RedVanStop(nameZh: '佐敦白加士街／寧波街', lat: 22.3055, lng: 114.1704, tip: '佐敦總站'),
      RedVanStop(nameZh: '九龍灣／牛頭角', lat: 22.3210, lng: 114.2155, tip: '觀塘道沿途'),
      RedVanStop(nameZh: '觀塘（裕民坊／同仁街）', lat: 22.3128, lng: 114.2255, tip: '觀塘核心站'),
      RedVanStop(nameZh: '藍田站（鯉魚門道）', lat: 22.3069, lng: 114.2333, tip: '藍田落客'),
      RedVanStop(nameZh: '油塘／鯉魚門', lat: 22.2965, lng: 114.2388, tip: '油塘總站'),
    ],
  ),
  RedVanRoute(
    id: 'rv-kt-tw',
    codeName: '觀塘 ⇄ 荃灣（龍翔道特快）',
    origZh: '觀塘（宜安街／裕民坊）',
    destZh: '荃灣（千色匯／聯仁街）',
    district: '新界',
    approxFare: 15.0,
    nightFare: 18.0,
    approxTimeMin: 32,
    serviceHours: '06:00 – 02:00',
    startMin: 360,
    endMin: 1560,
    stops: [
      RedVanStop(nameZh: '觀塘宜安街／牛頭角道', lat: 22.3140, lng: 114.2245, tip: '觀塘總站'),
      RedVanStop(nameZh: '彩虹／鑽石山／黃大仙（龍翔道）', lat: 22.3418, lng: 114.1945, tip: '龍翔道特快'),
      RedVanStop(nameZh: '葵芳／葵涌（葵涌道）', lat: 22.3575, lng: 114.1282, tip: '中途站'),
      RedVanStop(nameZh: '荃灣眾安街／千色匯', lat: 22.3718, lng: 114.1172, tip: '荃灣總站'),
    ],
  ),
  RedVanRoute(
    id: 'rv-kt-cwb',
    codeName: '觀塘 ⇄ 銅鑼灣／灣仔（通宵過海）',
    origZh: '觀塘（裕民坊／協和街）',
    destZh: '銅鑼灣（鵝頸橋）／灣仔',
    district: '過海',
    approxFare: 15.0,
    nightFare: 17.0,
    approxTimeMin: 26,
    serviceHours: '21:00 – 06:00（晚間及通宵）',
    startMin: 1260,
    endMin: 1800,
    stops: [
      RedVanStop(nameZh: '觀塘裕民坊／同仁街', lat: 22.3130, lng: 114.2252, tip: '觀塘上客站'),
      RedVanStop(nameZh: '北角／炮台山（英皇道）', lat: 22.2905, lng: 114.2005, tip: '東隧過海'),
      RedVanStop(nameZh: '銅鑼灣鵝頸橋／軒尼詩道', lat: 22.2798, lng: 114.1818, tip: '銅鑼灣落客'),
      RedVanStop(nameZh: '灣仔修頓球場', lat: 22.2775, lng: 114.1725, tip: '灣仔總站'),
    ],
  ),
  RedVanRoute(
    id: 'rv-tw-wc',
    codeName: '荃灣 ⇄ 灣仔／銅鑼灣（西隧過海）',
    origZh: '荃灣（福來邨／麗城）',
    destZh: '中環／灣仔（修頓）／銅鑼灣',
    district: '過海',
    approxFare: 18.0,
    nightFare: 22.0,
    approxTimeMin: 28,
    serviceHours: '20:00 – 06:00（晚間及通宵）',
    startMin: 1200,
    endMin: 1800,
    stops: [
      RedVanStop(nameZh: '荃灣千色匯／福來邨', lat: 22.3722, lng: 114.1165, tip: '荃灣上客'),
      RedVanStop(nameZh: '中環干諾道中', lat: 22.2835, lng: 114.1575, tip: '西隧特快出中環'),
      RedVanStop(nameZh: '灣仔修頓球場／軒尼詩道', lat: 22.2775, lng: 114.1728, tip: '灣仔落客'),
      RedVanStop(nameZh: '銅鑼灣鵝頸橋', lat: 22.2798, lng: 114.1818, tip: '銅鑼灣總站'),
    ],
  ),
  RedVanRoute(
    id: 'rv-tw-yl',
    codeName: '荃灣 ⇄ 元朗（大欖隧道／青山公路）',
    origZh: '荃灣（千色匯／眾安街）',
    destZh: '元朗（大馬路／開心廣場）',
    district: '新界',
    approxFare: 15.0,
    nightFare: 18.0,
    approxTimeMin: 24,
    serviceHours: '24 小時通宵服務',
    is24Hours: true,
    stops: [
      RedVanStop(nameZh: '荃灣眾安街／千色匯', lat: 22.3718, lng: 114.1172, tip: '荃灣總站'),
      RedVanStop(nameZh: '元朗形點 YOHO MALL', lat: 22.4455, lng: 114.0355, tip: '大欖特快直達'),
      RedVanStop(nameZh: '元朗大馬路（又新街）', lat: 22.4445, lng: 114.0278, tip: '元朗總站'),
    ],
  ),
  RedVanRoute(
    id: 'rv-cwb-sw',
    codeName: '銅鑼灣／灣仔 ⇄ 西環（堅尼地城）',
    origZh: '銅鑼灣（糖街／波斯富街）',
    destZh: '西環（石塘咀／堅尼地城）',
    district: '港島',
    approxFare: 9.5,
    nightFare: 12.0,
    approxTimeMin: 22,
    serviceHours: '24 小時（港島經典紅 Van）',
    is24Hours: true,
    stops: [
      RedVanStop(nameZh: '銅鑼灣糖街／怡和街', lat: 22.2798, lng: 114.1858, tip: '銅鑼灣總站'),
      RedVanStop(nameZh: '灣仔軒尼詩道', lat: 22.2775, lng: 114.1730, tip: '沿途上落'),
      RedVanStop(nameZh: '中環／上環（德輔道中）', lat: 22.2858, lng: 114.1525, tip: '沿途上落'),
      RedVanStop(nameZh: '西營盤／石塘咀', lat: 22.2862, lng: 114.1365, tip: '沿途落客'),
      RedVanStop(nameZh: '堅尼地城（卑路乍街）', lat: 22.2820, lng: 114.1282, tip: '西環總站'),
    ],
  ),
  RedVanRoute(
    id: 'rv-cwb-skw',
    codeName: '西環／銅鑼灣 ⇄ 筲箕灣（英皇道特快）',
    origZh: '銅鑼灣（糖街）／灣仔',
    destZh: '北角／太古／西灣河／筲箕灣',
    district: '港島',
    approxFare: 8.5,
    nightFare: 11.0,
    approxTimeMin: 20,
    serviceHours: '24 小時通宵服務',
    is24Hours: true,
    stops: [
      RedVanStop(nameZh: '銅鑼灣糖街／維園', lat: 22.2804, lng: 114.1862, tip: '銅鑼灣上客'),
      RedVanStop(nameZh: '北角（英皇道／新光戲院）', lat: 22.2912, lng: 114.2002, tip: '沿途上落'),
      RedVanStop(nameZh: '鰂魚涌／太古（康怡）', lat: 22.2848, lng: 114.2160, tip: '沿途上落'),
      RedVanStop(nameZh: '西灣河（太安樓）', lat: 22.2825, lng: 114.2220, tip: '宵夜熱點'),
      RedVanStop(nameZh: '筲箕灣道（望隆街）', lat: 22.2788, lng: 114.2285, tip: '筲箕灣總站'),
    ],
  ),
  RedVanRoute(
    id: 'rv-cwb-abd',
    codeName: '銅鑼灣／灣仔 ⇄ 香港仔（經香港仔隧道）',
    origZh: '銅鑼灣（鵝頸橋／登龍街）',
    destZh: '香港仔（湖北街）',
    district: '港島',
    approxFare: 10.5,
    nightFare: 13.0,
    approxTimeMin: 16,
    serviceHours: '24 小時通宵服務',
    is24Hours: true,
    stops: [
      RedVanStop(nameZh: '銅鑼灣鵝頸橋／登龍街', lat: 22.2792, lng: 114.1822, tip: '銅鑼灣上客'),
      RedVanStop(nameZh: '黃竹坑道', lat: 22.2485, lng: 114.1675, tip: '出香港仔隧道後'),
      RedVanStop(nameZh: '香港仔中心／湖北街', lat: 22.2480, lng: 114.1552, tip: '香港仔總站'),
    ],
  ),
  RedVanRoute(
    id: 'rv-sk-kt',
    codeName: '西貢 ⇄ 觀塘／彩虹',
    origZh: '西貢市中心（宜春街）',
    destZh: '彩虹／九龍灣／觀塘',
    district: '新界',
    approxFare: 15.0,
    nightFare: 18.0,
    approxTimeMin: 26,
    serviceHours: '06:00 – 01:00',
    startMin: 360,
    endMin: 1500,
    stops: [
      RedVanStop(nameZh: '西貢市中心（宜春街）', lat: 22.3818, lng: 114.2712, tip: '西貢總站'),
      RedVanStop(nameZh: '彩虹站（坪石）', lat: 22.3348, lng: 114.2090, tip: '主要轉乘點'),
      RedVanStop(nameZh: '九龍灣／觀塘市中心', lat: 22.3130, lng: 114.2252, tip: '觀塘落客'),
    ],
  ),
];
