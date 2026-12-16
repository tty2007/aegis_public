import 'dart:async';
import 'dart:convert';
import 'package:flutter/widgets.dart';
import '../services/auth_space_service.dart';

class SessionKeeper with WidgetsBindingObserver {
  static final SessionKeeper instance = SessionKeeper._();
  SessionKeeper._();

  Timer? _periodicTimer;
  Future<bool>? _inflightRefresh;

  void init() {
    WidgetsBinding.instance.removeObserver(this);
    WidgetsBinding.instance.addObserver(this);

    _periodicTimer?.cancel();
    _periodicTimer = Timer.periodic(
      const Duration(minutes: 20),
          (_) => ensureValidSession(),
    );
  }

  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _periodicTimer?.cancel();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ensureValidSession();
    }
  }

  /// 解析 JWT payload 中的 exp，判断当前 accessToken 是否已过期或将在 10 分钟内过期
  bool _isTokenExpiringSoon(String? jwt) {
    if (jwt == null || jwt.isEmpty) return true;
    try {
      final parts = jwt.split('.');
      if (parts.length != 3) return false;
      final normalized = base64Url.normalize(parts[1]);
      final payload = jsonDecode(utf8.decode(base64Url.decode(normalized)));
      if (payload is Map && payload['exp'] is num) {
        final expSeconds = (payload['exp'] as num).toInt();
        final expTime = DateTime.fromMillisecondsSinceEpoch(expSeconds * 1000);
        return expTime.difference(DateTime.now()).inMinutes < 10;
      }
    } catch (_) {}
    return false;
  }

  /// 确保当前 Session 有效；并发调用自动合并为同一次刷新，弱网最多重试 3 次
  Future<bool> ensureValidSession({bool forceRefresh = false}) {
    final auth = AuthSpaceService.instance;
    if (!auth.isLoggedIn) return Future.value(false);

    if (!forceRefresh && !_isTokenExpiringSoon(auth.accessToken)) {
      return Future.value(true);
    }

    if (_inflightRefresh != null) {
      return _inflightRefresh!;
    }

    final future = _doRefreshWithRetry().whenComplete(() {
      _inflightRefresh = null;
    });
    _inflightRefresh = future;
    return future;
  }

  Future<bool> _doRefreshWithRetry() async {
    final auth = AuthSpaceService.instance;
    for (int attempt = 1; attempt <= 3; attempt++) {
      final ok = await auth.tryRefreshSession(syncAfterRefresh: false);
      if (ok) return true;
      if (!auth.isLoggedIn) return false; // 已被明确判定为彻底失效并登出
      if (attempt < 3) {
        await Future.delayed(Duration(seconds: attempt * 2));
      }
    }
    return auth.isLoggedIn;
  }
}