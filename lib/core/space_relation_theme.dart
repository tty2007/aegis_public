import 'package:flutter/material.dart';

class SpaceRelationTheme {
  final String type;
  final String label;
  final String tagline;
  final IconData badgeIcon;
  final IconData icon;
  final Color lightPrimary;
  final Color lightSecondary;
  final Color darkPrimary;
  final Color darkSecondary;
  final String sendToastTitleTpl;
  final String sendToastBodyTpl;
  final String receiveTitleTpl;
  final String receiveBodyTpl;

  const SpaceRelationTheme({
    required this.type,
    required this.label,
    this.tagline = "",
    required this.badgeIcon,
    this.icon = Icons.front_hand_rounded,
    required this.lightPrimary,
    required this.lightSecondary,
    required this.darkPrimary,
    required this.darkSecondary,
    required this.sendToastTitleTpl,
    required this.sendToastBodyTpl,
    required this.receiveTitleTpl,
    required this.receiveBodyTpl,
  });

  /// 按钮文字与提示统一保持“轻敲”
  String get buttonLabel => "轻敲";

  Color get primaryColor => lightPrimary;
  Color get secondaryColor => lightSecondary;

  Color resolvePrimary(bool isDark) => isDark ? darkPrimary : lightPrimary;
  Color resolveSecondary(bool isDark) =>
      isDark ? darkSecondary : lightSecondary;

  String formatSendTitle(String partnerName) =>
      sendToastTitleTpl.replaceAll("{name}", partnerName);

  String formatSendBody(String partnerName) =>
      sendToastBodyTpl.replaceAll("{name}", partnerName);

  String formatReceiveTitle(String partnerName) =>
      receiveTitleTpl.replaceAll("{name}", partnerName);

  String formatReceiveBody(String partnerName) =>
      receiveBodyTpl.replaceAll("{name}", partnerName);

  static const List<SpaceRelationTheme> presets = [
    SpaceRelationTheme(
      type: "study",
      label: "搭子",
      badgeIcon: Icons.bolt_rounded,
      lightPrimary: Color(0xFF2563EB),
      lightSecondary: Color(0xFF3B82F6),
      darkPrimary: Color(0xFF60A5FA),
      darkSecondary: Color(0xFF93C5FD),
      sendToastTitleTpl: "已轻敲 {name}",
      sendToastBodyTpl: "提醒 {name} 专注学习",
      receiveTitleTpl: "收到 {name} 的轻敲",
      receiveBodyTpl: "{name} 提醒你专注学习",
    ),
    SpaceRelationTheme(
      type: "couple",
      label: "情侣",
      badgeIcon: Icons.favorite_rounded,
      lightPrimary: Color(0xFFE11D48),
      lightSecondary: Color(0xFFF43F5E),
      darkPrimary: Color(0xFFFB7185),
      darkSecondary: Color(0xFFFDA4AF),
      sendToastTitleTpl: "已轻敲 {name}",
      sendToastBodyTpl: "轻敲了 {name} 一下",
      receiveTitleTpl: "收到 {name} 的轻敲",
      receiveBodyTpl: "{name} 轻敲了你一下",
    ),
    SpaceRelationTheme(
      type: "bestie",
      label: "闺蜜",
      badgeIcon: Icons.auto_awesome_rounded,
      lightPrimary: Color(0xFFC026D3),
      lightSecondary: Color(0xFFEC4899),
      darkPrimary: Color(0xFFE879F9),
      darkSecondary: Color(0xFFF472B6),
      sendToastTitleTpl: "已轻敲 {name}",
      sendToastBodyTpl: "轻敲了 {name} 一下",
      receiveTitleTpl: "收到 {name} 的轻敲",
      receiveBodyTpl: "{name} 轻敲了你一下",
    ),
    SpaceRelationTheme(
      type: "bro",
      label: "兄弟",
      badgeIcon: Icons.local_fire_department_rounded,
      lightPrimary: Color(0xFF4F46E5),
      lightSecondary: Color(0xFF6366F1),
      darkPrimary: Color(0xFF818CF8),
      darkSecondary: Color(0xFFA5B4FC),
      sendToastTitleTpl: "已轻敲 {name}",
      sendToastBodyTpl: "轻敲了 {name} 一下",
      receiveTitleTpl: "收到 {name} 的轻敲",
      receiveBodyTpl: "{name} 轻敲了你一下",
    ),
  ];

  static SpaceRelationTheme fromType(String? rawType) {
    final normalized = (rawType ?? "study").trim().toLowerCase();
    for (final item in presets) {
      if (item.type == normalized) return item;
    }
    return presets.first;
  }
}