import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:supabase/supabase.dart';
import '../core/constants.dart';
import 'auth_space_service.dart';

class RealtimeSyncService {
  RealtimeSyncService._();
  static final RealtimeSyncService instance = RealtimeSyncService._();

  SupabaseClient? _client;
  RealtimeChannel? _channel;
  String? _subscribedSpaceId;
  Timer? _debounceTimer;

  /// 开启对当前空间 items 表的实时监听
  void start({required Future<void> Function() onRemoteChange}) {
    final auth = AuthSpaceService.instance;
    final spaceId = auth.spaceId;
    final token = auth.accessToken;

    if (!auth.isLoggedIn || spaceId == null || spaceId.isEmpty) {
      stop();
      return;
    }

    // 已经订阅了同一个空间就不重复建连
    if (_channel != null && _subscribedSpaceId == spaceId) {
      if (token != null && token.isNotEmpty) {
        _client?.realtime.setAuth(token);
      }
      return;
    }

    stop();
    _subscribedSpaceId = spaceId;

    _client ??= SupabaseClient(
      AppConstants.supabaseUrl,
      AppConstants.supabaseAnonKey,
    );
    if (token != null && token.isNotEmpty) {
      _client!.realtime.setAuth(token);
    }

    _channel = _client!
        .channel('aegis_items_$spaceId')
        .onPostgresChanges(
      event: PostgresChangeEvent.all,
      schema: 'public',
      table: 'items',
      filter: PostgresChangeFilter(
        type: PostgresChangeFilterType.eq,
        column: 'space_id',
        value: spaceId,
      ),
      callback: (payload) {
        final record = payload.newRecord;
        final source = record['source']?.toString();
        final ownerId = record['owner_id']?.toString();

        // 1. 忽略心跳包
        if (source == 'heartbeat') return;

        // 2. 忽略自己发出的轻敲，避免自己触发多余拉取
        if (source == 'nudge' && ownerId == auth.userId) return;

        if (kDebugMode) {
          debugPrint('[Realtime] items changed: ${payload.eventType}, source=$source');
        }

        // 3. 收到对方的轻敲：跳过 300ms 防抖，立刻同步触发震动与弹窗
        if (source == 'nudge') {
          _debounceTimer?.cancel();
          unawaited(onRemoteChange());
          return;
        }

        // 4. 待办、日程、Tips 仍保留 300ms 防抖，避免连点重复请求
        _debounceTimer?.cancel();
        _debounceTimer = Timer(const Duration(milliseconds: 300), () {
          unawaited(onRemoteChange());
        });
      },
    )
        .subscribe((status, error) {
      if (kDebugMode) {
        debugPrint('[Realtime] status=$status error=$error');
      }
    });
  }

  /// Token 刷新后同步更新 WebSocket 鉴权
  void updateAuthToken(String? token) {
    if (token != null && token.isNotEmpty) {
      _client?.realtime.setAuth(token);
    }
  }

  /// 退出登录、切换空间或页面销毁时断开连接
  void stop() {
    _debounceTimer?.cancel();
    _debounceTimer = null;
    if (_channel != null) {
      _client?.removeChannel(_channel!);
      _channel = null;
    }
    _subscribedSpaceId = null;
  }
}