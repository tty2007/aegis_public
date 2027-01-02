import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/constants.dart';

/// 统一天气动效类型（与底层气象数据源解耦）
enum WeatherKind {
  none,
  clearDay,
  clearNight,
  cloudy,
  overcast,
  fog,
  lightRain,
  moderateRain,
  heavyRain,
  thunder,
  lightSnow,
  moderateSnow,
  heavySnow,
  wind,
}

extension WeatherKindX on WeatherKind {
  bool get isSnow =>
      this == WeatherKind.lightSnow ||
      this == WeatherKind.moderateSnow ||
      this == WeatherKind.heavySnow;

  bool get isRain =>
      this == WeatherKind.lightRain ||
      this == WeatherKind.moderateRain ||
      this == WeatherKind.heavyRain;

  String get label {
    switch (this) {
      case WeatherKind.none:
        return "无";
      case WeatherKind.clearDay:
        return "晴朗";
      case WeatherKind.clearNight:
        return "星空夜";
      case WeatherKind.cloudy:
        return "多云";
      case WeatherKind.overcast:
        return "阴天";
      case WeatherKind.fog:
        return "雾 / 霾";
      case WeatherKind.lightRain:
        return "小雨";
      case WeatherKind.moderateRain:
        return "中雨";
      case WeatherKind.heavyRain:
        return "大雨";
      case WeatherKind.thunder:
        return "雷阵雨";
      case WeatherKind.lightSnow:
        return "小雪";
      case WeatherKind.moderateSnow:
        return "中雪";
      case WeatherKind.heavySnow:
        return "大雪";
      case WeatherKind.wind:
        return "大风";
    }
  }

  /// 动态缓存有效期（兼顾省额度与及时性）
  int get cacheTtlMinutes {
    switch (this) {
      case WeatherKind.lightRain:
      case WeatherKind.moderateRain:
      case WeatherKind.heavyRain:
      case WeatherKind.thunder:
      case WeatherKind.lightSnow:
      case WeatherKind.moderateSnow:
      case WeatherKind.heavySnow:
        return 15;
      case WeatherKind.cloudy:
      case WeatherKind.overcast:
      case WeatherKind.fog:
      case WeatherKind.wind:
        return 30;
      case WeatherKind.clearDay:
      case WeatherKind.clearNight:
      case WeatherKind.none:
        return 60;
    }
  }

  /// 兼容旧缓存中的 "rain" / "snow" 枚举名
  static WeatherKind fromNameCompat(String name) {
    if (name == "rain") return WeatherKind.moderateRain;
    if (name == "snow") return WeatherKind.moderateSnow;
    return WeatherKind.values.firstWhere(
      (e) => e.name == name,
      orElse: () => WeatherKind.none,
    );
  }

  static WeatherKind fromPreviewMode(String mode) {
    switch (mode) {
      case "clear":
        return WeatherKind.clearDay;
      case "night":
        return WeatherKind.clearNight;
      case "cloudy":
        return WeatherKind.cloudy;
      case "overcast":
        return WeatherKind.overcast;
      case "fog":
        return WeatherKind.fog;
      case "light_rain":
        return WeatherKind.lightRain;
      case "moderate_rain":
      case "rain":
        return WeatherKind.moderateRain;
      case "heavy_rain":
        return WeatherKind.heavyRain;
      case "thunder":
        return WeatherKind.thunder;
      case "light_snow":
        return WeatherKind.lightSnow;
      case "moderate_snow":
      case "snow":
        return WeatherKind.moderateSnow;
      case "heavy_snow":
        return WeatherKind.heavySnow;
      case "wind":
        return WeatherKind.wind;
      default:
        return WeatherKind.none;
    }
  }
}

class WeatherSnapshot {
  final WeatherKind kind;
  final double? temperatureC;
  final double? windSpeedKmh;
  final bool isDay;
  final String conditionText;
  final String cityName;
  final String gridKey;
  final String source; // "supabase_cache" | "qweather" | "open_meteo"
  final String? sunrise;
  final String? sunset;
  final DateTime fetchedAt;

  const WeatherSnapshot({
    required this.kind,
    this.temperatureC,
    this.windSpeedKmh,
    required this.isDay,
    required this.conditionText,
    this.cityName = "",
    required this.gridKey,
    required this.source,
    this.sunrise,
    this.sunset,
    required this.fetchedAt,
  });

  /// 日出前后或日落前后 30 分钟内处于「黄金一小时」氛围时段
  bool get isGoldenHour {
    final now = DateTime.now();
    bool near(String? iso) {
      if (iso == null || iso.isEmpty) return false;
      final t = DateTime.tryParse(iso);
      if (t == null) return false;
      return now.difference(t).inMinutes.abs() <= 30;
    }

    return near(sunrise) || near(sunset);
  }

  static String _formatHm(DateTime dt) {
    final local = dt.toLocal();
    return '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
  }

  static String _formatCountdown(int minutes) {
    if (minutes < 60) return '$minutes 分钟';
    final h = minutes ~/ 60;
    final m = minutes % 60;
    return m == 0 ? '$h 小时' : '$h 小时 $m 分钟';
  }

  /// 本地的日出/日落氛围短句（零额外 API 成本，直接基于已有 sunrise/sunset）
  String? get sunPhaseTip {
    final rise = sunrise != null ? DateTime.tryParse(sunrise!) : null;
    final set = sunset != null ? DateTime.tryParse(sunset!) : null;
    if (rise == null && set == null) return null;

    final now = DateTime.now();
    if (rise != null) {
      final toRise = rise.difference(now).inMinutes;
      if (toRise > 0 && toRise <= 120) {
        return '距日出还有 ${_formatCountdown(toRise)}';
      }
      if (toRise <= 0 && toRise >= -30) {
        return '刚刚日出 · ${_formatHm(rise)}';
      }
    }
    if (set != null) {
      final toSet = set.difference(now).inMinutes;
      if (toSet > 0 && toSet <= 120) {
        return '距日落还有 ${_formatCountdown(toSet)}';
      }
      if (toSet <= 0 && toSet >= -30) {
        return '刚刚日落 · ${_formatHm(set)}';
      }
      if (toSet > 120) {
        return '今日 ${_formatHm(set)} 日落';
      }
      return '今日已入夜';
    }
    return null;
  }

  /// 搭档城市的日出/日落氛围短句（例如「ta 那边已入夜」「ta 那边距日落 42 分钟」）
  String? get partnerSunTip {
    final rise = sunrise != null ? DateTime.tryParse(sunrise!) : null;
    final set = sunset != null ? DateTime.tryParse(sunset!) : null;
    if (rise == null && set == null) return null;

    final now = DateTime.now();
    if (rise != null) {
      final toRise = rise.difference(now).inMinutes;
      if (toRise > 0 && toRise <= 90) {
        return 'ta 那边距日出 ${_formatCountdown(toRise)}';
      }
      if (toRise <= 0 && toRise >= -30) {
        return 'ta 那边刚刚日出';
      }
    }
    if (set != null) {
      final toSet = set.difference(now).inMinutes;
      if (toSet > 0 && toSet <= 90) {
        return 'ta 那边距日落 ${_formatCountdown(toSet)}';
      }
      if (toSet <= 0) {
        return 'ta 那边已入夜';
      }
      return 'ta 那边 ${_formatHm(set)} 日落';
    }
    return null;
  }

