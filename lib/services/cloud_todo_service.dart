import 'dart:async';
import 'package:dio/dio.dart';
import '../core/constants.dart';
import 'auth_space_service.dart';

typedef TodoMap = Map<String, dynamic>;

class CloudTodoService {
  final AuthSpaceService _auth = AuthSpaceService.instance;

  Dio _buildDio({String? prefer}) {
    final headers = <String, dynamic>{
      "apikey": AppConstants.supabaseAnonKey,
      "Content-Type": "application/json",
      "Accept": "application/json",
    };

    final token = _auth.accessToken;
    if (token != null && token.isNotEmpty) {
      headers["Authorization"] = "Bearer $token";
    }
    if (prefer != null && prefer.isNotEmpty) {
      headers["Prefer"] = prefer;
    }

    return Dio(BaseOptions(
      baseUrl: "${AppConstants.supabaseUrl}/rest/v1/items",
      connectTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 8),
      headers: headers,
    ));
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

  Future<List<TodoMap>> fetchAll() async {
    final spaceId = _auth.spaceId;
    if (!_auth.isLoggedIn || spaceId == null || spaceId.isEmpty) {
      return <TodoMap>[];
    }

    final dio = _buildDio();
    final resp = await dio.get("", queryParameters: {
      "space_id": "eq.$spaceId",
      "select":
      "id,space_id,owner_id,title,is_done,deadline,updated_at,source,date_str,time_range,category,note",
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

  Future<void> sendNudge(String owner, {bool isLove = false}) async {
    final spaceId = _auth.spaceId;
    final userId = _auth.userId;
    if (!_auth.isLoggedIn || spaceId == null || userId == null) return;

    final signalTitle = isLove ? "__AEGIS_LOVE_NUDGE__" : "__AEGIS_NUDGE__";
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final dio = _buildDio(prefer: "return=representation");

    final patchResp = await dio.patch(
      "?space_id=eq.$spaceId&owner_id=eq.$userId&source=eq.nudge",
      data: {
        "title": signalTitle,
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
          "title": signalTitle,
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
    await dio.delete("?id=eq.$id");
  }
}