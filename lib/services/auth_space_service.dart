import 'dart:async';
import 'dart:math';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/constants.dart';
import '../core/session_keeper.dart';

class AuthSpaceService extends ChangeNotifier {
  static final AuthSpaceService instance = AuthSpaceService._();
  AuthSpaceService._();

  late SharedPreferences _prefs;

  String? accessToken;
  String? refreshToken;
  String? userId;
  String? userEmail;
  String? nickname;

  /// 是否为微信快捷登录账号（隐藏内部合成邮箱 wx_...@wechat.aegis.local）
  bool get isWeChatUser =>
      (userEmail ?? "").trim().toLowerCase().endsWith("@wechat.aegis.local");

  /// 当前邮箱账号是否已绑定微信
  bool get isWeChatBound => _prefs.getBool("auth_wechat_bound") ?? false;

  /// 已绑定的微信昵称（若有）
  String get weChatNickname =>
      (_prefs.getString("auth_wechat_nickname") ?? "").trim();

  /// 对外展示的账号标识
  String get accountDisplayLabel =>
      isWeChatUser ? "微信账号" : (userEmail ?? "未绑定");
  String? spaceId;
  String? inviteCode;
  String relationType = "study";

  String? partnerId;
  String? rawPartnerNickname;
  String? partnerRemark;
  String? lastIgnoredClipCode;

  Dio? _cachedAuthDio;
  Dio? _cachedRestDio;
  int _relationUpdateSeq = 0;
  DateTime? _lastRelationMutatedAt;
  Future<bool>? _refreshLock;

  /// 仅限专属双人账号开启隐藏爱心雨彩蛋
  bool get isLoveEasterEggAllowed {
    if (!hasPartner) return false;
    const exclusiveEmails = <String>{
      "2543930683@qq.com",
      // TODO: 在下方填入你爱人的注册邮箱（建议全小写）
    };
    final email = (userEmail ?? "").trim().toLowerCase();
    return email.isNotEmpty && exclusiveEmails.contains(email);
  }

  /// 全局展示给本人的搭档称呼：优先使用专属备注，其次使用对方设置的云端昵称
  String? get partnerNickname {
    if (rawPartnerNickname == null || rawPartnerNickname!.isEmpty) return null;
    final r = (partnerRemark ?? "").trim();
    return r.isNotEmpty ? r : rawPartnerNickname;
  }

  bool get isLoggedIn =>
      accessToken != null && accessToken!.isNotEmpty && userId != null;

  bool get hasPartner =>
      rawPartnerNickname != null && rawPartnerNickname!.isNotEmpty;

  Dio _authDio() {
    _cachedAuthDio ??= Dio(BaseOptions(
      baseUrl: "${AppConstants.supabaseUrl}/auth/v1",
      connectTimeout: const Duration(seconds: 6),
      receiveTimeout: const Duration(seconds: 8),
      headers: {
        "apikey": AppConstants.supabaseAnonKey,
        "Content-Type": "application/json",
      },
    ));
    return _cachedAuthDio!;
  }

