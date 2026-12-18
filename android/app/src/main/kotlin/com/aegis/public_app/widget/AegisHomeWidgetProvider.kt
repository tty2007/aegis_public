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
import org.json.JSONArray

class AegisHomeWidgetProvider : HomeWidgetProvider() {

    companion object {
        const val ACTION_QUICK_NUDGE = "com.aegis.public_app.ACTION_QUICK_NUDGE"
        const val ACTION_TOGGLE_TODO = "com.aegis.public_app.ACTION_TOGGLE_TODO"
        const val ACTION_NEXT_TIP = "com.aegis.public_app.ACTION_NEXT_TIP"
        private const val KEY_LAST_AUTO_SYNC = "last_auto_sync_ms"
        private const val KEY_LAST_TIPS_SIGNATURE = "last_tips_signature"
        private const val AUTO_SYNC_COOLDOWN_MS = 60_000L
    }

    private fun parseTipsPool(prefs: SharedPreferences): List<String> {
        val rawJson = prefs.getString("tips_pool_json", null)
        val result = mutableListOf<String>()
        if (!rawJson.isNullOrBlank()) {
            try {
                val arr = JSONArray(rawJson)
                for (i in 0 until arr.length()) {
                    val item = arr.optString(i).trim()
                    if (item.isNotEmpty()) {
                        result.add(item)
                    }
                }
            } catch (_: Exception) {
            }
        }
        if (result.isEmpty()) {
            val fallback = prefs.getString("partner_tip", "")?.trim().orEmpty()
            if (fallback.isNotEmpty()) {
                result.add(fallback)
            }
        }
        return result
    }

    private fun triggerSilentCloudSync(
        context: Context,
        prefs: SharedPreferences,
        force: Boolean = false
    ) {
        val now = System.currentTimeMillis()
        val last = prefs.getLong(KEY_LAST_AUTO_SYNC, 0L)
        if (!force && (now - last) < AUTO_SYNC_COOLDOWN_MS) return

        prefs.edit().putLong(KEY_LAST_AUTO_SYNC, now).apply()
        try {
            HomeWidgetBackgroundIntent.getBroadcast(
                context,
                Uri.parse("aegis://widget/refresh")
            ).send()
        } catch (_: Exception) {
        }
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        val prefs = HomeWidgetPlugin.getData(context)

        when (intent.action) {
            ACTION_QUICK_NUDGE -> {
                prefs.edit().putString("nudge_btn_text", "发送中...").apply()
                updateNudgeButtonOnly(context, "发送中...")
                HomeWidgetBackgroundIntent.getBroadcast(
                    context,
                    Uri.parse("aegis://widget/nudge")
                ).send()
            }

            ACTION_TOGGLE_TODO -> {
                val todoId = prefs.getInt("next_todo_id", -1)
                if (todoId > 0) {
                    prefs.edit().putBoolean("next_todo_done", true).apply()
                    renderWidgets(context, prefs)
                    HomeWidgetBackgroundIntent.getBroadcast(
                        context,
                        Uri.parse("aegis://widget/toggle_todo?id=$todoId")
                    ).send()
                } else {
                    val launchIntent = Intent(context, MainActivity::class.java).apply {
                        action = "es.antonborri.home_widget.action.LAUNCH"
                        data = Uri.parse("aegis://widget/home")
                        flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
                    }
                    context.startActivity(launchIntent)
                }
            }

            ACTION_NEXT_TIP -> {
                val pool = parseTipsPool(prefs)
                if (pool.size > 1) {
                    val nextIdx = (prefs.getInt("current_tip_index", 0) + 1) % pool.size
                    prefs.edit().putInt("current_tip_index", nextIdx).apply()
                }
                renderWidgets(context, prefs, forceRebuildTips = true)
                triggerSilentCloudSync(context, prefs, force = false)
            }
        }
    }

    override fun onDisabled(context: Context) {
        super.onDisabled(context)
        HomeWidgetPlugin.getData(context).edit()
            .remove(KEY_LAST_TIPS_SIGNATURE)
            .apply()
    }

    private fun renderWidgets(
        context: Context,
        prefs: SharedPreferences,
        forceRebuildTips: Boolean = false
    ) {
        val manager = AppWidgetManager.getInstance(context)
        val ids = manager.getAppWidgetIds(
            ComponentName(context, AegisHomeWidgetProvider::class.java)
        )
        renderViews(context, manager, ids, prefs, forceRebuildTips)
    }

    private fun updateNudgeButtonOnly(context: Context, text: String) {
        val manager = AppWidgetManager.getInstance(context)
        val ids = manager.getAppWidgetIds(
            ComponentName(context, AegisHomeWidgetProvider::class.java)
        )
        val partialViews = RemoteViews(context.packageName, R.layout.aegis_home_widget).apply {
            setTextViewText(R.id.btn_nudge, text)
        }
        ids.forEach { widgetId ->
            manager.partiallyUpdateAppWidget(widgetId, partialViews)
        }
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
        renderViews(context, appWidgetManager, appWidgetIds, widgetData)
        triggerSilentCloudSync(context, widgetData, force = false)
    }

