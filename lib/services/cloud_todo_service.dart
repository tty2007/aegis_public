import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import '../core/app_settings.dart';
import '../core/constants.dart';
import '../core/session_keeper.dart';
import 'auth_space_service.dart';
import 'now_playing_service.dart';
import 'weather_service.dart';

typedef TodoMap = Map<String, dynamic>;

class CloudTodoService {
  final AuthSpaceService _auth = AuthSpaceService.instance;
  Dio? _cachedDio;

  static const String _selectColumns =
      "id,space_id,owner_id,title,is_done,deadline,updated_at,source,date_str,time_range,category,note";

  Dio _buildDio({String? prefer}) {
    _cachedDio ??= Dio(BaseOptions(
      baseUrl: "${AppConstants.supabaseUrl}/rest/v1/items",
      connectTimeout: const Duration(seconds: 6),
      receiveTimeout: const Duration(seconds: 8),
      headers: {
        "apikey": AppConstants.supabaseAnonKey,
        "Content-Type": "application/json",
        "Accept": "application/json",
      },
    ))
      ..interceptors.add(InterceptorsWrapper(
        onRequest: (options, handler) {
          options.headers["apikey"] = AppConstants.supabaseAnonKey;
          final token = _auth.accessToken;
          if (token != null && token.isNotEmpty) {
            options.headers["Authorization"] = "Bearer $token";
          } else {
            options.headers.remove("Authorization");
          }
          handler.next(options);
        },
        onError: (err, handler) async {
          if (err.response?.statusCode == 401 &&
              err.requestOptions.extra["_retried401"] != true) {
            err.requestOptions.extra["_retried401"] = true;
            final refreshed = await SessionKeeper.instance
                .ensureValidSession(forceRefresh: true);
            final newToken = _auth.accessToken;
            if (refreshed && newToken != null && newToken.isNotEmpty) {
              err.requestOptions.headers["Authorization"] = "Bearer $newToken";
              try {
                final retryResp = await _cachedDio!.fetch(err.requestOptions);
                return handler.resolve(retryResp);
              } catch (_) {}
            }
          }
          handler.next(err);
        },
      ));

    if (prefer != null && prefer.isNotEmpty) {
      return Dio(_cachedDio!.options.copyWith(
        headers: {
          ..._cachedDio!.options.headers,
          "Prefer": prefer,
        },
      ))
        ..httpClientAdapter = _cachedDio!.httpClientAdapter
        ..interceptors.addAll(_cachedDio!.interceptors);
    }
    return _cachedDio!;
  }

  double _normalizeTimestamp(dynamic raw) {
    if (raw is num) return raw.toDouble();
    if (raw is String && raw.isNotEmpty) {
      final dt = DateTime.tryParse(raw);
      if (dt != null) {
        return dt.millisecondsSinceEpoch / 1000.0;
      }
    }
    return 0.0;
  }

  TodoMap _normalizeRow(TodoMap raw) {
    final row = TodoMap.from(raw);
    final myUid = _auth.userId ?? "";
    final rowOwnerId = (row["owner_id"] ?? "").toString();
    row["owner"] = (myUid.isNotEmpty && rowOwnerId == myUid) ? "tong" : "ning";
    row["updated_at"] = _normalizeTimestamp(row["updated_at"]);
    return row;
  }

  /// 全量拉取（用于首次进入或定期校对）
  Future<List<TodoMap>> fetchAll() async {
    final spaceId = _auth.spaceId;
    if (!_auth.isLoggedIn || spaceId == null || spaceId.isEmpty) {
      return <TodoMap>[];
    }

    final dio = _buildDio();
    final resp = await dio.get("", queryParameters: {
      "space_id": "eq.$spaceId",
      "source": "neq.deleted",
      "select": _selectColumns,
      "order": "id.asc",
    });

    final list = resp.data is List ? resp.data as List : const [];
    final result = <TodoMap>[];
    for (final item in list) {
      if (item is Map) {
        result.add(_normalizeRow(TodoMap.from(item)));
      }
    }
    return result;
  }

