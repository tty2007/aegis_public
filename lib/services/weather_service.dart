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
    required this.fetchedAt,
  });

  bool isFresh({DateTime? now}) {
    final current = now ?? DateTime.now();
    return current.difference(fetchedAt).inMinutes < kind.cacheTtlMinutes;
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
      fetchedAt: DateTime.tryParse((json["fetched_at"] ?? "").toString()) ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
  }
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
  static const int _geoCacheTtlHours = 6;

  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 4),
      receiveTimeout: const Duration(seconds: 5),
    ),
  );

  WeatherSnapshot? _current;
  WeatherSnapshot? _partnerWeather;
  double _lastPartnerWeatherSyncTs = 0.0;
  String? _manualCityName;
  double? _manualLat;
  double? _manualLon;
  bool _loading = false;
  Future<WeatherSnapshot?>? _inFlight;

  /// 当本机天气更新后触发静默同步至双人空间
  Future<void> Function(WeatherSnapshot? snap)? onSyncMyWeather;

  WeatherSnapshot? get current => _current;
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

  /// 使用 Open-Meteo 免费 Geocoding 接口搜索城市（无 Key）
  Future<List<WeatherCityOption>> searchCities(String query) async {
    final clean = query.trim();
    if (clean.isEmpty) return [];
    try {
      final resp = await _dio.get<Map<String, dynamic>>(
        "https://geocoding-api.open-meteo.com/v1/search",
        queryParameters: {
          "name": clean,
          "count": 8,
          "language": "zh",
          "format": "json",
        },
      );
      final results = resp.data?["results"];
      if (results is! List) return [];
      return results
          .whereType<Map>()
          .map((item) {
            final name = (item["name"] ?? "").toString().trim();
            final admin1 = (item["admin1"] ?? "").toString().trim();
            final country = (item["country"] ?? "").toString().trim();
            final lat = (item["latitude"] as num?)?.toDouble();
            final lon = (item["longitude"] as num?)?.toDouble();
            if (name.isEmpty || lat == null || lon == null) return null;
            final subtitle = [admin1, country]
                .where((e) => e.isNotEmpty && e != name)
                .join(" · ");
            return WeatherCityOption(
              name: name,
              subtitle: subtitle,
              lat: lat,
              lon: lon,
            );
          })
          .whereType<WeatherCityOption>()
          .toList();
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

  /// 将经纬度按 0.05°（约 5km）取整，用于共享缓存键与隐私保护
  static String toGridKey(double lat, double lon) {
    final gLat = (lat * 20).round() / 20.0;
    final gLon = (lon * 20).round() / 20.0;
    return "${gLat.toStringAsFixed(2)},${gLon.toStringAsFixed(2)}";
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

      // 1. 尝试读取 Supabase 共享缓存（表未创建时静默跳过）
      if (!force) {
        final shared = await _tryFetchSupabaseCache(gridKey);
        if (shared != null && shared.isFresh()) {
          await _saveSnapshot(shared);
          return shared;
        }
      }

      // 2. 并行拉取「中文城市名反查」与「Open-Meteo 实时天气」，大幅缩短等待时间
      final netSw = Stopwatch()..start();
      final cityFuture = geo.city.isNotEmpty
          ? Future.value(geo.city)
          : _reverseCityLabel(lat, lon);
      final weatherFuture = _fetchOpenMeteo(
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
        final live = (resolvedCity.isNotEmpty && rawLive.cityName.isEmpty)
            ? WeatherSnapshot(
                kind: rawLive.kind,
                temperatureC: rawLive.temperatureC,
                windSpeedKmh: rawLive.windSpeedKmh,
                isDay: rawLive.isDay,
                conditionText: rawLive.conditionText,
                cityName: resolvedCity,
                gridKey: rawLive.gridKey,
                source: rawLive.source,
                fetchedAt: rawLive.fetchedAt,
              )
            : rawLive;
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
              timeLimit: Duration(seconds: 2),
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

    // 3. 兜底：若用户未授予定位权限或无定位服务，降级为粗略 IP 定位
    try {
      final resp = await _dio.get<Map<String, dynamic>>(
        "https://ipwho.is/",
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

  /// 轻量逆地理编码（失败时返回空字符串，不影响天气准确性）
  Future<String> _reverseCityLabel(double lat, double lon) async {
    try {
      final resp = await _dio.get<Map<String, dynamic>>(
        "https://api.bigdatacloud.net/data/reverse-geocode-client",
        queryParameters: {
          "latitude": lat.toStringAsFixed(3),
          "longitude": lon.toStringAsFixed(3),
          "localityLanguage": "zh",
        },
        options: Options(receiveTimeout: const Duration(seconds: 3)),
      );
      final data = resp.data;
      if (data == null) return "";
      final city = (data["city"] ?? data["locality"] ?? data["principalSubdivision"] ?? "")
          .toString()
          .trim();
      return city;
    } catch (_) {
      return "";
    }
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