  /// 全局复用单例 Dio 与底层连接池，动态注入最新 Token，遇到 401 自动刷新并重放请求
  Dio _restDio({String? prefer}) {
    _cachedRestDio ??= Dio(BaseOptions(
      baseUrl: "${AppConstants.supabaseUrl}/rest/v1",
      connectTimeout: const Duration(seconds: 6),
      receiveTimeout: const Duration(seconds: 8),
      headers: {
        "apikey": AppConstants.supabaseAnonKey,
        "Content-Type": "application/json",
      },
    ))
      ..interceptors.add(InterceptorsWrapper(
        onRequest: (options, handler) {
          options.headers["apikey"] = AppConstants.supabaseAnonKey;
          if (accessToken != null && accessToken!.isNotEmpty) {
            options.headers["Authorization"] = "Bearer $accessToken";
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
            if (refreshed && accessToken != null && accessToken!.isNotEmpty) {
              err.requestOptions.headers["Authorization"] =
              "Bearer $accessToken";
              try {
                final retryResp =
                await _cachedRestDio!.fetch(err.requestOptions);
                return handler.resolve(retryResp);
              } catch (_) {}
            }
          }
          handler.next(err);
        },
      ));

    if (prefer != null && prefer.isNotEmpty) {
      return Dio(_cachedRestDio!.options.copyWith(
        headers: {
          ..._cachedRestDio!.options.headers,
          "Prefer": prefer,
        },
      ))
        ..httpClientAdapter = _cachedRestDio!.httpClientAdapter
        ..interceptors.addAll(_cachedRestDio!.interceptors);
    }
    return _cachedRestDio!;
  }

  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    accessToken = _prefs.getString("auth_access_token");
    refreshToken = _prefs.getString("auth_refresh_token");
    userId = _prefs.getString("auth_user_id");
    userEmail = _prefs.getString("auth_user_email");
    nickname = _prefs.getString("auth_nickname");
    spaceId = _prefs.getString("auth_space_id");
    inviteCode = _prefs.getString("auth_invite_code");
    relationType = _prefs.getString("auth_space_relation") ?? "study";
    partnerId = _prefs.getString("auth_partner_id");
    rawPartnerNickname = _prefs.getString("auth_partner_nickname");
    partnerRemark = _prefs.getString("auth_partner_remark");
    lastIgnoredClipCode = _prefs.getString("auth_last_ignored_clip");