  /// 增量拉取（仅拉取上次同步时间戳之后有变动的记录）
  Future<List<TodoMap>> fetchDelta(double sinceUnixSeconds) async {
    final spaceId = _auth.spaceId;
    if (!_auth.isLoggedIn || spaceId == null || spaceId.isEmpty) {
      return <TodoMap>[];
    }

    final sinceIso = DateTime.fromMillisecondsSinceEpoch(
      (sinceUnixSeconds * 1000).round(),
      isUtc: true,
    ).toIso8601String();

    final dio = _buildDio();
    final resp = await dio.get("", queryParameters: {
      "space_id": "eq.$spaceId",
      "updated_at": "gt.$sinceIso",
      "select": _selectColumns,
      "order": "updated_at.asc",
    });

    final list = resp.data is List ? resp.data as List : const [];
    final result = <TodoMap>[];
    for (final item in list) {
      if (item is Map) {
        result.add(_normalizeRow(TodoMap.from(item)));
      }
    }
    return result;
  }

  /// 上报轻量在线心跳
  Future<void> sendHeartbeat() async {
    final spaceId = _auth.spaceId;
    final userId = _auth.userId;
    if (!_auth.isLoggedIn || spaceId == null || userId == null) return;

    final nowIso = DateTime.now().toUtc().toIso8601String();
    final dio = _buildDio(prefer: "return=representation");

    final patchResp = await dio.patch(
      "?space_id=eq.$spaceId&owner_id=eq.$userId&source=eq.heartbeat",
      data: {
        "title": "__AEGIS_HEARTBEAT__",
        "updated_at": nowIso,
        "is_done": false,
      },
    );

    final updatedList =
    patchResp.data is List ? patchResp.data as List : const [];
    if (updatedList.isEmpty) {
      await _buildDio(prefer: "return=minimal").post(
        "",
        data: {
          "space_id": spaceId,
          "owner_id": userId,
          "title": "__AEGIS_HEARTBEAT__",
          "is_done": false,
          "updated_at": nowIso,
          "source": "heartbeat",
        },
      );
    }
  }

  /// 同步自定义贴士列表至云端空间
  Future<void> syncCustomTips(List<String> tips) async {
    final spaceId = _auth.spaceId;
    final userId = _auth.userId;
    if (!_auth.isLoggedIn || spaceId == null || userId == null) return;

    final encodedList = jsonEncode(tips);
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final dio = _buildDio(prefer: "return=representation");

    final patchResp = await dio.patch(
      "?space_id=eq.$spaceId&owner_id=eq.$userId&title=eq.__AEGIS_TIP_SYNC__",
      data: {
        "note": encodedList,
        "updated_at": nowIso,
        "is_done": true,
      },
    );

    final updatedList =
    patchResp.data is List ? patchResp.data as List : const [];
    if (updatedList.isEmpty) {
      await _buildDio(prefer: "return=minimal").post(
        "",
        data: {
          "space_id": spaceId,
          "owner_id": userId,
          "source": "todo",
          "title": "__AEGIS_TIP_SYNC__",
          "note": encodedList,
          "is_done": true,
          "updated_at": nowIso,
        },
      );
    }
  }

  /// 静默同步个人状态至云端空间（清除状态时传 null）
  Future<void> syncMyStatus(UserStatus? status) async {
    final spaceId = _auth.spaceId;
    final userId = _auth.userId;
    if (!_auth.isLoggedIn || spaceId == null || userId == null) return;

    final payload = status == null ? "" : jsonEncode(status.toJson());
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final dio = _buildDio(prefer: "return=representation");

    final patchResp = await dio.patch(
      "?space_id=eq.$spaceId&owner_id=eq.$userId&title=eq.__AEGIS_STATUS_SYNC__",
      data: {
        "note": payload,
        "updated_at": nowIso,
        "is_done": true,
      },
    );

    final updatedList =
    patchResp.data is List ? patchResp.data as List : const [];
    if (updatedList.isEmpty) {
      await _buildDio(prefer: "return=minimal").post(
        "",
        data: {
          "space_id": spaceId,
          "owner_id": userId,
          "source": "todo",
          "title": "__AEGIS_STATUS_SYNC__",
          "note": payload,
          "is_done": true,
          "updated_at": nowIso,
        },
      );
    }
  }

