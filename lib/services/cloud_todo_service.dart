import 'package:dio/dio.dart';
import '../core/constants.dart';

class CloudTodoService {
  late final Dio _dio;

  CloudTodoService() {
    _dio = Dio(BaseOptions(
      baseUrl: "${AppConstants.supabaseUrl}/rest/v1/cloud_todos",
      connectTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 8),
      headers: {
        "apikey": AppConstants.supabaseAnonKey,
        "Authorization": "Bearer ${AppConstants.supabaseAnonKey}",
        "Content-Type": "application/json",
        "Accept": "application/json",
      },
    ));
  }

  Future< List< Map< String, dynamic > > > fetchAll() async {
    final resp = await _dio.get("", queryParameters: {
      "select": "id,owner,title,is_done,deadline,updated_at,source,date_str,time_range,category,note",
      "order": "id.asc",
    });
    return List< Map< String, dynamic > >.from(resp.data ?? []);
  }

  /// 发送双人远程心跳轻敲或隔空爱心雨信号（is_done 固定为 false，防止被误判为完成待办）
  Future<void> sendNudge(String owner, {bool isLove = false}) async {
    final signalTitle = isLove ? "__AEGIS_LOVE_NUDGE__" : "__AEGIS_NUDGE__";
    final nowTs = DateTime.now().millisecondsSinceEpoch / 1000.0;
    final patchResp = await _dio.patch(
      "?owner=eq.$owner&source=eq.nudge",
      data: {
        "title": signalTitle,
        "updated_at": nowTs,
        "is_done": false,
      },
      options: Options(headers: {"Prefer": "return=representation"}),
    );
    final updatedList = patchResp.data is List ? patchResp.data as List : const [];
    if (updatedList.isEmpty) {
      await _dio.post(
        "",
        data: {
          "owner": owner,
          "title": signalTitle,
          "is_done": false,
          "updated_at": nowTs,
          "source": "nudge",
        },
        options: Options(headers: {"Prefer": "return=minimal"}),
      );
    }
  }

  Future< Map< String, dynamic > > addTodo(String owner, String title, double? deadline) async {
    final resp = await _dio.post(
      "",
      data: {
        "owner": owner,
        "title": title,
        "is_done": false,
        "deadline": deadline,
        "updated_at": DateTime.now().millisecondsSinceEpoch / 1000.0,
      },
      options: Options(headers: {"Prefer": "return=representation"}),
    );
    final list = resp.data as List;
    return list.isNotEmpty ? Map< String, dynamic >.from(list.first) : {};
  }

  Future< Map< String, dynamic > > addSchedule({
    required String owner,
    required String title,
    required String dateStr,
    String timeRange = "全天",
    String category = "academic",
    String note = "",
    double? deadline,
  }) async {
    final resp = await _dio.post(
      "",
      data: {
        "owner": owner,
        "title": title,
        "is_done": false,
        "deadline": deadline,
        "updated_at": DateTime.now().millisecondsSinceEpoch / 1000.0,
        "source": "schedule",
        "date_str": dateStr,
        "time_range": timeRange,
        "category": category,
        "note": note,
      },
      options: Options(headers: {"Prefer": "return=representation"}),
    );
    final list = resp.data as List;
    return list.isNotEmpty ? Map< String, dynamic >.from(list.first) : {};
  }

  Future< void > updateTodo(int id, {required String title, double? deadline}) async {
    await _dio.patch(
      "?id=eq.$id",
      data: {
        "title": title,
        "deadline": deadline,
        "updated_at": DateTime.now().millisecondsSinceEpoch / 1000.0,
      },
      options: Options(headers: {"Prefer": "return=minimal"}),
    );
  }

  Future< void > toggleTodo(int id, bool isDone) async {
    await _dio.patch(
      "?id=eq.$id",
      data: {
        "is_done": isDone,
        "updated_at": DateTime.now().millisecondsSinceEpoch / 1000.0,
      },
      options: Options(headers: {"Prefer": "return=minimal"}),
    );
  }

  Future< void > deleteTodo(int id) async {
    await _dio.delete(
      "?id=eq.$id",
      options: Options(headers: {"Prefer": "return=minimal"}),
    );
  }
}