package com.aegis.public_app.widget

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.net.Uri
import android.view.View
import android.widget.RemoteViews
import com.aegis.public_app.MainActivity
import com.aegis.public_app.R
import es.antonborri.home_widget.HomeWidgetBackgroundIntent
import es.antonborri.home_widget.HomeWidgetPlugin
import es.antonborri.home_widget.HomeWidgetProvider

class AegisHomeWidgetProvider : HomeWidgetProvider() {

    companion object {
        const val ACTION_QUICK_NUDGE = "com.aegis.public_app.ACTION_QUICK_NUDGE"
        const val ACTION_TOGGLE_TODO = "com.aegis.public_app.ACTION_TOGGLE_TODO"
        const val ACTION_REFRESH_WIDGET = "com.aegis.public_app.ACTION_REFRESH_WIDGET"
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        val prefs = HomeWidgetPlugin.getData(context)

        when (intent.action) {
            ACTION_QUICK_NUDGE -> {
                prefs.edit().putString("nudge_btn_text", "发送中...").apply()
                refreshAllWidgets(context, prefs)
                HomeWidgetBackgroundIntent.getBroadcast(
                    context,
                    Uri.parse("aegis://widget/nudge")
                ).send()
            }

            ACTION_TOGGLE_TODO -> {
                val todoId = prefs.getInt("next_todo_id", -1)
                if (todoId > 0) {
                    prefs.edit().putBoolean("next_todo_done", true).apply()
                    refreshAllWidgets(context, prefs)
                    HomeWidgetBackgroundIntent.getBroadcast(
                        context,
                        Uri.parse("aegis://widget/toggle_todo?id=$todoId")
                    ).send()
                } else {
                    val launchIntent = Intent(context, MainActivity::class.java).apply {
                        action = "es.antonborri.home_widget.action.LAUNCH"
                        data = Uri.parse("aegis://widget/quick_add")
                        flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
                    }
                    context.startActivity(launchIntent)
                }
            }

            ACTION_REFRESH_WIDGET -> {
                prefs.edit().putString("refresh_btn_text", "…").apply()
                refreshAllWidgets(context, prefs)
                HomeWidgetBackgroundIntent.getBroadcast(
                    context,
                    Uri.parse("aegis://widget/refresh")
                ).send()
            }
        }
    }

    private fun refreshAllWidgets(context: Context, prefs: SharedPreferences) {
        val manager = AppWidgetManager.getInstance(context)
        val ids = manager.getAppWidgetIds(
            ComponentName(context, AegisHomeWidgetProvider::class.java)
        )
        onUpdate(context, manager, ids, prefs)
    }

    private fun buildLaunchIntent(context: Context, requestCode: Int, uri: Uri): PendingIntent {
        val intent = Intent(context, MainActivity::class.java).apply {
            action = "es.antonborri.home_widget.action.LAUNCH"
            data = uri
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        return PendingIntent.getActivity(
            context,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
    }

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences
    ) {
        appWidgetIds.forEach { widgetId ->
            val views = RemoteViews(context.packageName, R.layout.aegis_home_widget).apply {
                val title = widgetData.getString("partner_title", "Aegis 双人空间")
                val badge = widgetData.getString("relation_badge", "同频空间")
                val isOnline = widgetData.getBoolean("partner_online", false)
                val tip = widgetData.getString("partner_tip", "点击右上角 ↻ 同步搭档最新贴士 ✨")
                val nudgeLabel = widgetData.getString("nudge_btn_text", "轻敲")
                val refreshText = widgetData.getString("refresh_btn_text", "↻")

                val nextTodoId = widgetData.getInt("next_todo_id", -1)
                val nextTodoTitle = widgetData.getString("next_todo_title", "今日待办已全部完成 🎉")
                val nextTodoDone = widgetData.getBoolean("next_todo_done", false)

                val myProgressText = widgetData.getString("my_progress_text", "0/0")
                val myProgressPercent = widgetData.getInt("my_progress_percent", 0)
                val partnerProgressText = widgetData.getString("partner_progress_text", "0/0")
                val partnerProgressPercent = widgetData.getInt("partner_progress_percent", 0)

                setTextViewText(R.id.tv_partner_title, title)
                setTextViewText(R.id.tv_relation_badge, badge)
                setViewVisibility(R.id.v_partner_dot, if (isOnline) View.VISIBLE else View.GONE)
                setTextViewText(R.id.btn_refresh, refreshText)
                setTextViewText(R.id.btn_nudge, "👋 $nudgeLabel")
                setTextViewText(R.id.tv_partner_tip, tip)

                setTextViewText(
                    R.id.iv_todo_check,
                    if (nextTodoId <= 0) "✨" else if (nextTodoDone) "✓" else "○"
                )
                setTextViewText(R.id.tv_next_todo_title, nextTodoTitle)

                setTextViewText(R.id.tv_my_progress, myProgressText)
                setProgressBar(R.id.pb_my_progress, 100, myProgressPercent, false)
                setTextViewText(R.id.tv_partner_progress, partnerProgressText)
                setProgressBar(R.id.pb_partner_progress, 100, partnerProgressPercent, false)

                // 点击中间贴士卡片：打开主界面
                setOnClickPendingIntent(
                    R.id.layout_tip_card,
                    buildLaunchIntent(context, 200, Uri.parse("aegis://widget/home"))
                )

                // 点击「轻敲」按钮：后台静默发送轻敲
                setOnClickPendingIntent(
                    R.id.btn_nudge,
                    PendingIntent.getBroadcast(
                        context,
                        201,
                        Intent(context, AegisHomeWidgetProvider::class.java).apply {
                            action = ACTION_QUICK_NUDGE
                        },
                        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                    )
                )

                // 点击「刷新」按钮：后台同步云端
                setOnClickPendingIntent(
                    R.id.btn_refresh,
                    PendingIntent.getBroadcast(
                        context,
                        202,
                        Intent(context, AegisHomeWidgetProvider::class.java).apply {
                            action = ACTION_REFRESH_WIDGET
                        },
                        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                    )
                )

                // 点击「下一条待办」：后台直接勾选完成
                setOnClickPendingIntent(
                    R.id.layout_next_todo,
                    PendingIntent.getBroadcast(
                        context,
                        203,
                        Intent(context, AegisHomeWidgetProvider::class.java).apply {
                            action = ACTION_TOGGLE_TODO
                        },
                        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                    )
                )

                // 点击「＋ 速记」：直达快速添加待办弹窗
                setOnClickPendingIntent(
                    R.id.btn_quick_add,
                    buildLaunchIntent(context, 204, Uri.parse("aegis://widget/quick_add"))
                )

                // 点击「⏱ 专注」：直达番茄钟页面（Tab 索引 2）
                setOnClickPendingIntent(
                    R.id.btn_pomodoro,
                    buildLaunchIntent(context, 205, Uri.parse("aegis://widget/pomodoro"))
                )
            }
            appWidgetManager.updateAppWidget(widgetId, views)
        }
    }
}