  /// 静默同步本机脱敏天气摘要至双人空间（供搭档收件箱天气问候使用）
  Future<void> syncMyWeather(WeatherSnapshot? snap) async {
    final spaceId = _auth.spaceId;
    final userId = _auth.userId;
    if (!_auth.isLoggedIn || spaceId == null || userId == null) return;

    final payload = snap == null ? "" : jsonEncode(snap.toJson());
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final dio = _buildDio(prefer: "return=representation");

    final patchResp = await dio.patch(
      "?space_id=eq.$spaceId&owner_id=eq.$userId&title=eq.__AEGIS_WEATHER_SYNC__",
      data: {
        "note": payload,
        "updated_at": nowIso,
        "is_done": true,
      },
    );

    final updatedList =
        patchResp.data is List ? patchResp.data as List : const [];
    if (updatedList.isEmpty) {
      await _buildDio(prefer: "return=minimal").post(
        "",
        data: {
          "space_id": spaceId,
          "owner_id": userId,
          "source": "todo",
          "title": "__AEGIS_WEATHER_SYNC__",
          "note": payload,
          "is_done": true,
          "updated_at": nowIso,
        },
      );
    }
  }

  /// 静默同步本机正在播放的音乐曲目至双人空间（QQ音乐 / 网易云 / 汽水音乐）
  Future<void> syncMyTrack(NowPlayingTrack? track) async {
    final spaceId = _auth.spaceId;
    final userId = _auth.userId;
    if (!_auth.isLoggedIn || spaceId == null || userId == null) return;

    final payload = track == null ? "" : jsonEncode(track.toJson());
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final dio = _buildDio(prefer: "return=representation");

    final patchResp = await dio.patch(
      "?space_id=eq.$spaceId&owner_id=eq.$userId&title=eq.__AEGIS_MUSIC_SYNC__",
      data: {
        "note": payload,
        "updated_at": nowIso,
        "is_done": true,
      },
    );

    final updatedList =
        patchResp.data is List ? patchResp.data as List : const [];
    if (updatedList.isEmpty) {
      await _buildDio(prefer: "return=minimal").post(
        "",
        data: {
          "space_id": spaceId,
          "owner_id": userId,
          "source": "todo",
          "title": "__AEGIS_MUSIC_SYNC__",
          "note": payload,
          "is_done": true,
          "updated_at": nowIso,
        },
      );
    }
  }

  Future<void> sendNudge(
    String owner, {
    bool isLove = false,
  }) async {
    final signalTitle = isLove ? "__AEGIS_LOVE_NUDGE__" : "__AEGIS_NUDGE__";
    await _upsertNudgeSignal(title: signalTitle, note: "");
  }

  /// 发送实时天气提醒（复用 source=nudge 通道，毫秒级触达对方）
  Future<void> sendWeatherCare({
    required String careId,
    required String message,
  }) async {
    await _upsertNudgeSignal(
      title: "__AEGIS_WEATHER_CARE__",
      note: jsonEncode({"id": careId, "body": message}),
    );
  }

  /// 发送天气提醒「已收到」回执给发送方
  Future<void> sendWeatherCareAck(String careId) async {
    await _upsertNudgeSignal(
      title: "__AEGIS_WEATHER_CARE_ACK__",
      note: jsonEncode({"id": careId}),
    );
  }

