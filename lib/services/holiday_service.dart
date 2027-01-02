import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 法定节假日 / 调休补班条目
class HolidayEntry {
  final String name;
  final bool isOffDay; // true = 休, false = 班

  const HolidayEntry({
    required this.name,
    required this.isOffDay,
  });

  Map<String, dynamic> toJson() => {
        'n': name,
        'o': isOffDay,
      };

  factory HolidayEntry.fromJson(Map<String, dynamic> json) => HolidayEntry(
        name: (json['n'] ?? '').toString(),
        isOffDay: json['o'] == true,
      );
}

/// 农历日期与副标题信息
class LunarDayInfo {
  final int year;
  final int month;
  final int day;
  final bool isLeap;
  final String label; // 月历下方展示的短文本（优先节日 > 节气 > 农历月/日）
  final bool isHighlight; // 是否为节日或节气（用于着色）

  const LunarDayInfo({
    required this.year,
    required this.month,
    required this.day,
    required this.isLeap,
    required this.label,
    required this.isHighlight,
  });
}

/// 法定节假日「休/班」服务（timor.tech 免费免 Key，按年本地缓存，一年只请求一次）
class HolidayService extends ChangeNotifier {
  HolidayService._();
  static final HolidayService instance = HolidayService._();

  static const String _prefsPrefix = 'aegis_holiday_year_';
  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 5),
      receiveTimeout: const Duration(seconds: 6),
    ),
  );

  // year -> {'YYYY-MM-DD': HolidayEntry}
  final Map<int, Map<String, HolidayEntry>> _yearCache = {};
  final Set<int> _loadedPrefsYears = {};
  final Set<int> _fetchedNetworkYears = {};
  final Map<int, Future<void>> _inFlight = {};

  static String _fmtKey(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// 同步获取指定日期的休/班条目（未加载时返回 null，不阻塞 UI）
  HolidayEntry? getHoliday(DateTime date) {
    final map = _yearCache[date.year];
    if (map == null) return null;
    return map[_fmtKey(date)];
  }

  /// 确保某年的节假日数据已加载（先读本地缓存，未命中再请求网络并持久化）
  void ensureYearLoaded(int year) {
    if (year < 2015 || year > 2035) return;
    if (_loadedPrefsYears.contains(year) &&
        (_yearCache[year]?.isNotEmpty == true ||
            _fetchedNetworkYears.contains(year))) {
      return;
    }
    if (_inFlight.containsKey(year)) return;
    _inFlight[year] = _loadYear(year).whenComplete(() => _inFlight.remove(year));
  }

  Future<void> _loadYear(int year) async {
    bool changed = false;
    if (!_loadedPrefsYears.contains(year)) {
      _loadedPrefsYears.add(year);
      try {
        final prefs = await SharedPreferences.getInstance();
        final raw = prefs.getString('$_prefsPrefix$year');
        if (raw != null && raw.isNotEmpty) {
          final decoded = jsonDecode(raw);
          if (decoded is Map) {
            final map = <String, HolidayEntry>{};
            decoded.forEach((k, v) {
              if (v is Map) {
                map[k.toString()] =
                    HolidayEntry.fromJson(Map<String, dynamic>.from(v));
              }
            });
            if (map.isNotEmpty) {
              _yearCache[year] = map;
              changed = true;
            }
          }
        }
      } catch (_) {}
      if (changed) notifyListeners();
      if (_yearCache[year]?.isNotEmpty == true) return;
    }

    if (_fetchedNetworkYears.contains(year)) return;
    _fetchedNetworkYears.add(year);

    try {
      final resp = await _dio.get<Map<String, dynamic>>(
        'https://timor.tech/api/holiday/year/$year',
      );
      final data = resp.data;
      if (data == null || data['code'] != 0) return;
      final holidayObj = data['holiday'];
      if (holidayObj is! Map) return;

      final parsed = <String, HolidayEntry>{};
      holidayObj.forEach((_, v) {
        if (v is! Map) return;
        final dateStr = (v['date'] ?? '').toString().trim();
        final name = (v['name'] ?? '').toString().trim();
        final isOff = v['holiday'] == true;
        if (dateStr.length == 10) {
          parsed[dateStr] = HolidayEntry(name: name, isOffDay: isOff);
        }
      });

      if (parsed.isNotEmpty) {
        _yearCache[year] = parsed;
        notifyListeners();
        try {
          final prefs = await SharedPreferences.getInstance();
          final jsonMap = <String, dynamic>{};
          parsed.forEach((k, v) => jsonMap[k] = v.toJson());
          await prefs.setString('$_prefsPrefix$year', jsonEncode(jsonMap));
        } catch (_) {}
      }
    } catch (_) {
      // 网络失败允许下次重新尝试
      _fetchedNetworkYears.remove(year);
    }
  }
}