  /// 是否属于需要关心提醒的天气（雷暴/雨/雪/大风/雾霾/严寒/酷热）
  bool get isSevere {
    if (kind == WeatherKind.lightRain ||
        kind == WeatherKind.moderateRain ||
        kind == WeatherKind.heavyRain ||
        kind == WeatherKind.thunder ||
        kind == WeatherKind.wind ||
        kind == WeatherKind.fog ||
        kind.isSnow) {
      return true;
    }
    if (windSpeedKmh != null && windSpeedKmh! >= 28) return true;
    if (temperatureC != null && (temperatureC! <= -10 || temperatureC! >= 34)) {
      return true;
    }
    return false;
  }

  /// 生成针对搭档当地天气的关怀提示文案（无需关怀时返回 null）
  String? get partnerCareTip {
    if (!isSevere) return null;
    final cond = conditionText.isNotEmpty ? conditionText : kind.label;
    final tempStr = temperatureC != null ? '${temperatureC!.round()}°C' : '';
    if (kind == WeatherKind.thunder) {
      return "ta 那边有雷阵雨（$cond），提醒注意安全、关好门窗";
    }
    if (kind.isSnow) {
      return "ta 那边正在下雪（$cond），记得提醒保暖防滑";
    }
    if (kind == WeatherKind.lightRain ||
        kind == WeatherKind.moderateRain ||
        kind == WeatherKind.heavyRain) {
      return "ta 那边有雨（$cond），记得提醒带伞";
    }
    if (kind == WeatherKind.wind || (windSpeedKmh != null && windSpeedKmh! >= 28)) {
      return "ta 那边风比较大，提醒出门注意防风";
    }
    if (kind == WeatherKind.fog) {
      return "ta 那边能见度较低（$cond），提醒出门注意安全";
    }
    if (temperatureC != null && temperatureC! >= 34) {
      return "ta 那边很热（$tempStr），记得提醒防暑多喝水";
    }
    if (temperatureC != null && temperatureC! <= -10) {
      return "ta 那边很冷（$tempStr），记得提醒添衣保暖";
    }
    return null;
  }

  /// 极简天气摘要（如 "哈尔滨 -20°C 晴夜"）
  String get compactLabel {
    final city = cityName.replaceAll(RegExp(r'市$'), '').trim();
    final temp = temperatureC != null ? '${temperatureC!.round()}°C' : '';
    final cond = conditionText.trim().isNotEmpty ? conditionText.trim() : kind.label;
    return [
      if (city.isNotEmpty) city,
      if (temp.isNotEmpty) temp,
      cond,
    ].join(' ');
  }

  WeatherSnapshot copyWithCity(String nextCity) => WeatherSnapshot(
        kind: kind,
        temperatureC: temperatureC,
        windSpeedKmh: windSpeedKmh,
        isDay: isDay,
        conditionText: conditionText,
        cityName: nextCity,
        gridKey: gridKey,
        source: source,
        sunrise: sunrise,
        sunset: sunset,
        fetchedAt: fetchedAt,
      );

  bool isFresh({DateTime? now}) {
    final current = now ?? DateTime.now();
    // 凌晨 00:00~06:00 自动放宽缓存有效期（最高 120 分钟），进一步节省免费额度
    final baseTtl = kind.cacheTtlMinutes;
    final ttl = (current.hour >= 0 && current.hour < 6)
        ? (baseTtl * 2).clamp(baseTtl, 120)
        : baseTtl;
    return current.difference(fetchedAt).inMinutes < ttl;
  }

  Map<String, dynamic> toJson() => {
        "kind": kind.name,
        "temp": temperatureC,
        "wind": windSpeedKmh,
        "is_day": isDay,
        "text": conditionText,
        "city": cityName,
        "grid_key": gridKey,
        "source": source,
        if (sunrise != null) "sunrise": sunrise,
        if (sunset != null) "sunset": sunset,
        "fetched_at": fetchedAt.toIso8601String(),
      };

  factory WeatherSnapshot.fromJson(Map<String, dynamic> json) {
    final kindName = (json["kind"] ?? "none").toString();
    final kind = WeatherKindX.fromNameCompat(kindName);
    return WeatherSnapshot(
      kind: kind,
      temperatureC: (json["temp"] as num?)?.toDouble(),
      windSpeedKmh: (json["wind"] as num?)?.toDouble(),
      isDay: json["is_day"] != false,
      conditionText: (json["text"] ?? kind.label).toString(),
      cityName: (json["city"] ?? "").toString(),
      gridKey: (json["grid_key"] ?? "").toString(),
      source: (json["source"] ?? "cache").toString(),
      sunrise: json["sunrise"]?.toString(),
      sunset: json["sunset"]?.toString(),
      fetchedAt: DateTime.tryParse((json["fetched_at"] ?? "").toString()) ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
  }
}

/// 免费空气质量快照（Open-Meteo Air Quality API，免 Key、0 和风额度）
class AirQualityInfo {
  final int aqi;
  final double pm25;
  final String gridKey;
  final DateTime fetchedAt;

  const AirQualityInfo({
    required this.aqi,
    required this.pm25,
    required this.gridKey,
    required this.fetchedAt,
  });

  String get label {
    if (aqi <= 50) return "优";
    if (aqi <= 100) return "良";
    if (aqi <= 150) return "轻度";
    if (aqi <= 200) return "中度";
    return "重度";
  }

  String get compactLabel => "空气$label · AQI $aqi";

  bool isFresh({DateTime? now}) =>
      (now ?? DateTime.now()).difference(fetchedAt).inMinutes < 45;

  Map<String, dynamic> toJson() => {
        "aqi": aqi,
        "pm25": pm25,
        "grid_key": gridKey,
        "fetched_at": fetchedAt.toIso8601String(),
      };

  factory AirQualityInfo.fromJson(Map<String, dynamic> json) => AirQualityInfo(
        aqi: (json["aqi"] as num?)?.toInt() ?? 0,
        pm25: (json["pm25"] as num?)?.toDouble() ?? 0.0,
        gridKey: (json["grid_key"] ?? "").toString(),
        fetchedAt: DateTime.tryParse((json["fetched_at"] ?? "").toString()) ??
            DateTime.fromMillisecondsSinceEpoch(0),
      );
}

/// 轻量天气服务：
/// 1. 粗略网格（0.05° ≈ 5km）保护隐私并提升缓存命中率
/// 2. 动态 TTL 本地缓存（稳定天气 60m / 阴雾 30m / 雨雪雷 15m）
/// 3. 优先读取 Supabase 共享缓存（weather_cache），未命中再请求 Open-Meteo（免 Key）
class WeatherService extends ChangeNotifier {
  static final WeatherService instance = WeatherService._();
  WeatherService._();

