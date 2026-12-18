import 'dart:async';
import 'dart:convert';
import 'package:flutter/widgets.dart';
import 'package:home_widget/home_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/app_settings.dart';
import '../core/session_keeper.dart';
import '../core/space_relation_theme.dart';
import 'auth_space_service.dart';
import 'cloud_todo_service.dart';

/// 后台静默入口：处理桌面小组件上的「轻敲」「勾选待办」「手动刷新」
@pragma("vm:entry-point")
Future<void> aegisWidgetBackgroundCallback(Uri? uri) async {
  if (uri == null || uri.host != "widget") return;
  WidgetsFlutterBinding.ensureInitialized();

  final auth = AuthSpaceService.instance;
  if (!auth.isLoggedIn) {
    await auth.init();
  }

  // 1. 桌面一键轻敲
  if (uri.path == "/nudge") {
    try {
      if (!auth.isLoggedIn || !auth.hasPartner) {
        await HomeWidget.saveWidgetData("nudge_btn_text", "未配对");
        await DesktopWidgetService.triggerNativeUpdate();
        await Future.delayed(const Duration(seconds: 2));
        await HomeWidget.saveWidgetData("nudge_btn_text", "轻敲");
        await DesktopWidgetService.triggerNativeUpdate();
        return;
      }

      await SessionKeeper.instance.ensureValidSession();
      await CloudTodoService().sendNudge("tong");

      await HomeWidget.saveWidgetData("nudge_btn_text", "已轻敲 ✓");
      await DesktopWidgetService.triggerNativeUpdate();

      await Future.delayed(const Duration(seconds: 2));
      final relTheme = SpaceRelationTheme.fromType(auth.relationType);
      await HomeWidget.saveWidgetData("nudge_btn_text", relTheme.buttonLabel);
      await DesktopWidgetService.triggerNativeUpdate();
    } catch (_) {
      await HomeWidget.saveWidgetData("nudge_btn_text", "重试");
      await DesktopWidgetService.triggerNativeUpdate();
    }
    return;
  }

  // 2. 桌面直接勾选完成待办
  if (uri.path == "/toggle_todo") {
    final idStr = uri.queryParameters["id"] ?? "";
    final todoId = int.tryParse(idStr);
    if (todoId == null || !auth.isLoggedIn) return;

    try {
      await SessionKeeper.instance.ensureValidSession();
      await CloudTodoService().toggleTodo(todoId, true);

      // 同步更新本地缓存并计算下一条未完成待办
      final prefs = await SharedPreferences.getInstance();
      final cacheKey = "aegis_cached_todos_${auth.userId ?? 'guest'}";
      final rawJson = prefs.getString(cacheKey);
      if (rawJson != null && rawJson.isNotEmpty) {
        final decoded = jsonDecode(rawJson) as List;
        final allRows = List.empty(growable: true);
        for (final item in decoded) {
          if (item is Map) {
            final row = Map.from(item);
            if (row["id"] == todoId) {
              row["is_done"] = true;
            }
            allRows.add(row);
          }
        }
        await prefs.setString(cacheKey, jsonEncode(allRows));
        final settings = AppSettings();
        await settings.init();
        await DesktopWidgetService.syncAllRows(
          allRows: allRows,
          settings: settings,
        );
      }
    } catch (_) {
      await HomeWidget.saveWidgetData("next_todo_done", false);
      await DesktopWidgetService.triggerNativeUpdate();
    }
    return;
  }

  // 3. 桌面点击 ↻ 手动拉取云端最新状态
  if (uri.path == "/refresh") {
    try {
      if (auth.isLoggedIn) {
        await SessionKeeper.instance.ensureValidSession();
        await auth.syncProfileAndSpace();
        final rows = await CloudTodoService().fetchAll();
        final prefs = await SharedPreferences.getInstance();
        final cacheKey = "aegis_cached_todos_${auth.userId ?? 'guest'}";
        await prefs.setString(cacheKey, jsonEncode(rows));

        final settings = AppSettings();
        await settings.init();
        await DesktopWidgetService.syncAllRows(
          allRows: rows,
          settings: settings,
        );
      }
    } catch (_) {} finally {
      await HomeWidget.saveWidgetData("refresh_btn_text", "↻");
      await DesktopWidgetService.triggerNativeUpdate();
    }
  }
}