/// 纯 Dart 离线农历 / 二十四节气 / 常见节日计算（1900–2100，零依赖、零联网、带缓存）
class LunarCalendar {
  LunarCalendar._();

  // 1900–2100 农历编码表（低 4 位闰月月份，第 4..15 位各月大小，第 16 位闰月大小）
  static const List<int> _lunarInfo = [
    0x04bd8, 0x04ae0, 0x0a570, 0x054d5, 0x0d260, 0x0d950, 0x16554, 0x056a0, 0x09ad0, 0x055d2,
    0x04ae0, 0x0a5b6, 0x0a4d0, 0x0d250, 0x1d255, 0x0b540, 0x0d6a0, 0x0ada2, 0x095b0, 0x14977,
    0x04970, 0x0a4b0, 0x0b4b5, 0x06a50, 0x06d40, 0x1ab54, 0x02b60, 0x09570, 0x052f2, 0x04970,
    0x06566, 0x0d4a0, 0x0ea50, 0x06e95, 0x05ad0, 0x02b60, 0x186e3, 0x092e0, 0x1c8d7, 0x0c950,
    0x0d4a0, 0x1d8a6, 0x0b550, 0x056a0, 0x1a5b4, 0x025d0, 0x092d0, 0x0d2b2, 0x0a950, 0x0b557,
    0x06ca0, 0x0b550, 0x15355, 0x04da0, 0x0a5b0, 0x14573, 0x052b0, 0x0a9a8, 0x0e950, 0x06aa0,
    0x0aea6, 0x0ab50, 0x04b60, 0x0aae4, 0x0a570, 0x05260, 0x0f263, 0x0d950, 0x05b57, 0x056a0,
    0x096d0, 0x04dd5, 0x04ad0, 0x0a4d0, 0x0d4d4, 0x0d250, 0x0d558, 0x0b540, 0x0b6a0, 0x195a6,
    0x095b0, 0x049b0, 0x0a974, 0x0a4b0, 0x0b27a, 0x06a50, 0x06d40, 0x0af46, 0x0ab60, 0x09570,
    0x04af5, 0x04970, 0x064b0, 0x074a3, 0x0ea50, 0x06b58, 0x055c0, 0x0ab60, 0x096d5, 0x092e0,
    0x0c960, 0x0d954, 0x0d4a0, 0x0da50, 0x07552, 0x056a0, 0x0abb7, 0x025d0, 0x092d0, 0x0cab5,
    0x0a950, 0x0b4a0, 0x0baa4, 0x0ad50, 0x055d9, 0x04ba0, 0x0a5b0, 0x15176, 0x052b0, 0x0a930,
    0x07954, 0x06aa0, 0x0ad50, 0x05b52, 0x04b60, 0x0a6e6, 0x0a4e0, 0x0d260, 0x0ea65, 0x0d530,
    0x05aa0, 0x076a3, 0x096d0, 0x04afb, 0x04ad0, 0x0a4d0, 0x1d0b6, 0x0d250, 0x0d520, 0x0dd45,
    0x0b5a0, 0x056d0, 0x055b2, 0x049b0, 0x0a577, 0x0a4b0, 0x0aa50, 0x1b255, 0x06d20, 0x0ada0,
    0x14b63, 0x09370, 0x049f8, 0x04970, 0x064b0, 0x168a6, 0x0ea50, 0x06b20, 0x1a6c4, 0x0aae0,
    0x0a2e0, 0x0d2e3, 0x0c960, 0x0d557, 0x0d4a0, 0x0da50, 0x05d55, 0x056a0, 0x0a6d0, 0x055d4,
    0x052d0, 0x0a9b8, 0x0a950, 0x0b4a0, 0x0b6a6, 0x0ad50, 0x055a0, 0x0aba4, 0x0a5b0, 0x052b0,
    0x0b273, 0x06930, 0x07337, 0x06aa0, 0x0ad50, 0x14b55, 0x04b60, 0x0a570, 0x054e4, 0x0d160,
    0x0e968, 0x0d520, 0x0daa0, 0x16aa6, 0x056d0, 0x04ae0, 0x0a9d4, 0x0a2d0, 0x0d150, 0x0f252,
    0x0d520,
  ];