  static const String _kWeatherCacheKey = "aegis_weather_cache_v1";
  static const String _kGeoCacheKey = "aegis_weather_geo_v1";
  static const String _kPartnerWeatherKey = "aegis_partner_weather_v1";
  static const String _kPartnerWeatherSyncTsKey =
      "aegis_partner_weather_sync_ts_v1";
  static const String _kManualCityKey = "aegis_weather_manual_city_v1";
  static const String _kAqiCacheKey = "aegis_weather_aqi_v1";
  static const String _kRainCacheKey = "aegis_weather_rain_v1";
  static const int _geoCacheTtlHours = 6;

  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 4),
      receiveTimeout: const Duration(seconds: 5),
    ),
  );

  WeatherSnapshot? _current;
  WeatherSnapshot? _partnerWeather;
  AirQualityInfo? _airQuality;
  String? _rainTip;
  String? _rainTipGridKey;
  DateTime? _rainTipFetchedAt;
  bool _airRainInFlight = false;
  double _lastPartnerWeatherSyncTs = 0.0;
  String? _manualCityName;
  double? _manualLat;
  double? _manualLon;
  bool _loading = false;
  Future<WeatherSnapshot?>? _inFlight;

  /// 当本机天气更新后触发静默同步至双人空间
  Future<void> Function(WeatherSnapshot? snap)? onSyncMyWeather;

  WeatherSnapshot? get current => _current;
  AirQualityInfo? get airQuality {
    final a = _airQuality;
    if (a == null) return null;
    if (DateTime.now().difference(a.fetchedAt).inHours >= 6) return null;
    return a;
  }

  /// 未来 1~6 小时降雨概率 ≥ 40% 时的温和带伞提醒（当前已下雨时不重复提示）
  String? get upcomingRainTip {
    final tip = _rainTip;
    final fetched = _rainTipFetchedAt;
    if (tip == null || tip.isEmpty || fetched == null) return null;
    if (DateTime.now().difference(fetched).inHours >= 3) return null;
    final k = _current?.kind;
    if (k == WeatherKind.lightRain ||
        k == WeatherKind.moderateRain ||
        k == WeatherKind.heavyRain ||
        k == WeatherKind.thunder) {
      return null;
    }
    return tip;
  }

  String? get manualCityName => _manualCityName;
  bool get hasManualCity =>
      _manualCityName != null &&
      _manualCityName!.isNotEmpty &&
      _manualLat != null &&
      _manualLon != null;

  /// 搭档当地天气（仅当 6 小时内有同步时有效，避免展示陈旧温度）
  WeatherSnapshot? get partnerWeather {
    if (_partnerWeather == null) return null;
    if (DateTime.now().difference(_partnerWeather!.fetchedAt).inHours >= 6) {
      return null;
    }
    return _partnerWeather;
  }

  bool get isLoading => _loading;

  /// 初始化时加载本地缓存（零网络请求）
  Future<void> init() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kWeatherCacheKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          _current = WeatherSnapshot.fromJson(decoded);
        }
      }
      final rawPartner = prefs.getString(_kPartnerWeatherKey);
      if (rawPartner != null && rawPartner.isNotEmpty) {
        final decodedPartner = jsonDecode(rawPartner);
        if (decodedPartner is Map<String, dynamic>) {
          _partnerWeather = WeatherSnapshot.fromJson(decodedPartner);
        }
      }
      _lastPartnerWeatherSyncTs =
          prefs.getDouble(_kPartnerWeatherSyncTsKey) ?? 0.0;
      final rawManual = prefs.getString(_kManualCityKey);
      if (rawManual != null && rawManual.isNotEmpty) {
        final map = jsonDecode(rawManual);
        if (map is Map<String, dynamic>) {
          _manualCityName = (map["city"] ?? "").toString().trim();
          _manualLat = (map["lat"] as num?)?.toDouble();
          _manualLon = (map["lon"] as num?)?.toDouble();
        }
      }
      final rawAqi = prefs.getString(_kAqiCacheKey);
      if (rawAqi != null && rawAqi.isNotEmpty) {
        final decodedAqi = jsonDecode(rawAqi);
        if (decodedAqi is Map<String, dynamic>) {
          _airQuality = AirQualityInfo.fromJson(decodedAqi);
        }
      }
      final rawRain = prefs.getString(_kRainCacheKey);
      if (rawRain != null && rawRain.isNotEmpty) {
        final decodedRain = jsonDecode(rawRain);
        if (decodedRain is Map<String, dynamic>) {
          _rainTip = decodedRain["tip"]?.toString();
          _rainTipGridKey = decodedRain["grid_key"]?.toString();
          _rainTipFetchedAt = DateTime.tryParse(
            (decodedRain["fetched_at"] ?? "").toString(),
          );
        }
      }
      notifyListeners();
    } catch (_) {}
  }

  /// 设置手动选择的城市（优先级高于自动定位）
  Future<WeatherSnapshot?> setManualCity({
    required String cityName,
    required double lat,
    required double lon,
  }) async {
    _manualCityName = cityName.trim();
    _manualLat = lat;
    _manualLon = lon;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _kManualCityKey,
      jsonEncode({"city": _manualCityName, "lat": lat, "lon": lon}),
    );
    notifyListeners();
    return refreshIfNeeded(force: true);
  }

  /// 清除手动城市，恢复手机自动粗略定位
  Future<WeatherSnapshot?> clearManualCity() async {
    _manualCityName = null;
    _manualLat = null;
    _manualLon = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kManualCityKey);
    await prefs.remove(_kGeoCacheKey);
    notifyListeners();
    return refreshIfNeeded(force: true);
  }

  /// 使用 Open-Meteo 免费 Geocoding 接口搜索城市（无 Key），并在客户端做相关性过滤、去重与人口排序
  Future<List<WeatherCityOption>> searchCities(String query) async {
    final clean = query.trim();
    if (clean.isEmpty) return [];
    final lowerClean = clean.toLowerCase();
    // 去掉常见的行政区后缀以便更精准匹配（如「北京市」->「北京」）
    final stripped = clean.replaceFirst(RegExp(r'(市|县|区|省|盟|州)$'), '').trim();
    final core = stripped.isNotEmpty ? stripped : clean;
    final lowerCore = core.toLowerCase();
    final hasCjk = RegExp(r'[\u4e00-\u9fff]').hasMatch(clean);

    try {
      Future<List<dynamic>> fetchRaw(String term) async {
        final resp = await _dio.get<Map<String, dynamic>>(
          "https://geocoding-api.open-meteo.com/v1/search",
          queryParameters: {
            "name": term,
            "count": 20,
            "language": "zh",
            "format": "json",
          },
        );
        final r = resp.data?["results"];
        return r is List ? r : const [];
      }

      List<dynamic> results = await fetchRaw(clean);
      // Open-Meteo 中文库很多区/县不带「区/县/市」后缀，原词无结果时自动用核心词回退查询
      if (results.isEmpty && core != clean) {
        results = await fetchRaw(core);
      }
      if (results.isEmpty) {
        return await _searchCitiesViaQWeatherEdge(clean);
      }

      final scored = <({
        WeatherCityOption option,
        int score,
        int pop,
      })>[];
      final seen = <String>{};

      for (final raw in results) {
        if (raw is! Map) continue;
        final name = (raw["name"] ?? "").toString().trim();
        final admin1 = (raw["admin1"] ?? "").toString().trim();
        final admin2 = (raw["admin2"] ?? "").toString().trim();
        final admin3 = (raw["admin3"] ?? "").toString().trim();
        final country = (raw["country"] ?? "").toString().trim();
        final countryCode = (raw["country_code"] ?? "").toString().toUpperCase();
        final featureCode = (raw["feature_code"] ?? "").toString().toUpperCase();
        final pop = (raw["population"] as num?)?.toInt() ?? 0;
        final lat = (raw["latitude"] as num?)?.toDouble();
        final lon = (raw["longitude"] as num?)?.toDouble();
        if (name.isEmpty || lat == null || lon == null) continue;

        // 仅保留城市/城镇/村镇/行政区（GeoNames: PPL* 居住地、ADM* 行政区），过滤机场/车站/景点等 POI
        if (featureCode.isNotEmpty &&
            !featureCode.startsWith("PPL") &&
            !featureCode.startsWith("ADM")) {
          continue;
        }
        if (RegExp(r'(国际机场|机场|火车站|高铁站|地铁站|客运站|汽车站|航站楼|码头)$')
            .hasMatch(name)) {
          continue;
        }

        final lowerName = name.toLowerCase();
        final lowerAdmin1 = admin1.toLowerCase();

        // 相关性打分：过滤掉名称与上级行政区均不包含搜索词的无关条目
        int matchScore = 0;
        if (hasCjk) {
          if (name == clean || name == core) {
            matchScore = 100;
          } else if (name.startsWith(core)) {
            matchScore = 80;
          } else if (name.contains(core)) {
            matchScore = 60;
          } else if (admin1.contains(core) && !admin1.contains(name)) {
            matchScore = 20;
          } else {
            // 中文搜索时，直接丢弃与关键字无关的条目
            continue;
          }
        } else {
          if (lowerName == lowerClean || lowerName == lowerCore) {
            matchScore = 100;
          } else if (lowerName.startsWith(lowerCore)) {
            matchScore = 80;
          } else if (lowerName.contains(lowerCore)) {
            matchScore = 60;
          } else if (lowerAdmin1.contains(lowerCore)) {
            matchScore = 25;
          } else {
            continue;
          }
        }

        // 去重（保留不同上下级归属的同名地区）
        final dedupKey = "$name|$admin3|$admin2|$admin1|$country";
        if (!seen.add(dedupKey)) continue;

        // 城市等级加权（确保主城市始终置顶）
        if (featureCode == "PPLC") {
          matchScore += 50;
        } else if (featureCode == "PPLA") {
          matchScore += 40;
        } else if (featureCode == "PPLA2") {
          matchScore += 30;
        } else if (featureCode == "ADM1" || featureCode == "ADM2") {
          matchScore += 25;
        } else if (featureCode == "PPLA3") {
          matchScore += 15;
        }

        // 国内城市在同等匹配度下略优先
        final isCn = countryCode == "CN" || country == "中国";
        if (isCn) matchScore += 10;

        // 等级/类型标签，避免同名村镇造成混淆
        final levelLabel = switch (featureCode) {
          "PPLC" => "首都",
          "PPLA" => "省会/首府",
          "PPLA2" => "地级市",
          "PPLA3" => "区/县级市",
          "PPLA4" => "乡镇",
          "ADM1" => "省级行政区",
          "ADM2" => "地级行政区",
          "ADM3" => "区/县",
          "PPLX" => "城区",
          _ when pop >= 500000 => "大城市",
          _ when pop >= 50000 => "城市",
          _ when pop >= 5000 => "城镇",
          _ => "村镇",
        };

        // 明确拼接完整上下级关系（去重，避免如「北京 · 北京市」多余重复）
        final regionParts = <String>[];
        for (final part in [admin3, admin2, admin1, country]) {
          if (part.isEmpty || part == name) continue;
          if (!regionParts.contains(part)) {
            regionParts.add(part);
          }
        }
        final subtitle = [levelLabel, ...regionParts].join(" · ");

        scored.add((
          option: WeatherCityOption(
            name: name,
            subtitle: subtitle,
            lat: lat,
            lon: lon,
          ),
          score: matchScore,
          pop: pop,
        ));
      }

      scored.sort((a, b) {
        final byScore = b.score.compareTo(a.score);
        if (byScore != 0) return byScore;
        return b.pop.compareTo(a.pop);
      });

      final finalResults = scored.take(8).map((e) => e.option).toList();
      if (finalResults.isEmpty) {
        return await _searchCitiesViaQWeatherEdge(clean);
      }
      return finalResults;
    } catch (_) {
      return await _searchCitiesViaQWeatherEdge(clean);
    }
  }

  /// 和风 GeoAPI 城市搜索兜底（仅当 Open-Meteo 无结果或失败时调用，节省额度）
  Future<List<WeatherCityOption>> _searchCitiesViaQWeatherEdge(
    String query,
  ) async {
    final url = AppConstants.supabaseUrl;
    final key = AppConstants.supabaseAnonKey;
    if (url.isEmpty || key.isEmpty) return [];

    try {
      final resp = await _dio.post<Map<String, dynamic>>(
        "$url/functions/v1/qweather-proxy",
        data: {
          "action": "city_lookup",
          "q": query,
        },
        options: Options(
          headers: {
            "apikey": key,
            "Authorization": "Bearer $key",
          },
          receiveTimeout: const Duration(milliseconds: 3500),
          sendTimeout: const Duration(seconds: 3),
        ),
      );
      final data = resp.data;
      if (data == null || data["ok"] != true) return [];
      final rawList = data["locations"];
      if (rawList is! List) return [];

      final seen = <String>{};
      final out = <WeatherCityOption>[];
      for (final item in rawList) {
        if (item is! Map) continue;
        final name = (item["name"] ?? "").toString().trim();
        final adm2 = (item["adm2"] ?? "").toString().trim();
        final adm1 = (item["adm1"] ?? "").toString().trim();
        final country = (item["country"] ?? "").toString().trim();
        final lat = (item["lat"] as num?)?.toDouble();
        final lon = (item["lon"] as num?)?.toDouble();
        if (name.isEmpty || lat == null || lon == null) continue;

        final dedupKey = "$name|$adm2|$adm1|$country";
        if (!seen.add(dedupKey)) continue;

        final regionParts = <String>[];
        for (final part in [adm2, adm1, country]) {
          if (part.isEmpty || part == name) continue;
          if (!regionParts.contains(part)) {
            regionParts.add(part);
          }
        }
        final subtitle = regionParts.join(" · ");

        out.add(WeatherCityOption(
          name: name,
          subtitle: subtitle,
          lat: lat,
          lon: lon,
        ));
      }
      return out.take(8).toList();
    } catch (_) {
      return [];
    }
  }

  /// 静默更新搭档当地天气（不弹通知、不进收件箱）
  void replacePartnerWeather(WeatherSnapshot? remote, double remoteTs) {
    if (remote == null && remoteTs == 0.0) {
      final had = _partnerWeather != null;
      _partnerWeather = null;
      _lastPartnerWeatherSyncTs = 0.0;
      SharedPreferences.getInstance().then((prefs) {
        prefs.remove(_kPartnerWeatherKey);
        prefs.setDouble(_kPartnerWeatherSyncTsKey, 0.0);
      });
      if (had) notifyListeners();
      return;
    }

    if (remoteTs < _lastPartnerWeatherSyncTs && _partnerWeather != null) return;
    _lastPartnerWeatherSyncTs = remoteTs;
    _partnerWeather = remote;
    SharedPreferences.getInstance().then((prefs) {
      if (remote == null) {
        prefs.remove(_kPartnerWeatherKey);
      } else {
        prefs.setString(_kPartnerWeatherKey, jsonEncode(remote.toJson()));
      }
      prefs.setDouble(_kPartnerWeatherSyncTsKey, remoteTs);
    });
    notifyListeners();
  }

  /// 将经纬度按 0.1°（约 10km）取整，用于共享缓存键与隐私保护（大幅提升同城命中率）
  static String toGridKey(double lat, double lon) {
    final gLat = (lat * 10).round() / 10.0;
    final gLon = (lon * 10).round() / 10.0;
    return "${gLat.toStringAsFixed(1)},${gLon.toStringAsFixed(1)}";
  }

  /// 根据需要刷新天气（自动去重 + 动态 TTL 节流；force=true 时立即重新定位并拉取最新天气）
  Future<WeatherSnapshot?> refreshIfNeeded({bool force = false}) async {
    if (!force && _current != null && _current!.isFresh()) {
      return _current;
    }
    if (_inFlight != null) {
      if (!force) return _inFlight!;
      await _inFlight;
    }

    final task = _doRefresh(force: force);
    _inFlight = task;
    try {
      return await task;
    } finally {
      if (identical(_inFlight, task)) {
        _inFlight = null;
      }
    }
  }

  /// 并发拉取 Open-Meteo 免费空气质量 AQI 与未来 6 小时降水概率提醒（0 和风额度消耗）
  Future<void> _refreshAirAndRainIfNeeded({
    required double lat,
    required double lon,
    required String gridKey,
    required bool force,
  }) async {
    if (_airRainInFlight) return;
    final aqiFresh = !force &&
        _airQuality != null &&
        _airQuality!.gridKey == gridKey &&
        _airQuality!.isFresh();
    final rainFresh = !force &&
        _rainTipGridKey == gridKey &&
        _rainTipFetchedAt != null &&
        DateTime.now().difference(_rainTipFetchedAt!).inMinutes < 45;
    if (aqiFresh && rainFresh) return;

    _airRainInFlight = true;
    bool changed = false;
    try {
      final results = await Future.wait<dynamic>([
        aqiFresh ? Future.value(null) : _fetchOpenMeteoAqi(lat, lon, gridKey),
        rainFresh ? Future.value(null) : _fetchOpenMeteoRainTip(lat, lon),
      ]);

      final nextAqi = results[0] as AirQualityInfo?;
      if (nextAqi != null) {
        _airQuality = nextAqi;
        changed = true;
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_kAqiCacheKey, jsonEncode(nextAqi.toJson()));
      }

      if (!rainFresh) {
        final rainResult = results[1] as ({bool ok, String? tip})?;
        if (rainResult != null && rainResult.ok) {
          _rainTip = rainResult.tip;
          _rainTipGridKey = gridKey;
          _rainTipFetchedAt = DateTime.now();
          changed = true;
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(
            _kRainCacheKey,
            jsonEncode({
              "tip": _rainTip,
              "grid_key": gridKey,
              "fetched_at": _rainTipFetchedAt!.toIso8601String(),
            }),
          );
        }
      }
      if (changed) notifyListeners();
    } catch (_) {
    } finally {
      _airRainInFlight = false;
    }
  }

  Future<AirQualityInfo?> _fetchOpenMeteoAqi(
    double lat,
    double lon,
    String gridKey,
  ) async {
    try {
      final resp = await _dio.get<Map<String, dynamic>>(
        "https://air-quality-api.open-meteo.com/v1/air-quality",
        queryParameters: {
          "latitude": lat,
          "longitude": lon,
          "current": "us_aqi,pm2_5",
        },
        options: Options(receiveTimeout: const Duration(seconds: 4)),
      );
      final cur = resp.data?["current"];
      if (cur is! Map) return null;
      final aqi = (cur["us_aqi"] as num?)?.round();
      final pm25 = (cur["pm2_5"] as num?)?.toDouble();
      if (aqi == null || pm25 == null) return null;
      return AirQualityInfo(
        aqi: aqi,
        pm25: pm25,
        gridKey: gridKey,
        fetchedAt: DateTime.now(),
      );
    } catch (_) {
      return null;
    }
  }

  Future<({bool ok, String? tip})> _fetchOpenMeteoRainTip(
    double lat,
    double lon,
  ) async {
    try {
      final resp = await _dio.get<Map<String, dynamic>>(
        "https://api.open-meteo.com/v1/forecast",
        queryParameters: {
          "latitude": lat,
          "longitude": lon,
          "hourly": "precipitation_probability",
          "forecast_hours": 8,
          "timezone": "auto",
        },
        options: Options(receiveTimeout: const Duration(seconds: 4)),
      );
      final hourly = resp.data?["hourly"];
      final probs = hourly is Map ? hourly["precipitation_probability"] : null;
      if (probs is! List || probs.isEmpty) return (ok: true, tip: null);

      int maxProb = 0;
      int maxHour = 1;
      final upper = probs.length < 7 ? probs.length : 7;
      for (int i = 1; i < upper; i++) {
        final p = (probs[i] as num?)?.round() ?? 0;
        if (p > maxProb) {
          maxProb = p;
          maxHour = i;
        }
      }
      if (maxProb >= 40) {
        return (
          ok: true,
          tip: "$maxHour 小时后降雨概率 $maxProb%，出门记得带伞",
        );
      }
      return (ok: true, tip: null);
    } catch (_) {
      return (ok: false, tip: null);
    }
  }

  Future<WeatherSnapshot?> _doRefresh({required bool force}) async {
    _loading = true;
    notifyListeners();
    final totalSw = Stopwatch()..start();
    try {
      final geoSw = Stopwatch()..start();
      final geo = await _resolveCoarseLocation(force: force);
      if (kDebugMode) {
        debugPrint(
          "[WeatherPerf] geo=${geoSw.elapsedMilliseconds}ms city='${geo?.city}'",
        );
      }
      if (geo == null) return _current;

      final lat = geo.lat;
      final lon = geo.lon;
      final gridKey = toGridKey(lat, lon);

      // 异步并发补拉 Open-Meteo 免费 AQI 与未来几小时降雨提醒（0 和风额度、不阻塞主天气刷新）
      unawaited(
        _refreshAirAndRainIfNeeded(
          lat: lat,
          lon: lon,
          gridKey: gridKey,
          force: force,
        ),
      );

      // 1. 读取 Supabase 共享缓存：
      //    - 自动刷新：在动态 TTL 内直接复用（0 消耗）
      //    - 手动刷新：3 分钟内同网格刚更新过则防连点直接复用，避免手快连点烧额度
      final shared = await _tryFetchSupabaseCache(gridKey);
      if (shared != null) {
        final ageMins = DateTime.now().difference(shared.fetchedAt).inMinutes;
        if ((!force && shared.isFresh()) || (force && ageMins < 3)) {
          // 若命中缓存但城市名仍是英文，优先复用本地同网格中文名，否则补查一次中文名
          if (!_hasCjk(shared.cityName)) {
            final localPreserved = _preserveZhCity(shared);
            if (_hasCjk(localPreserved.cityName)) {
              await _saveSnapshot(localPreserved);
              unawaited(_tryUpsertSupabaseCache(localPreserved));
              return localPreserved;
            }
            final zhCity = await _reverseCityLabel(lat, lon);
            if (zhCity.isNotEmpty) {
              final upgraded = shared.copyWithCity(zhCity);
              await _saveSnapshot(upgraded);
              unawaited(_tryUpsertSupabaseCache(upgraded));
              return upgraded;
            }
          }
          final safeShared = _preserveZhCity(shared);
          await _saveSnapshot(safeShared);
          return safeShared;
        }
      }

      // 2. 并行拉取「中文城市名反查」与「和风天气主力（失败自动回退 Open-Meteo）」
      //    若 ipwho.is 返回了纯英文城市名（如 "Harbin"），仍并发调用中文逆地理拿到「哈尔滨」
      final netSw = Stopwatch()..start();
      final hasZhCity =
          geo.city.isNotEmpty && RegExp(r'[\u4e00-\u9fff]').hasMatch(geo.city);
      final cityFuture = hasZhCity
          ? Future.value(geo.city)
          : _reverseCityLabel(lat, lon).then(
              (zh) => zh.isNotEmpty ? zh : geo.city,
            );
      final weatherFuture = _fetchLiveWeatherWithFallback(
        lat: lat,
        lon: lon,
        cityName: geo.city,
        gridKey: gridKey,
      );

      final results = await Future.wait<dynamic>([cityFuture, weatherFuture]);
      if (kDebugMode) {
        debugPrint(
          "[WeatherPerf] net=${netSw.elapsedMilliseconds}ms total=${totalSw.elapsedMilliseconds}ms",
        );
      }
      final resolvedCity = (results[0] as String?) ?? geo.city;
      final rawLive = results[1] as WeatherSnapshot?;

      if (rawLive != null) {
        final useResolvedCity =
            resolvedCity.isNotEmpty && resolvedCity != rawLive.cityName;
        final live = _preserveZhCity(
          useResolvedCity ? rawLive.copyWithCity(resolvedCity) : rawLive,
        );
        await _saveSnapshot(live);
        unawaited(_tryUpsertSupabaseCache(live));
        return live;
      }

      return _current;
    } catch (_) {
      return _current;
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  Future<_GeoPoint?> _resolveCoarseLocation({bool force = false}) async {
    // 1. 优先使用用户手动选择的城市
    if (hasManualCity) {
      return _GeoPoint(
        lat: _manualLat!,
        lon: _manualLon!,
        city: _manualCityName!,
      );
    }

    final prefs = await SharedPreferences.getInstance();
    if (!force) {
      final raw = prefs.getString(_kGeoCacheKey);
      if (raw != null && raw.isNotEmpty) {
        try {
          final map = jsonDecode(raw) as Map<String, dynamic>;
          final ts = DateTime.tryParse((map["ts"] ?? "").toString());
          if (ts != null &&
              DateTime.now().difference(ts).inHours < _geoCacheTtlHours) {
            final lat = (map["lat"] as num?)?.toDouble();
            final lon = (map["lon"] as num?)?.toDouble();
            if (lat != null && lon != null) {
              return _GeoPoint(
                lat: lat,
                lon: lon,
                city: (map["city"] ?? "").toString(),
              );
            }
          }
        } catch (_) {}
      }
    }

    // 2. 优先尝试手机系统粗略定位（先读瞬时已知位置，避免室内/模拟器苦等 10 秒超时）
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (serviceEnabled) {
        LocationPermission permission = await Geolocator.checkPermission();
        if (permission == LocationPermission.denied) {
          permission = await Geolocator.requestPermission();
        }
        if (permission == LocationPermission.whileInUse ||
            permission == LocationPermission.always) {
          Position? pos = await Geolocator.getLastKnownPosition();
          pos ??= await Geolocator.getCurrentPosition(
            locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.low,
              timeLimit: Duration(milliseconds: 1000),
            ),
          );
          final point = _GeoPoint(
            lat: pos.latitude,
            lon: pos.longitude,
            city: "",
          );
          await prefs.setString(
            _kGeoCacheKey,
            jsonEncode({
              "lat": pos.latitude,
              "lon": pos.longitude,
              "city": "",
              "ts": DateTime.now().toIso8601String(),
            }),
          );
          return point;
        }
      }
    } catch (_) {}

    // 3. 兜底：若用户未授予定位权限或无定位服务，降级为粗略 IP 定位（限制超时避免久等）
    try {
      final resp = await _dio.get<Map<String, dynamic>>(
        "https://ipwho.is/",
        options: Options(receiveTimeout: const Duration(milliseconds: 2500)),
      );
      final data = resp.data;
      if (data != null && data["success"] == true) {
        final lat = (data["latitude"] as num?)?.toDouble();
        final lon = (data["longitude"] as num?)?.toDouble();
        final city = (data["city"] ?? data["region"] ?? "").toString();
        if (lat != null && lon != null) {
          final point = _GeoPoint(lat: lat, lon: lon, city: city);
          await prefs.setString(
            _kGeoCacheKey,
            jsonEncode({
              "lat": lat,
              "lon": lon,
              "city": city,
              "ts": DateTime.now().toIso8601String(),
            }),
          );
          return point;
        }
      }
    } catch (_) {}

    return null;
  }

  static bool _hasCjk(String s) => RegExp(r'[\u4e00-\u9fff]').hasMatch(s);

  /// 若新快照城市名为英文，而本地同网格旧缓存已有中文名，则保留中文名避免被覆盖
  WeatherSnapshot _preserveZhCity(WeatherSnapshot next) {
    final prev = _current;
    if (!_hasCjk(next.cityName) &&
        prev != null &&
        prev.gridKey == next.gridKey &&
        _hasCjk(prev.cityName)) {
      return next.copyWithCity(prev.cityName);
    }
    return next;
  }

  /// 拼接「市 + 区」（自动去重，如「哈尔滨市 南岗区」「北京市 海淀区」）
  static String _joinCityAndDistrict(String city, String district) {
    final c = city.trim();
    final d = district.trim();
    if (c.isEmpty) return d;
    if (d.isEmpty || d == c || c.contains(d)) return c;
    if (d.contains(c)) return d;
    return "$c $d";
  }

  /// 轻量逆地理编码（BigDataCloud 优先，失败/非中文时自动兜底 Nominatim，同时返回中文「市 区」）
  Future<String> _reverseCityLabel(double lat, double lon) async {
    try {
      final resp = await _dio.get<Map<String, dynamic>>(
        "https://api.bigdatacloud.net/data/reverse-geocode-client",
        queryParameters: {
          "latitude": lat.toStringAsFixed(3),
          "longitude": lon.toStringAsFixed(3),
          "localityLanguage": "zh",
        },
        options: Options(receiveTimeout: const Duration(seconds: 5)),
      );
      final data = resp.data;
      if (data != null) {
        final city = (data["city"] ?? data["principalSubdivision"] ?? "")
            .toString()
            .trim();
        final district = (data["locality"] ?? "").toString().trim();
        final joined = _joinCityAndDistrict(
          _hasCjk(city) ? city : "",
          _hasCjk(district) ? district : "",
        );
        if (_hasCjk(joined)) return joined;
      }
    } catch (_) {}

    // 兜底：Nominatim 免费中文逆地理（0 和风额度）
    try {
      final resp = await _dio.get<Map<String, dynamic>>(
        "https://nominatim.openstreetmap.org/reverse",
        queryParameters: {
          "format": "json",
          "lat": lat.toStringAsFixed(3),
          "lon": lon.toStringAsFixed(3),
          "accept-language": "zh-CN",
          "zoom": 10,
        },
        options: Options(
          headers: {"User-Agent": "AegisApp/1.0"},
          receiveTimeout: const Duration(seconds: 5),
        ),
      );
      final addr = resp.data?["address"];
      if (addr is Map) {
        final city =
            (addr["city"] ?? addr["municipality"] ?? addr["state"] ?? "")
                .toString()
                .trim();
        final district = (addr["city_district"] ??
                addr["district"] ??
                addr["county"] ??
                addr["town"] ??
                "")
            .toString()
            .trim();
        final joined = _joinCityAndDistrict(
          _hasCjk(city) ? city : "",
          _hasCjk(district) ? district : "",
        );
        if (_hasCjk(joined)) return joined;
      }
    } catch (_) {}
    return "";
  }

  Future<WeatherSnapshot?> _tryFetchSupabaseCache(String gridKey) async {
    final url = AppConstants.supabaseUrl;
    final key = AppConstants.supabaseAnonKey;
    if (url.isEmpty || key.isEmpty) return null;

    try {
      final resp = await _dio.get<List<dynamic>>(
        "$url/rest/v1/weather_cache",
        queryParameters: {
          "grid_key": "eq.$gridKey",
          "select": "*",
          "limit": 1,
        },
        options: Options(
          headers: {
            "apikey": key,
            "Authorization": "Bearer $key",
          },
          validateStatus: (code) => code != null && code < 500,
        ),
      );
      if (resp.statusCode != 200 || resp.data == null || resp.data!.isEmpty) {
        return null;
      }
      final row = Map<String, dynamic>.from(resp.data!.first as Map);
      final kindName = (row["kind"] ?? "none").toString();
      final kind = WeatherKindX.fromNameCompat(kindName);
      final updatedAt = DateTime.tryParse((row["updated_at"] ?? "").toString()) ??
          DateTime.fromMillisecondsSinceEpoch(0);
      return WeatherSnapshot(
        kind: kind,
        temperatureC: (row["temp_c"] as num?)?.toDouble(),
        windSpeedKmh: (row["wind_kmh"] as num?)?.toDouble(),
        isDay: row["is_day"] != false,
        conditionText: (row["condition_text"] ?? kind.label).toString(),
        cityName: (row["city_name"] ?? "").toString(),
        gridKey: gridKey,
        source: "supabase_cache",
        fetchedAt: updatedAt,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _tryUpsertSupabaseCache(WeatherSnapshot snap) async {
    final url = AppConstants.supabaseUrl;
    final key = AppConstants.supabaseAnonKey;
    if (url.isEmpty || key.isEmpty) return;

    try {
      await _dio.post<void>(
        "$url/rest/v1/weather_cache",
        data: {
          "grid_key": snap.gridKey,
          "kind": snap.kind.name,
          "temp_c": snap.temperatureC,
          "wind_kmh": snap.windSpeedKmh,
          "is_day": snap.isDay,
          "condition_text": snap.conditionText,
          "city_name": snap.cityName,
          "source": snap.source,
          "updated_at": snap.fetchedAt.toUtc().toIso8601String(),
        },
        options: Options(
          headers: {
            "apikey": key,
            "Authorization": "Bearer $key",
            "Prefer": "resolution=merge-duplicates",
          },
          validateStatus: (code) => code != null && code < 500,
        ),
      );
    } catch (_) {}
  }

  /// 优先走 Supabase Edge Function 代理的和风天气（Ed25519 JWT 服务端签名），失败自动回退 Open-Meteo
  Future<WeatherSnapshot?> _fetchLiveWeatherWithFallback({
    required double lat,
    required double lon,
    required String cityName,
    required String gridKey,
  }) async {
    final qweather = await _fetchQWeatherViaEdge(
      lat: lat,
      lon: lon,
      cityName: cityName,
      gridKey: gridKey,
    );
    if (qweather != null) return qweather;
    return _fetchOpenMeteo(
      lat: lat,
      lon: lon,
      cityName: cityName,
      gridKey: gridKey,
    );
  }

  Future<WeatherSnapshot?> _fetchQWeatherViaEdge({
    required double lat,
    required double lon,
    required String cityName,
    required String gridKey,
  }) async {
    final url = AppConstants.supabaseUrl;
    final key = AppConstants.supabaseAnonKey;
    if (url.isEmpty || key.isEmpty) return null;

    try {
      final resp = await _dio.post<Map<String, dynamic>>(
        "$url/functions/v1/qweather-proxy",
        data: {
          "lat": lat,
          "lon": lon,
        },
        options: Options(
          headers: {
            "apikey": key,
            "Authorization": "Bearer $key",
          },
          receiveTimeout: const Duration(milliseconds: 3500),
          sendTimeout: const Duration(seconds: 3),
        ),
      );
      final data = resp.data;
      if (data == null || data["ok"] != true) return null;

      final icon = (data["icon"] ?? "").toString().trim();
      final text = (data["text"] ?? "").toString().trim();
      final isDay = data["is_day"] != false;
      final temp = (data["temp_c"] as num?)?.toDouble();
      final wind = (data["wind_kmh"] as num?)?.toDouble() ?? 0.0;

      final sunrise = data["sunrise"]?.toString();
      final sunset = data["sunset"]?.toString();

      final kind = _mapQWeatherIcon(
        icon: icon,
        isDay: isDay,
        windSpeedKmh: wind,
      );
      return WeatherSnapshot(
        kind: kind,
        temperatureC: temp,
        windSpeedKmh: wind,
        isDay: isDay,
        conditionText: text.isNotEmpty ? text : kind.label,
        cityName: cityName,
        gridKey: gridKey,
        source: "qweather",
        sunrise: sunrise,
        sunset: sunset,
        fetchedAt: DateTime.now(),
      );
    } catch (_) {
      return null;
    }
  }

  WeatherKind _mapQWeatherIcon({
    required String icon,
    required bool isDay,
    required double windSpeedKmh,
  }) {
    final code = int.tryParse(icon) ?? 100;
    // 雷暴
    if (code == 302 || code == 303 || code == 304) return WeatherKind.thunder;
    // 降雪
    if (code == 400 || code == 407 || code == 408 || code == 457) {
      return WeatherKind.lightSnow;
    }
    if (code == 401 || code == 404 || code == 405 || code == 406 || code == 409) {
      return WeatherKind.moderateSnow;
    }
    if (code >= 402 && code <= 499) return WeatherKind.heavySnow;
    // 降雨
    if (code == 300 || code == 305 || code == 309 || code == 314 || code == 350) {
      return WeatherKind.lightRain;
    }
    if (code == 301 || code == 306 || code == 313 || code == 315 || code == 351 || code == 399) {
      return WeatherKind.moderateRain;
    }
    if (code >= 307 && code <= 399) return WeatherKind.heavyRain;
    // 雾 / 霾 / 沙尘
    if (code >= 500 && code <= 515) return WeatherKind.fog;
    // 大风判定
    if (windSpeedKmh >= 30) return WeatherKind.wind;
    // 阴 / 多云
    if (code == 104) return WeatherKind.overcast;
    if (code == 101 || code == 102 || code == 103 || code == 151 || code == 152 || code == 153) {
      return WeatherKind.cloudy;
    }
    // 晴朗 / 星空夜
    if (code == 150) return WeatherKind.clearNight;
    return isDay ? WeatherKind.clearDay : WeatherKind.clearNight;
  }

  Future<WeatherSnapshot?> _fetchOpenMeteo({
    required double lat,
    required double lon,
    required String cityName,
    required String gridKey,
  }) async {
    final resp = await _dio.get<Map<String, dynamic>>(
      "https://api.open-meteo.com/v1/forecast",
      queryParameters: {
        "latitude": lat.toStringAsFixed(3),
        "longitude": lon.toStringAsFixed(3),
        "current": "temperature_2m,is_day,weather_code,wind_speed_10m",
        "timezone": "auto",
      },
    );
    final current = resp.data?["current"];
    if (current is! Map) return null;

    final code = (current["weather_code"] as num?)?.toInt() ?? 0;
    final isDay = (current["is_day"] as num?)?.toInt() != 0;
    final temp = (current["temperature_2m"] as num?)?.toDouble();
    final wind = (current["wind_speed_10m"] as num?)?.toDouble() ?? 0.0;

    final kind = _mapWmoCode(code: code, isDay: isDay, windSpeedKmh: wind);
    return WeatherSnapshot(
      kind: kind,
      temperatureC: temp,
      windSpeedKmh: wind,
      isDay: isDay,
      conditionText: _wmoDescription(code, isDay: isDay),
      cityName: cityName,
      gridKey: gridKey,
      source: "open_meteo",
      fetchedAt: DateTime.now(),
    );
  }

  WeatherKind _mapWmoCode({
    required int code,
    required bool isDay,
    required double windSpeedKmh,
  }) {
    if (code >= 95) return WeatherKind.thunder;

    // 降雪：小 / 中 / 大
    if (code == 71 || code == 85) return WeatherKind.lightSnow;
    if (code == 73 || code == 77) return WeatherKind.moderateSnow;
    if (code == 75 || code == 86) return WeatherKind.heavySnow;

    // 降雨：小 / 中 / 大
    if (code == 51 || code == 53 || code == 56 || code == 61 || code == 66 || code == 80) {
      return WeatherKind.lightRain;
    }
    if (code == 55 || code == 57 || code == 63 || code == 81) {
      return WeatherKind.moderateRain;
    }
    if (code == 65 || code == 67 || code == 82) {
      return WeatherKind.heavyRain;
    }

    if (code == 45 || code == 48) return WeatherKind.fog;
    if (windSpeedKmh >= 32) return WeatherKind.wind;
    if (code == 2) return WeatherKind.cloudy;
    if (code == 3) return WeatherKind.overcast;
    return isDay ? WeatherKind.clearDay : WeatherKind.clearNight;
  }

  String _wmoDescription(int code, {required bool isDay}) {
    if (code == 0) return isDay ? "晴朗" : "晴夜";
    if (code == 1) return isDay ? "大部晴朗" : "少云夜";
    if (code == 2) return "局部多云";
    if (code == 3) return "阴天";
    if (code == 45 || code == 48) return "雾";
    if (code == 51 || code == 53 || code == 56) return "毛毛雨";
    if (code == 55 || code == 57) return "细密中雨";
    if (code == 61 || code == 66) return "小雨";
    if (code == 63) return "中雨";
    if (code == 65 || code == 67) return "大雨";
    if (code == 71) return "小雪";
    if (code == 73 || code == 77) return "中雪";
    if (code == 75) return "大雪";
    if (code == 80) return "小阵雨";
    if (code == 81) return "中阵雨";
    if (code == 82) return "强阵雨";
    if (code == 85) return "小阵雪";
    if (code == 86) return "大阵雪";
    if (code >= 95) return "雷阵雨";
    return isDay ? "晴朗" : "晴夜";
  }

  Future<void> _saveSnapshot(WeatherSnapshot snap) async {
    _current = snap;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kWeatherCacheKey, jsonEncode(snap.toJson()));
    } catch (_) {}
    unawaited(onSyncMyWeather?.call(snap));
  }
}

class WeatherCityOption {
  final String name;
  final String subtitle;
  final double lat;
  final double lon;

  const WeatherCityOption({
    required this.name,
    required this.subtitle,
    required this.lat,
    required this.lon,
  });
}

class _GeoPoint {
  final double lat;
  final double lon;
  final String city;

  const _GeoPoint({
    required this.lat,
    required this.lon,
    required this.city,
  });
}