    // 立即通知界面使用本地缓存进入主页，后台交由 SessionKeeper 统一按需刷新
    notifyListeners();
    if (refreshToken != null && refreshToken!.isNotEmpty) {
      Future.microtask(() => SessionKeeper.instance.ensureValidSession());
    }
  }

  /// 带并发合并锁的静默刷新：仅当服务端明确返回 refresh_token 失效时才登出，弱网超时保留现状
  Future<bool> tryRefreshSession({bool syncAfterRefresh = true}) {
    if (_refreshLock != null) return _refreshLock!;
    final future = _executeRefreshSession(syncAfterRefresh: syncAfterRefresh)
        .whenComplete(() => _refreshLock = null);
    _refreshLock = future;
    return future;
  }

  Future<bool> _executeRefreshSession({bool syncAfterRefresh = true}) async {
    if (refreshToken == null || refreshToken!.isEmpty) return false;
    try {
      final resp = await _authDio().post(
        "/token",
        queryParameters: {"grant_type": "refresh_token"},
        data: {"refresh_token": refreshToken},
      );
      await _saveSessionFromJson(resp.data);
      if (syncAfterRefresh) {
        await syncProfileAndSpace();
      }
      return true;
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      // 只有服务端明确拒绝 refresh_token（400/401）时才判定登录彻底过期
      if (status == 400 || status == 401) {
        await signOut();
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  /// 邮箱注册（强制要求填写昵称，绝不使用邮箱作为展示名称）
  Future<void> signUp({
    required String email,
    required String password,
    required String displayName,
  }) async {
    final cleanName = displayName.trim();
    if (cleanName.isEmpty) {
      throw "请输入你的专属昵称";
    }
    try {
      final resp = await _authDio().post(
        "/signup",
        data: {
          "email": email.trim(),
          "password": password,
          "data": {"nickname": cleanName},
        },
      );
      final data = resp.data as Map<String, dynamic>;
      if (data["access_token"] == null) {
        throw "注册成功，请前往邮箱点击验证链接后再登录";
      }
      await _saveSessionFromJson(data);
      await _ensureProfileAndPersonalSpace(cleanName);
      notifyListeners();
    } on DioException catch (e) {
      throw _parseAuthError(e);
    }
  }

  /// 邮箱登录
  Future<void> signIn({
    required String email,
    required String password,
  }) async {
    try {
      final resp = await _authDio().post(
        "/token",
        queryParameters: {"grant_type": "password"},
        data: {
          "email": email.trim(),
          "password": password,
        },
      );
      await _saveSessionFromJson(resp.data);
      await syncProfileAndSpace();
      notifyListeners();
    } on DioException catch (e) {
      throw _parseAuthError(e);
    }
  }

  /// 微信一键登录（将临时 code 交由 Supabase Edge Function `wechat-auth` 服务端验签并签发 Session）
  Future<bool> signInWithWeChatCode(String code) async {
    final cleanCode = code.trim();
    if (cleanCode.isEmpty) {
      throw "未获取到微信授权码";
    }
    try {
      final dio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 8),
          receiveTimeout: const Duration(seconds: 15),
          headers: {
            "Content-Type": "application/json",
          },
        ),
      );
      final sw = Stopwatch()..start();
      // 优先走腾讯云北京节点（直连微信仅 30~80ms），失败时自动回退 Supabase Edge Function
      Response<Map<String, dynamic>> resp;
      try {
        resp = await dio.post<Map<String, dynamic>>(
          "https://1315474414-bjoh3yc8ri.ap-beijing.tencentscf.com",
          data: {"code": cleanCode},
        );
        debugPrint("[WeChatLogin] SCF ok in ${sw.elapsedMilliseconds}ms");
      } catch (e) {
        debugPrint(
          "[WeChatLogin] SCF failed in ${sw.elapsedMilliseconds}ms: $e -> fallback Supabase",
        );
        final fbSw = Stopwatch()..start();
        resp = await dio.post<Map<String, dynamic>>(
          "${AppConstants.supabaseUrl}/functions/v1/wechat-auth",
          data: {"code": cleanCode},
          options: Options(
            headers: {
              "apikey": AppConstants.supabaseAnonKey,
              "Authorization": "Bearer ${AppConstants.supabaseAnonKey}",
            },
          ),
        );
        debugPrint(
          "[WeChatLogin] Supabase fallback ok in ${fbSw.elapsedMilliseconds}ms",
        );
      }
      final data = resp.data;
      if (data == null || data["ok"] != true || data["session"] is! Map) {
        final err = data?["errmsg"] ?? data?["error"] ?? "微信登录失败";
        throw err.toString();
      }
      final session = Map<String, dynamic>.from(data["session"] as Map);
      final isNewUser = data["is_new_user"] == true;
      final wxNick = (data["nickname"] ?? "微信用户").toString().trim();

      final userMap = session["user"];
      if (userMap is Map && userMap["user_metadata"] is Map) {
        final meta = userMap["user_metadata"] as Map;
        await _prefs.setBool("auth_wechat_bound", meta["wechat_bound"] == true);
        final boundNick = (meta["wechat_nickname"] ?? "").toString().trim();
        if (boundNick.isNotEmpty) {
          await _prefs.setString("auth_wechat_nickname", boundNick);
        }
      }

      final syncSw = Stopwatch()..start();
      await _saveSessionFromJson(session);
      if (isNewUser) {
        await _ensureProfileAndPersonalSpace(
          wxNick.isNotEmpty ? wxNick : "微信用户",
        );
      } else {
        // 先用已知昵称立刻进入主页，个人档案与空间信息改为后台静默同步（直接省掉 ~2.1s 阻塞等待）
        if ((nickname ?? "").trim().isEmpty && wxNick.isNotEmpty) {
          nickname = wxNick;
        }
        unawaited(
          syncProfileAndSpace().then((_) async {
            final curNick = (nickname ?? "").trim();
            if ((curNick.isEmpty || curNick == "微信用户") &&
                wxNick.isNotEmpty &&
                wxNick != "微信用户") {
              await updateNickname(wxNick);
            }
          }).catchError((_) {}),
        );
      }
      debugPrint(
        "[WeChatLogin] profileSync=${syncSw.elapsedMilliseconds}ms total=${sw.elapsedMilliseconds}ms",
      );
      notifyListeners();
      return isNewUser;
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      final body = e.response?.data;
      if (body is Map) {
        final err = (body["errmsg"] ??
                body["error"] ??
                body["message"] ??
                body["msg"])
            ?.toString();
        final detail = body["detail"]?.toString();
        if (err != null && err.isNotEmpty) {
          throw "[$status] $err${detail != null && detail.isNotEmpty ? ' ($detail)' : ''}";
        }
      }
      if (status != null) {
        throw "[$status] ${body?.toString() ?? e.message ?? '微信登录失败'}";
      }
      throw "网络异常(${e.type.name}): ${e.message ?? '无法连接服务器'}";
    }
  }

  /// 将微信 openid 绑定到当前已登录的邮箱账号（后续微信登录将直接进入此账号）
  Future<void> bindWeChatCode(String code) async {
    final cleanCode = code.trim();
    if (cleanCode.isEmpty) throw "未获取到微信授权码";
    if (accessToken == null || accessToken!.isEmpty) throw "请先登录邮箱账号";

    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 8),
        receiveTimeout: const Duration(seconds: 15),
        headers: {
          "Content-Type": "application/json",
          "Authorization": "Bearer $accessToken",
        },
      ),
    );
    Response<Map<String, dynamic>> resp;
    try {
      resp = await dio.post<Map<String, dynamic>>(
        "https://1315474414-bjoh3yc8ri.ap-beijing.tencentscf.com",
        data: {"action": "bind", "code": cleanCode},
      );
    } catch (_) {
      resp = await dio.post<Map<String, dynamic>>(
        "${AppConstants.supabaseUrl}/functions/v1/wechat-auth",
        data: {"action": "bind", "code": cleanCode},
        options: Options(headers: {"apikey": AppConstants.supabaseAnonKey}),
      );
    }
    final data = resp.data;
    if (data == null || data["ok"] != true) {
      throw (data?["errmsg"] ?? data?["error"] ?? "绑定微信失败").toString();
    }
    await _prefs.setBool("auth_wechat_bound", true);
    final boundNick = (data["nickname"] ?? "").toString().trim();
    if (boundNick.isNotEmpty) {
      await _prefs.setString("auth_wechat_nickname", boundNick);
    }
    notifyListeners();
  }

  /// 解除当前邮箱账号的微信绑定
  Future<void> unbindWeChat() async {
    if (accessToken == null || accessToken!.isEmpty) return;
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 8),
        receiveTimeout: const Duration(seconds: 15),
        headers: {
          "Content-Type": "application/json",
          "Authorization": "Bearer $accessToken",
        },
      ),
    );
    try {
      await dio.post<Map<String, dynamic>>(
        "https://1315474414-bjoh3yc8ri.ap-beijing.tencentscf.com",
        data: {"action": "unbind"},
      );
    } catch (_) {
      await dio.post<Map<String, dynamic>>(
        "${AppConstants.supabaseUrl}/functions/v1/wechat-auth",
        data: {"action": "unbind"},
        options: Options(headers: {"apikey": AppConstants.supabaseAnonKey}),
      );
    }
    await _prefs.setBool("auth_wechat_bound", false);
    await _prefs.remove("auth_wechat_nickname");
    notifyListeners();
  }

  /// 发送忘记密码找回邮件
  Future<void> sendPasswordResetEmail(String email) async {
    final cleanEmail = email.trim();
    if (cleanEmail.isEmpty || !cleanEmail.contains("@")) {
      throw "请输入有效的注册邮箱地址";
    }
    try {
      await _authDio().post(
        "/recover",
        data: {"email": cleanEmail},
      );
    } on DioException catch (e) {
      throw _parseAuthError(e);
    }
  }

  Future<void> _saveSessionFromJson(Map<String, dynamic> data) async {
    accessToken = data["access_token"] as String?;
    refreshToken = data["refresh_token"] as String?;
    final user = data["user"] as Map<String, dynamic>?;
    if (user != null) {
      userId = user["id"] as String?;
      userEmail = user["email"] as String?;
    }
    if (accessToken != null) {
      await _prefs.setString("auth_access_token", accessToken!);
    }
    if (refreshToken != null) {
      await _prefs.setString("auth_refresh_token", refreshToken!);
    }
    if (userId != null) await _prefs.setString("auth_user_id", userId!);
    if (userEmail != null) await _prefs.setString("auth_user_email", userEmail!);
  }

  /// 首次注册时自动创建个人档案与独立空间（带 8 位邀请码及 24 小时有效期）
  Future<void> _ensureProfileAndPersonalSpace(String displayName) async {
    final code = _generateSecureInviteCode();
    final expiresAt = DateTime.now()
        .toUtc()
        .add(const Duration(hours: 24))
        .toIso8601String();

    final spaceResp =
    await _restDio(prefer: "return=representation").post("/spaces", data: {
      "invite_code": code,
      "invite_expires_at": expiresAt,
      "created_by": userId,
    });
    final spaceRow = (spaceResp.data as List).first as Map<String, dynamic>;
    final newSpaceId = spaceRow["id"].toString();

    final finalName =
    displayName.trim().isNotEmpty ? displayName.trim() : "Aegis成员";

    await _restDio(prefer: "return=minimal").post("/profiles", data: {
      "id": userId,
      "nickname": finalName,
      "space_id": newSpaceId,
    });

    nickname = finalName;
    spaceId = newSpaceId;
    inviteCode = code;
    relationType = "study";
    partnerId = null;
    rawPartnerNickname = null;
    partnerRemark = null;
    await _prefs.remove("auth_partner_remark");
    await _persistSpaceCache();
  }

  /// 将当前用户名下所有待办与日程（含因切换空间滞留在旧空间的条目）归集到指定空间
  Future<void> _migrateMyItemsToSpace(String targetSpaceId) async {
    if (userId == null || userId!.isEmpty || targetSpaceId.isEmpty) return;
    await _restDio(prefer: "return=minimal").patch(
      "/items",
      queryParameters: {
        "owner_id": "eq.$userId",
        "space_id": "neq.$targetSpaceId",
        "source": "neq.nudge",
      },
      data: {"space_id": targetSpaceId},
    );
  }

  /// 拉取当前用户的档案、空间邀请码、空间关系以及同空间搭档昵称（并发查询 + 后台静默归集）
  Future<void> syncProfileAndSpace() async {
    if (!isLoggedIn) return;

    Future<void> runSync() async {
      final dio = _restDio();
      final profResp = await dio.get(
        "/profiles",
        queryParameters: {"id": "eq.$userId", "select": "id,nickname,space_id"},
      );
      final profList = profResp.data as List;
      if (profList.isEmpty) {
        await _ensureProfileAndPersonalSpace(nickname ?? "Aegis成员");
        return;
      }

      final me = profList.first as Map<String, dynamic>;
      final rawMyName = (me["nickname"] ?? "").toString().trim();
      nickname = rawMyName.isNotEmpty ? rawMyName : "Aegis成员";
      spaceId = me["space_id"]?.toString();

      if (spaceId != null && spaceId!.isNotEmpty) {
        // 后台静默归集遗留待办与日程，不阻塞登录与首屏跳转
        unawaited(_migrateMyItemsToSpace(spaceId!).catchError((_) {}));

        // 并发查询空间邀请码、过期时间、关系类型与同空间成员
        final results = await Future.wait([
          dio.get(
            "/spaces",
            queryParameters: {
              "id": "eq.$spaceId",
              "select": "id,invite_code,invite_expires_at,relation_type",
            },
          ),
          dio.get(
            "/profiles",
            queryParameters: {
              "space_id": "eq.$spaceId",
              "select": "id,nickname",
            },
          ),
        ]);

        String? expiresAtRaw;
        final spList = results[0].data as List;
        if (spList.isNotEmpty) {
          final spRow = spList.first as Map;
          inviteCode = spRow["invite_code"]?.toString();
          expiresAtRaw = spRow["invite_expires_at"]?.toString();
          final isRecentlyMutated = _lastRelationMutatedAt != null &&
              DateTime.now().difference(_lastRelationMutatedAt!).inSeconds < 4;
          if (!isRecentlyMutated) {
            final rel = (spRow["relation_type"] ?? "study").toString().trim();
            relationType = rel.isNotEmpty ? rel : "study";
          }
        }

        String? foundPartnerId;
        String? foundPartnerName;
        for (final m in (results[1].data as List)) {
          if (m["id"].toString() != userId) {
            foundPartnerId = m["id"].toString();
            final pName = (m["nickname"] ?? "").toString().trim();
            foundPartnerName = pName.isNotEmpty ? pName : "搭档";
            break;
          }
        }

        if (foundPartnerId != partnerId) {
          partnerRemark = null;
          await _prefs.remove("auth_partner_remark");
        }
        partnerId = foundPartnerId;
        rawPartnerNickname = foundPartnerName;

        // 若当前是单人空间，且邀请码为空、无过期时间或已过期，自动换新并顺延 24 小时
        if (partnerId == null) {
          final codeMissing = inviteCode == null || inviteCode!.trim().isEmpty;
          final expiresAt = expiresAtRaw != null && expiresAtRaw.isNotEmpty
              ? DateTime.tryParse(expiresAtRaw)?.toUtc()
              : null;
          final isExpired =
              expiresAt == null || !expiresAt.isAfter(DateTime.now().toUtc());

          if (codeMissing || isExpired) {
            final newCode = _generateSecureInviteCode();
            final newExpiresAt = DateTime.now()
                .toUtc()
                .add(const Duration(hours: 24))
                .toIso8601String();
            try {
              await _restDio(prefer: "return=minimal").patch(
                "/spaces",
                queryParameters: {"id": "eq.$spaceId"},
                data: {
                  "invite_code": newCode,
                  "invite_expires_at": newExpiresAt,
                },
              );
              inviteCode = newCode;
            } catch (_) {}
          }
        }
      }

      await _persistSpaceCache();
      notifyListeners();
    }

    try {
      await runSync();
    } catch (_) {}
  }

  /// 切换当前二人空间的关系类型（抗连点竞态 + 轮询保护）
  Future<void> updateSpaceRelationType(String newType) async {
    if (!isLoggedIn || spaceId == null || spaceId!.isEmpty) return;
    if (relationType == newType) return;

    final prev = relationType;
    final seq = ++_relationUpdateSeq;
    _lastRelationMutatedAt = DateTime.now();

    relationType = newType;
    notifyListeners();
    unawaited(_prefs.setString("auth_space_relation", newType));

    try {
      await _restDio(prefer: "return=minimal").patch(
        "/spaces",
        queryParameters: {"id": "eq.$spaceId"},
        data: {"relation_type": newType},
      );
      if (seq == _relationUpdateSeq) {
        _lastRelationMutatedAt = DateTime.now();
      }
    } on DioException catch (e) {
      if (seq == _relationUpdateSeq) {
        relationType = prev;
        await _prefs.setString("auth_space_relation", prev);
        notifyListeners();
        throw _parseSpaceOpError(e);
      }
    }
  }

  /// 通过服务端防爆破 RPC 校验邀请码并加入对方空间
  Future<void> joinSpaceByCode(String rawCode) async {
    final code = rawCode.trim().toUpperCase();
    if (code.length != 8) throw "请输入完整的 8 位邀请码";
    if (code == inviteCode) throw "你已经在这个空间里啦";

    try {
      final resp = await _restDio().post(
        "/rpc/join_space_by_invite_code",
        data: {"p_code": code},
      );

      final data = resp.data is Map ? resp.data as Map : const {};
      if (data["ok"] != true) {
        final msg = (data["message"] ?? "邀请码无效或已过期，请核对后重试").toString();
        throw msg;
      }

      final targetSpaceId = data["space_id"]?.toString();
      final targetRelation =
      (data["relation_type"] ?? "study").toString().trim();
      final foundPartnerId = data["partner_id"]?.toString();
      final foundPartnerName =
      (data["partner_nickname"] ?? "搭档").toString().trim();

      if (foundPartnerId != partnerId) {
        partnerRemark = null;
        await _prefs.remove("auth_partner_remark");
      }
      spaceId = targetSpaceId;
      inviteCode = null; // 已用完即焚
      relationType = targetRelation.isNotEmpty ? targetRelation : "study";
      partnerId = foundPartnerId;
      rawPartnerNickname =
      foundPartnerName.isNotEmpty ? foundPartnerName : "搭档";
      await _persistSpaceCache();
      notifyListeners();
    } on DioException catch (e) {
      throw _parseSpaceOpError(e);
    }
  }

  /// 任意一方自主退出二人空间（为当前用户创建新个人空间，并将名下待办日程完整迁出）
  Future<void> leaveDualSpace() async {
    if (!isLoggedIn || !hasPartner) return;

    try {
      final newCode = _generateSecureInviteCode();
      final expiresAt = DateTime.now()
          .toUtc()
          .add(const Duration(hours: 24))
          .toIso8601String();

      // 1. 创建新的独立个人空间
      final spaceResp = await _restDio(prefer: "return=representation")
          .post("/spaces", data: {
        "invite_code": newCode,
        "invite_expires_at": expiresAt,
        "created_by": userId,
      });
      final spaceList =
      spaceResp.data is List ? spaceResp.data as List : const [];
      if (spaceList.isEmpty) {
        throw "创建独立空间失败，请检查 spaces 表写入权限";
      }
      final newSpaceId = (spaceList.first as Map)["id"].toString();

      // 2. 更新档案空间归属
      await _restDio(prefer: "return=minimal").patch(
        "/profiles",
        queryParameters: {"id": "eq.$userId"},
        data: {"space_id": newSpaceId},
      );

      // 3. 迁出本人待办与日程
      await _migrateMyItemsToSpace(newSpaceId);

      spaceId = newSpaceId;
      inviteCode = newCode;
      relationType = "study";
      partnerId = null;
      rawPartnerNickname = null;
      partnerRemark = null;
      await _prefs.remove("auth_partner_remark");
      await _persistSpaceCache();
      notifyListeners();
    } on DioException catch (e) {
      throw _parseSpaceOpError(e);
    }
  }

  String _parseSpaceOpError(DioException e) {
    final code = e.response?.statusCode;
    final data = e.response?.data;
    String detail = "";
    if (data is Map) {
      detail = (data["message"] ?? data["details"] ?? data["hint"] ?? "")
          .toString();
    } else if (data != null) {
      detail = data.toString();
    }
    if (code == 401) return "登录状态已过期，请重新登录后再试";
    if (code == 403) {
      return "云端权限受限（403）${detail.isNotEmpty ? '：$detail' : '，请检查 Supabase 表 RLS 策略'}";
    }
    if (detail.isNotEmpty) return "操作失败（HTTP $code）：$detail";
    return _parseAuthError(e);
  }

  /// 更新当前用户的云端昵称（若档案行不存在则自动补建，并带 Token 自动续期）
  Future<void> updateNickname(String newNickname) async {
    final clean = newNickname.trim();
    if (clean.isEmpty || userId == null) return;

    Response resp;
    try {
      resp = await _restDio().post(
        "/profiles",
        queryParameters: {"on_conflict": "id"},
        options: Options(headers: {
          "Prefer": "resolution=merge-duplicates,return=representation",
        }),
        data: {
          "id": userId,
          "nickname": clean,
          if (spaceId != null && spaceId!.isNotEmpty) "space_id": spaceId,
        },
      );
    } on DioException catch (e) {
      throw _parseAuthError(e);
    }

    final rows = resp.data is List ? resp.data as List : const [];
    if (rows.isEmpty) {
      throw "云端未返回数据，请检查 profiles 表权限";
    }

    nickname = clean;
    await _persistSpaceCache();
    notifyListeners();
  }

  /// 设置或清除我给搭档的本地专属备注（仅保存在本机，不影响对方）
  Future<void> setPartnerRemark(String remark) async {
    final clean = remark.trim();
    partnerRemark = clean.isEmpty ? null : clean;
    if (partnerRemark != null) {
      await _prefs.setString("auth_partner_remark", partnerRemark!);
    } else {
      await _prefs.remove("auth_partner_remark");
    }
    notifyListeners();
  }

  /// 生成用于微信/QQ发送的配对口令（仅含昵称与邀请码，不含邮箱）
  String buildSharePassphrase() {
    final code = inviteCode ?? "--------";
    final name = (nickname ?? "").trim().isNotEmpty ? nickname!.trim() : "我";
    return "我正在用 Aegis 记录日常与待办，复制整段话并打开 App，即可与「$name」绑定双人空间：#$code#";
  }

  /// 从剪贴板文本中提取 #XXXXXXXX# 格式的 8 位邀请码
  String? extractCodeFromClipboard(String? clipText) {
    if (clipText == null || clipText.isEmpty) return null;
    final match =
    RegExp(r'#([A-Z0-9]{8})#').firstMatch(clipText.toUpperCase());
    if (match == null) return null;
    final code = match.group(1)!;
    if (code == inviteCode || code == lastIgnoredClipCode) return null;
    return code;
  }

  Future<void> ignoreClipboardCode(String code) async {
    lastIgnoredClipCode = code;
    await _prefs.setString("auth_last_ignored_clip", code);
  }

  /// 永久注销当前账号（清空云端个人数据、注销认证凭证并擦除本地缓存）
  Future<void> deleteAccountPermanently() async {
    if (!isLoggedIn || userId == null) return;
    final uid = userId!;

    try {
      final dio = _restDio(prefer: "return=minimal");
      // 1. 删除本人名下的待办、日程与信号记录
      await dio.delete(
        "/items",
        queryParameters: {"owner_id": "eq.$uid"},
      );
      // 2. 删除个人档案（自动解除双人空间绑定）
      await dio.delete(
        "/profiles",
        queryParameters: {"id": "eq.$uid"},
      );
      // 3. 调用 Supabase RPC 彻底删除 auth.users 登录账号
      await dio.post("/rpc/delete_own_account");
    } on DioException catch (e) {
      throw _parseAuthError(e);
    }

    // 4. 清理本机所有用户缓存与个性化数据
    for (final k in [
      "aegis_cached_todos_$uid",
      "aegis_todo_custom_order_$uid",
      "aegis_last_partner_nudge_ts_$uid",
      "aegis_bg_pending_nudges_$uid",
      "auth_last_ignored_clip",
    ]) {
      await _prefs.remove(k);
    }

    await signOut();
  }

  Future<void> signOut() async {
    accessToken = null;
    refreshToken = null;
    userId = null;
    userEmail = null;
    nickname = null;
    spaceId = null;
    inviteCode = null;
    relationType = "study";
    partnerId = null;
    rawPartnerNickname = null;
    partnerRemark = null;
    for (final k in [
      "auth_access_token",
      "auth_refresh_token",
      "auth_user_id",
      "auth_user_email",
      "auth_nickname",
      "auth_space_id",
      "auth_invite_code",
      "auth_space_relation",
      "auth_partner_id",
      "auth_partner_nickname",
      "auth_partner_remark",
    ]) {
      await _prefs.remove(k);
    }
    notifyListeners();
  }

  Future<void> _persistSpaceCache() async {
    if (nickname != null) await _prefs.setString("auth_nickname", nickname!);
    if (spaceId != null) await _prefs.setString("auth_space_id", spaceId!);
    if (inviteCode != null) {
      await _prefs.setString("auth_invite_code", inviteCode!);
    } else {
      await _prefs.remove("auth_invite_code");
    }
    await _prefs.setString("auth_space_relation", relationType);
    if (partnerId != null) {
      await _prefs.setString("auth_partner_id", partnerId!);
    } else {
      await _prefs.remove("auth_partner_id");
    }
    if (rawPartnerNickname != null) {
      await _prefs.setString("auth_partner_nickname", rawPartnerNickname!);
    } else {
      await _prefs.remove("auth_partner_nickname");
    }
  }

  /// 生成 8 位不易混淆的随机邀请码（去掉 0/O/1/I）
  String _generateSecureInviteCode({int length = 8}) {
    const chars = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
    final rand = Random.secure();
    return List.generate(length, (_) => chars[rand.nextInt(chars.length)])
        .join();
  }

  String _parseAuthError(DioException e) {
    final data = e.response?.data;
    if (data is Map) {
      final msg =
      (data["msg"] ?? data["error_description"] ?? data["message"] ?? "")
          .toString();
      if (msg.contains("Invalid login credentials")) return "邮箱或密码错误";
      if (msg.contains("User already registered")) return "该邮箱已注册，请直接登录";
      if (msg.contains("Password should be at least")) return "密码长度至少需要 6 位";
      if (msg.contains("Email rate limit exceeded")) return "发送过于频繁，请稍后再试";
      if (msg.isNotEmpty) return msg;
    }
    return "网络连接超时，请检查网络后重试";
  }
}