  static const List<int> _solarTermInfo = [
    0, 21208, 42467, 63836, 85337, 107014, 128867, 150921,
    173149, 195551, 218072, 240693, 263343, 285989, 308563, 331033,
    353350, 375494, 397447, 419210, 440795, 462224, 483532, 504758,
  ];

  static const List<String> _solarTerms = [
    '小寒', '大寒', '立春', '雨水', '惊蛰', '春分',
    '清明', '谷雨', '立夏', '小满', '芒种', '夏至',
    '小暑', '大暑', '立秋', '处暑', '白露', '秋分',
    '寒露', '霜降', '立冬', '小雪', '大雪', '冬至',
  ];

  static const List<String> _monthNames = [
    '', '正月', '二月', '三月', '四月', '五月', '六月',
    '七月', '八月', '九月', '十月', '冬月', '腊月',
  ];

  static const List<String> _dayNames = [
    '', '初一', '初二', '初三', '初四', '初五', '初六', '初七', '初八', '初九', '初十',
    '十一', '十二', '十三', '十四', '十五', '十六', '十七', '十八', '十九', '二十',
    '廿一', '廿二', '廿三', '廿四', '廿五', '廿六', '廿七', '廿八', '廿九', '三十',
  ];

  static const Map<int, String> _solarFestivals = {
    101: '元旦',
    214: '情人节',
    308: '妇女节',
    401: '愚人节',
    501: '劳动节',
    504: '青年节',
    601: '儿童节',
    910: '教师节',
    1001: '国庆',
    1225: '圣诞',
  };

  static const Map<int, String> _lunarFestivals = {
    101: '春节',
    115: '元宵',
    202: '龙抬头',
    505: '端午',
    707: '七夕',
    715: '中元',
    815: '中秋',
    909: '重阳',
    1208: '腊八',
    1223: '小年',
  };

  static final Map<int, LunarDayInfo> _cache = {};
  static final Map<int, Map<int, String>> _termCacheByYear = {};

  static int _leapMonth(int year) => _lunarInfo[year - 1900] & 0xf;

  static int _leapDays(int year) {
    if (_leapMonth(year) == 0) return 0;
    return (_lunarInfo[year - 1900] & 0x10000) != 0 ? 30 : 29;
  }

  static int _monthDays(int year, int month) =>
      (_lunarInfo[year - 1900] & (0x10000 >> month)) != 0 ? 30 : 29;

  static int _yearDays(int year) {
    int sum = 348;
    for (int i = 0x8000; i > 0x8; i >>= 1) {
      sum += (_lunarInfo[year - 1900] & i) != 0 ? 1 : 0;
    }
    return sum + _leapDays(year);
  }