  Future<void> _upsertNudgeSignal({
    required String title,
    required String note,
  }) async {
    final spaceId = _auth.spaceId;
    final userId = _auth.userId;
    if (!_auth.isLoggedIn || spaceId == null || userId == null) return;

    final nowIso = DateTime.now().toUtc().toIso8601String();
    final dio = _buildDio(prefer: "return=representation");

    final patchResp = await dio.patch(
      "?space_id=eq.$spaceId&owner_id=eq.$userId&source=eq.nudge",
      data: {
        "title": title,
        "note": note,
        "updated_at": nowIso,
        "is_done": false,
      },
    );

    final updatedList =
        patchResp.data is List ? patchResp.data as List : const [];
    if (updatedList.isEmpty) {
      await _buildDio(prefer: "return=minimal").post(
        "",
        data: {
          "space_id": spaceId,
          "owner_id": userId,
          "title": title,
          "note": note,
          "is_done": false,
          "updated_at": nowIso,
          "source": "nudge",
        },
      );
    }
  }

  Future<TodoMap> addTodo(
      String owner,
      String title,
      double? deadline,
      ) async {
    final spaceId = _auth.spaceId;
    final userId = _auth.userId;
    if (!_auth.isLoggedIn || spaceId == null || userId == null) {
      throw StateError("尚未登录或未初始化空间");
    }

    final dio = _buildDio(prefer: "return=representation");
    final resp = await dio.post(
      "",
      data: {
        "space_id": spaceId,
        "owner_id": userId,
        "source": "todo",
        "title": title,
        "is_done": false,
        "deadline": deadline,
        "updated_at": DateTime.now().toUtc().toIso8601String(),
      },
    );

    final list = resp.data is List ? resp.data as List : const [];
    if (list.isNotEmpty && list.first is Map) {
      return _normalizeRow(TodoMap.from(list.first as Map));
    }
    return <String, dynamic>{};
  }

  Future<TodoMap> addSchedule({
    required String owner,
    required String title,
    required String dateStr,
    String timeRange = "全天",
    String category = "academic",
    String note = "",
    double? deadline,
  }) async {
    final spaceId = _auth.spaceId;
    final userId = _auth.userId;
    if (!_auth.isLoggedIn || spaceId == null || userId == null) {
      throw StateError("尚未登录或未初始化空间");
    }

    final dio = _buildDio(prefer: "return=representation");
    final resp = await dio.post(
      "",
      data: {
        "space_id": spaceId,
        "owner_id": userId,
        "title": title,
        "is_done": false,
        "deadline": deadline,
        "updated_at": DateTime.now().toUtc().toIso8601String(),
        "source": "schedule",
        "date_str": dateStr,
        "time_range": timeRange,
        "category": category,
        "note": note,
      },
    );

    final list = resp.data is List ? resp.data as List : const [];
    if (list.isNotEmpty && list.first is Map) {
      return _normalizeRow(TodoMap.from(list.first as Map));
    }
    return <String, dynamic>{};
  }

  Future<void> updateSchedule(
      int id, {
        required String title,
        required String dateStr,
        String timeRange = "全天",
        String category = "academic",
        String note = "",
      }) async {
    final dio = _buildDio(prefer: "return=minimal");
    await dio.patch(
      "?id=eq.$id",
      data: {
        "title": title,
        "date_str": dateStr,
        "time_range": timeRange,
        "category": category,
        "note": note,
        "updated_at": DateTime.now().toUtc().toIso8601String(),
      },
    );
  }

  Future<void> updateTodo(
      int id, {
        required String title,
        double? deadline,
      }) async {
    final dio = _buildDio(prefer: "return=minimal");
    await dio.patch(
      "?id=eq.$id",
      data: {
        "title": title,
        "deadline": deadline,
        "updated_at": DateTime.now().toUtc().toIso8601String(),
      },
    );
  }

  Future<void> toggleTodo(int id, bool isDone) async {
    final dio = _buildDio(prefer: "return=minimal");
    await dio.patch(
      "?id=eq.$id",
      data: {
        "is_done": isDone,
        "updated_at": DateTime.now().toUtc().toIso8601String(),
      },
    );
  }

  Future<void> deleteTodo(int id) async {
    final dio = _buildDio(prefer: "return=minimal");
    await dio.patch(
      "?id=eq.$id",
      data: {
        "source": "deleted",
        "updated_at": DateTime.now().toUtc().toIso8601String(),
      },
    );
  }
}