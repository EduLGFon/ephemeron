package com.spotnik.ephemeron

import android.appwidget.AppWidgetManager
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.net.Uri
import java.util.regex.Pattern

class MonthWidgetActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val uri = intent.data ?: return
        if (uri.host != "widget-select" || uri.pathSegments?.getOrNull(0) != "month") return
        val dateKey = uri.pathSegments?.getOrNull(1) ?: return
        if (!Pattern.matches("\\d{4}-\\d{2}-\\d{2}", dateKey)) return
        val prefs = context.getSharedPreferences("HomeWidgetPreferences", Context.MODE_PRIVATE)
        prefs.edit().putString("month_calendar_selected_key", dateKey).apply()
        val manager = AppWidgetManager.getInstance(context)
        val ids = manager.getAppWidgetIds(ComponentName(context, MonthCalendarWidgetProvider::class.java))
        if (ids.isNotEmpty()) {
            MonthCalendarWidgetProvider().onUpdate(context, manager, ids, prefs)
        }
    }
}