class DesktopWidgetService {
  static const String qualifiedProviderName =
      "com.aegis.public_app.widget.AegisHomeWidgetProvider";
  static List<String> _cachedPartnerTips = [];

  static Future<void> init() async {
    try {
      await HomeWidget.registerInteractivityCallback(
        aegisWidgetBackgroundCallback,
      );
    } catch (_) {}
  }

  static Future<void> triggerNativeUpdate() async {
    try {
      await HomeWidget.updateWidget(
        qualifiedAndroidName: qualifiedProviderName,
      );
    } catch (_) {}
  }

  static List<String> _parseTipNote(String rawNote) {
    final trimmed = rawNote.trim();
    if (trimmed.isEmpty) return const [];
    if (trimmed.startsWith("[")) {
      try {
        final list = jsonDecode(trimmed);
        if (list is List) {
          return list
              .map((e) => e.toString().trim())
              .where((e) => e.isNotEmpty)
              .toList();
        }
      } catch (_) {}
    }
    return [trimmed];
  }

  /// 从全量行中自动拆分本人/搭档进度、搭档在线状态与双方全部自定义语录并同步桌面
  static Future<void> syncAllRows({
    required List allRows,
    required AppSettings settings,
  }) async {
    final mine = List.empty(growable: true);
    final partner = List.empty(growable: true);
    List<String> partnerTips = [];
    double latestTipTs = 0.0;
    double latestPartnerActiveTs = 0.0;

    for (final item in allRows) {
      if (item is! Map) continue;
      final r = Map.from(item);
      final owner = (r["owner"] ?? "").toString();
      final title = (r["title"] ?? "").toString();
      final src = (r["source"] ?? "todo").toString();
      final ts = (r["updated_at"] as num?)?.toDouble() ?? 0.0;

      if (owner == "ning") {
        if (ts > latestPartnerActiveTs) {
          latestPartnerActiveTs = ts;
        }
        if (title == "__AEGIS_TIP_SYNC__") {
          if (ts >= latestTipTs) {
            latestTipTs = ts;
            partnerTips = _parseTipNote((r["note"] ?? "").toString());
          }
          continue;
        }
        if (src == "heartbeat" ||
            src == "nudge" ||
            title.startsWith("__AEGIS_")) {
          continue;
        }
        partner.add(r);
      } else if (owner == "tong") {
        if (src == "heartbeat" ||
            src == "nudge" ||
            title.startsWith("__AEGIS_")) {
          continue;
        }
        mine.add(r);
      }
    }

    final nowSec = DateTime.now().millisecondsSinceEpoch / 1000.0;
    final isPartnerOnline = latestPartnerActiveTs > 0 &&
        (nowSec - latestPartnerActiveTs).abs() < 300;

    await syncState(
      myRows: mine,
      partnerRows: partner,
      settings: settings,
      partnerTips: partnerTips,
      isPartnerOnline: isPartnerOnline,
    );
  }