    private fun renderViews(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences,
        forceRebuildTips: Boolean = false
    ) {
        val pool = parseTipsPool(widgetData).ifEmpty { listOf("正在与云端保持同步…") }
        val rawIdx = widgetData.getInt("current_tip_index", 0)
        val startIdx = ((rawIdx % pool.size) + pool.size) % pool.size

        val currentSig = pool.joinToString("\u001F")
        val lastSig = widgetData.getString(KEY_LAST_TIPS_SIGNATURE, null)
        val shouldRebuildTips = forceRebuildTips || currentSig != lastSig

        if (shouldRebuildTips) {
            widgetData.edit().putString(KEY_LAST_TIPS_SIGNATURE, currentSig).apply()
        }

        appWidgetIds.forEach { widgetId ->
            val views = RemoteViews(context.packageName, R.layout.aegis_home_widget).apply {
                val title = widgetData.getString("partner_title", "Aegis 双人空间")
                val isOnline = widgetData.getBoolean("partner_online", false)
                val nudgeLabel = widgetData.getString("nudge_btn_text", "轻敲")

                val nextTodoId = widgetData.getInt("next_todo_id", -1)
                val nextTodoTitle = widgetData.getString("next_todo_title", "今日待办已全部完成 🎉")
                val nextTodoDone = widgetData.getBoolean("next_todo_done", false)

                val myProgressText = widgetData.getString("my_progress_text", "0/0")
                val myProgressPercent = widgetData.getInt("my_progress_percent", 0)
                val partnerProgressText = widgetData.getString("partner_progress_text", "0/0")
                val partnerProgressPercent = widgetData.getInt("partner_progress_percent", 0)

                setTextViewText(R.id.tv_partner_title, title)
                setImageViewResource(
                    R.id.v_partner_dot,
                    if (isOnline) R.drawable.aegis_widget_dot_online else R.drawable.aegis_widget_dot_offline
                )
                setTextViewText(R.id.tv_partner_status, if (isOnline) "在线" else "离线")
                setTextColor(
                    R.id.tv_partner_status,
                    if (isOnline) 0xFF059669.toInt() else 0xFF64748B.toInt()
                )
                setInt(
                    R.id.layout_partner_status,
                    "setBackgroundResource",
                    if (isOnline) R.drawable.aegis_widget_status_online_bg
                    else R.drawable.aegis_widget_status_offline_bg
                )
                setTextViewText(R.id.btn_nudge, "👋 $nudgeLabel")

                // 仅在语录池内容变化或手动切换时重建 ViewFlipper，避免轻敲/同步导致跳闪
                if (shouldRebuildTips) {
                    removeAllViews(R.id.vf_tips)
                    for (i in pool.indices) {
                        val tipText = pool[(startIdx + i) % pool.size]
                        val itemView = RemoteViews(context.packageName, R.layout.aegis_widget_tip_item)
                        itemView.setTextViewText(R.id.tv_tip_item, tipText)
                        addView(R.id.vf_tips, itemView)
                    }
                    setDisplayedChild(R.id.vf_tips, 0)
                }

                setTextViewText(
                    R.id.iv_todo_check,
                    if (nextTodoId <= 0) "✨" else if (nextTodoDone) "✓" else "○"
                )
                setTextViewText(R.id.tv_next_todo_title, nextTodoTitle)

                setTextViewText(R.id.tv_my_progress, myProgressText)
                setProgressBar(R.id.pb_my_progress, 100, myProgressPercent, false)
                setTextViewText(R.id.tv_partner_progress, partnerProgressText)
                setProgressBar(R.id.pb_partner_progress, 100, partnerProgressPercent, false)

                // 点击顶部标题区：打开主界面
                setOnClickPendingIntent(
                    R.id.layout_header,
                    buildLaunchIntent(context, 200, Uri.parse("aegis://widget/home"))
                )

                // 点击语录条：立即手动切下一条（同时继续保持 5 秒自动轮播）
                setOnClickPendingIntent(
                    R.id.layout_tip_card,
                    PendingIntent.getBroadcast(
                        context,
                        206,
                        Intent(context, AegisHomeWidgetProvider::class.java).apply {
                            action = ACTION_NEXT_TIP
                        },
                        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                    )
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
            }

            if (shouldRebuildTips) {
                appWidgetManager.updateAppWidget(widgetId, views)
            } else {
                appWidgetManager.partiallyUpdateAppWidget(widgetId, views)
            }
        }
    }
}