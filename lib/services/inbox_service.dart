import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum InboxType {
  rename,   // 搭档修改昵称
  todo,     // 搭档完成待办
  schedule, // 搭档变更日程
  nudge,    // 普通轻敲提醒
  love,     // 专属爱心雨彩蛋
  tip,      // 搭档更新自定义贴士
  system,   // 空间绑定与系统通知
}

class InboxMessage {
  final String id;
  final InboxType type;
  final String title;
  final String body;
  final DateTime createdAt;
  final bool? isSent; // true: 我发出的 | false: 我收到的 | null: 历史兼容
  bool isRead;

  InboxMessage({
    required this.id,
    required this.type,
    required this.title,
    required this.body,
    required this.createdAt,
    this.isSent,
    this.isRead = false,
  });

  Map<String, dynamic> toJson() => {
    "id": id,
    "type": type.name,
    "title": title,
    "body": body,
    "createdAt": createdAt.toIso8601String(),
    if (isSent != null) "isSent": isSent,
    "isRead": isRead,
  };

  factory InboxMessage.fromJson(Map<String, dynamic> json) {
    final typeName = (json["type"] ?? "system").toString();
    final parsedType = InboxType.values.firstWhere(
          (e) => e.name == typeName,
      orElse: () => InboxType.system,
    );
    return InboxMessage(
      id: (json["id"] ?? "").toString(),
      type: parsedType,
      title: (json["title"] ?? "").toString(),
      body: (json["body"] ?? "").toString(),
      createdAt: DateTime.tryParse((json["createdAt"] ?? "").toString()) ??
          DateTime.now(),
      isSent: json["isSent"] is bool ? json["isSent"] as bool : null,
      isRead: json["isRead"] == true,
    );
  }
}

class InboxService extends ChangeNotifier {
  static final InboxService instance = InboxService._();
  InboxService._();

  static const String _storageKey = "aegis_inbox_messages_v1";
  final List<InboxMessage> _messages = [];

  List<InboxMessage> get messages => List.unmodifiable(_messages);
  int get unreadCount => _messages.where((m) => !m.isRead).length;
  bool get hasUnread => unreadCount > 0;

  Future<void> init() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_storageKey);
      if (raw == null || raw.isEmpty) return;
      final list = jsonDecode(raw) as List<dynamic>;
      _messages
        ..clear()
        ..addAll(list
            .map((e) => InboxMessage.fromJson(Map<String, dynamic>.from(e))));
      notifyListeners();
    } catch (_) {}
  }

  Future<void> addMessage({
    required InboxType type,
    required String title,
    required String body,
    bool? isSent,
  }) async {
    final msg = InboxMessage(
      id: "${DateTime.now().microsecondsSinceEpoch}",
      type: type,
      title: title,
      body: body,
      createdAt: DateTime.now(),
      isSent: isSent,
      isRead: false,
    );
    _messages.insert(0, msg);
    if (_messages.length > 60) {
      _messages.removeRange(60, _messages.length);
    }
    notifyListeners();
    await _persist();
  }

  Future<void> markAllRead() async {
    bool changed = false;
    for (final m in _messages) {
      if (!m.isRead) {
        m.isRead = true;
        changed = true;
      }
    }
    if (changed) {
      notifyListeners();
      await _persist();
    }
  }

  Future<void> clearAll() async {
    _messages.clear();
    notifyListeners();
    await _persist();
  }

  Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _storageKey,
        jsonEncode(_messages.map((e) => e.toJson()).toList()),
      );
    } catch (_) {}
  }
}