  /// 将最新业务状态与双方语录轮播池同步到桌面小组件
  static Future<void> syncState({
    required List myRows,
    List partnerRows = const [],
    required AppSettings settings,
    String? partnerTip,
    List<String>? partnerTips,
    bool isPartnerOnline = false,
  }) async {
    try {
      final auth = AuthSpaceService.instance;

      final myTodos = List.empty(growable: true);
      for (final r in myRows) {
        if (r is Map && (r["source"] ?? "todo").toString() != "schedule") {
          myTodos.add(Map.from(r));
        }
      }

      final partnerTodos = List.empty(growable: true);
      for (final r in partnerRows) {
        if (r is Map && (r["source"] ?? "todo").toString() != "schedule") {
          partnerTodos.add(Map.from(r));
        }
      }

      final myTotal = myTodos.length;
      final myDone = myTodos.where((r) => r["is_done"] == true).length;
      final myPercent =
      myTotal == 0 ? 0 : ((myDone / myTotal) * 100).round();

      final pTotal = partnerTodos.length;
      final pDone = partnerTodos.where((r) => r["is_done"] == true).length;
      final pPercent =
      pTotal == 0 ? 0 : ((pDone / pTotal) * 100).round();

      // 找出下一条未完成待办
      int nextTodoId = -1;
      String nextTodoTitle =
      myTotal == 0 ? "暂无待办" : "今日待办已全部完成 🎉";
      for (final t in myTodos) {
        if (t["is_done"] != true) {
          nextTodoId = (t["id"] as int?) ?? -1;
          nextTodoTitle = (t["title"] ?? "未命名待办").toString();
          break;
        }
      }

      final hasPartner = auth.hasPartner;
      final partnerName = auth.partnerNickname ?? "未绑定搭档";
      final relTheme = SpaceRelationTheme.fromType(auth.relationType);

      // 全量覆盖搭档语录缓存（以 partnerTips 或 settings.partnerTips 为唯一真源，删除/清空也会立刻生效）
      final effectivePartnerTips = partnerTips ?? settings.partnerTips;
      _cachedPartnerTips = effectivePartnerTips
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      await HomeWidget.saveWidgetData(
        "raw_partner_tips_json",
        jsonEncode(_cachedPartnerTips),
      );

      // 构建双方语录轮播池（纪念日 + 搭档自定义语录 + 本人自定义语录，去重）
      final pool = <String>[];
      void addUnique(String raw) {
        final resolved = AppSettings.resolveTipText(raw).trim();
        if (resolved.isNotEmpty && !pool.contains(resolved)) {
          pool.add(resolved);
        }
      }

      if (settings.enableMilestone && settings.milestoneDate != null) {
        addUnique("${settings.milestoneTitle} · 第 ${settings.milestoneDays} 天");
      }
      for (final t in _cachedPartnerTips) {
        addUnique(t);
      }
      for (final t in settings.customTips) {
        addUnique(t);
      }

      if (pool.isEmpty) {
        pool.add(
          hasPartner
              ? "今天也要和 $partnerName 一起保持节奏 ✨"
              : "在设置中添加自定义语录即可循环展示",
        );
      }

      final displayTip = pool.first;

      await Future.wait([
        HomeWidget.saveWidgetData(
          "partner_title",
          hasPartner ? "与 $partnerName 的空间" : "Aegis 个人空间",
        ),
        HomeWidget.saveWidgetData(
          "partner_online",
          hasPartner && isPartnerOnline,
        ),
        HomeWidget.saveWidgetData("tips_pool_json", jsonEncode(pool)),
        HomeWidget.saveWidgetData("partner_tip", displayTip),
        HomeWidget.saveWidgetData("next_todo_id", nextTodoId),
        HomeWidget.saveWidgetData("next_todo_title", nextTodoTitle),
        HomeWidget.saveWidgetData("next_todo_done", false),
        HomeWidget.saveWidgetData("my_progress_text", "$myDone/$myTotal"),
        HomeWidget.saveWidgetData("my_progress_percent", myPercent),
        HomeWidget.saveWidgetData(
            "partner_progress_text", hasPartner ? "$pDone/$pTotal" : "-/-"),
        HomeWidget.saveWidgetData(
            "partner_progress_percent", hasPartner ? pPercent : 0),
        HomeWidget.saveWidgetData(
          "nudge_btn_text",
          hasPartner ? relTheme.buttonLabel : "未配对",
        ),
      ]);

      await triggerNativeUpdate();
    } catch (_) {}
  }
}