  static Map<int, String> _solarTermsForYear(int year) {
    final cached = _termCacheByYear[year];
    if (cached != null) return cached;

    final map = <int, String>{};
    final baseUtcMs = DateTime.utc(1900, 1, 6, 2, 5).millisecondsSinceEpoch;
    for (int i = 0; i < 24; i++) {
      final offMs = ((31556925974.7 * (year - 1900)) +
              _solarTermInfo[i] * 60000)
          .round();
      final dt = DateTime.fromMillisecondsSinceEpoch(
        baseUtcMs + offMs,
        isUtc: true,
      ).add(const Duration(hours: 8));
      map[dt.month * 100 + dt.day] = _solarTerms[i];
    }
    if (_termCacheByYear.length > 40) _termCacheByYear.clear();
    _termCacheByYear[year] = map;
    return map;
  }

  /// 获取某公历日期的农历及月历短标签（带缓存）
  static LunarDayInfo of(DateTime date) {
    final y = date.year;
    final m = date.month;
    final d = date.day;
    final cacheKey = y * 10000 + m * 100 + d;
    final hit = _cache[cacheKey];
    if (hit != null) return hit;

    if (y < 1900 || y > 2100) {
      return const LunarDayInfo(
        year: 0,
        month: 0,
        day: 0,
        isLeap: false,
        label: '',
        isHighlight: false,
      );
    }

    int offset = DateTime.utc(y, m, d)
        .difference(DateTime.utc(1900, 1, 31))
        .inDays;

    int lunarYear = 1900;
    int daysInYear = 0;
    while (lunarYear < 2101 && offset > 0) {
      daysInYear = _yearDays(lunarYear);
      offset -= daysInYear;
      lunarYear++;
    }
    if (offset < 0) {
      offset += daysInYear;
      lunarYear--;
    }

    final leap = _leapMonth(lunarYear);
    bool isLeap = false;
    int lunarMonth = 1;
    int daysInMonth = 0;
    while (lunarMonth <= 12 && offset > 0) {
      if (leap > 0 && lunarMonth == leap + 1 && !isLeap) {
        lunarMonth--;
        isLeap = true;
        daysInMonth = _leapDays(lunarYear);
      } else {
        daysInMonth = _monthDays(lunarYear, lunarMonth);
      }
      if (isLeap && lunarMonth == leap + 1) isLeap = false;
      offset -= daysInMonth;
      lunarMonth++;
    }

    if (offset == 0 && leap > 0 && lunarMonth == leap + 1) {
      if (isLeap) {
        isLeap = false;
      } else {
        isLeap = true;
        lunarMonth--;
      }
    }
    if (offset < 0) {
      offset += daysInMonth;
      lunarMonth--;
    }
    final lunarDay = offset + 1;

    // 除夕判断：腊月最后一天
    final isEve = !isLeap &&
        lunarMonth == 12 &&
        lunarDay == _monthDays(lunarYear, 12);

    final mdKey = m * 100 + d;
    final lunarMdKey = lunarMonth * 100 + lunarDay;
    final term = _solarTermsForYear(y)[mdKey];
    final solarFest = _solarFestivals[mdKey];
    final lunarFest = isLeap ? null : (isEve ? '除夕' : _lunarFestivals[lunarMdKey]);

    String label;
    bool highlight = false;
    if (solarFest != null) {
      label = solarFest;
      highlight = true;
    } else if (lunarFest != null) {
      label = lunarFest;
      highlight = true;
    } else if (term != null) {
      label = term;
      highlight = true;
    } else if (lunarDay == 1) {
      label = '${isLeap ? "闰" : ""}${_monthNames[lunarMonth]}';
    } else {
      label = _dayNames[lunarDay];
    }

    final info = LunarDayInfo(
      year: lunarYear,
      month: lunarMonth,
      day: lunarDay,
      isLeap: isLeap,
      label: label,
      isHighlight: highlight,
    );
    if (_cache.length > 2048) _cache.clear();
    _cache[cacheKey] = info;
    return info;
  }
}
