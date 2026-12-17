package com.spotnik.ephemeron

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.SharedPreferences
import android.graphics.Color
import android.view.View
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetProvider
import java.util.Calendar
import java.util.Locale

/** Native month grid. Reads month_calendar_* keys; invalid/missing values fall back to current month. */
class MonthCalendarWidgetProvider : HomeWidgetProvider() {
    companion object {
        private val WEEKDAY_IDS = intArrayOf(
            R.id.month_weekday_0, R.id.month_weekday_1, R.id.month_weekday_2, R.id.month_weekday_3,
            R.id.month_weekday_4, R.id.month_weekday_5, R.id.month_weekday_6,
        )
        private val DAY_IDS = intArrayOf(
            R.id.month_day_0, R.id.month_day_1, R.id.month_day_2, R.id.month_day_3, R.id.month_day_4, R.id.month_day_5, R.id.month_day_6,
            R.id.month_day_7, R.id.month_day_8, R.id.month_day_9, R.id.month_day_10, R.id.month_day_11, R.id.month_day_12, R.id.month_day_13,
            R.id.month_day_14, R.id.month_day_15, R.id.month_day_16, R.id.month_day_17, R.id.month_day_18, R.id.month_day_19, R.id.month_day_20,
            R.id.month_day_21, R.id.month_day_22, R.id.month_day_23, R.id.month_day_24, R.id.month_day_25, R.id.month_day_26, R.id.month_day_27,
            R.id.month_day_28, R.id.month_day_29, R.id.month_day_30, R.id.month_day_31, R.id.month_day_32, R.id.month_day_33, R.id.month_day_34,
            R.id.month_day_35, R.id.month_day_36, R.id.month_day_37, R.id.month_day_38, R.id.month_day_39, R.id.month_day_40, R.id.month_day_41,
        )
        private val WEEKDAY_LABELS = arrayOf("M", "T", "W", "T", "F", "S", "S")
        private val MONTH_NAMES = arrayOf(
            "January", "February", "March", "April", "May", "June",
            "July", "August", "September", "October", "November", "December",
        )
    }

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences,
    ) {
        val now = Calendar.getInstance()
        var year = widgetData.getString("month_calendar_year", null)?.toIntOrNull()
        var month = widgetData.getString("month_calendar_month", null)?.toIntOrNull()
        if (year == null || month == null) {
            val key = widgetData.getString("month_calendar_month_key", null)
            val parts = key?.split("-")
            if (parts != null && parts.size == 2) {
                year = parts[0].toIntOrNull()
                month = parts[1].toIntOrNull()
            }
        }
        if (year == null || month == null || year !in 1970..2100 || month !in 1..12) {
            year = now.get(Calendar.YEAR)
            month = now.get(Calendar.MONTH) + 1
        }
        val firstDay = (widgetData.getString("month_calendar_first_day", null)?.toIntOrNull() ?: 1).coerceIn(1, 7)
        val eventDays = widgetData.getString("month_calendar_event_days", null)
            ?.split(',')?.mapNotNull { it.trim().toIntOrNull() }?.toSet() ?: emptySet()
        val todayKey = widgetData.getString("month_calendar_today_key", null)
            ?: String.format(Locale.US, "%04d-%02d-%02d", now.get(Calendar.YEAR), now.get(Calendar.MONTH) + 1, now.get(Calendar.DAY_OF_MONTH))
        val theme = widgetData.getString("month_calendar_theme", null)
        val colors = EphemeronWidgetTheme.colors(theme)
        val title = widgetData.getString("month_calendar_title", null)
            ?: widgetData.getString("month_calendar_body", null)
            ?: "${MONTH_NAMES[month - 1]} $year"

        val cal = Calendar.getInstance()
        cal.set(year, month - 1, 1)
        val isoFirst = ((cal.get(Calendar.DAY_OF_WEEK) + 5) % 7) + 1
        val leading = (isoFirst - firstDay + 7) % 7
        val daysInMonth = cal.getActualMaximum(Calendar.DAY_OF_MONTH)

        appWidgetIds.forEach { widgetId ->
            val views = RemoteViews(context.packageName, R.layout.ephemeron_month_calendar_widget).apply {
                setInt(R.id.month_root, "setBackgroundColor", colors.bg)
                setTextViewText(R.id.month_title, title)
                setTextColor(R.id.month_title, colors.text)
                setTextColor(R.id.month_prev, colors.text)
                setTextColor(R.id.month_next, colors.text)
                setContentDescription(R.id.month_prev, "Previous month")
                setContentDescription(R.id.month_next, "Next month")
                setOnClickPendingIntent(R.id.month_prev, EphemeronWidgetTheme.launch(context, "ephemeron://widget/month/prev"))
                setOnClickPendingIntent(R.id.month_next, EphemeronWidgetTheme.launch(context, "ephemeron://widget/month/next"))
                setOnClickPendingIntent(R.id.month_title, EphemeronWidgetTheme.launch(context, "ephemeron://widget/month/today"))
                setOnClickPendingIntent(R.id.month_root, EphemeronWidgetTheme.launch(context, "ephemeron://widget/month/today"))
                WEEKDAY_IDS.forEachIndexed { index, viewId ->
                    setTextViewText(viewId, WEEKDAY_LABELS[(firstDay - 1 + index) % 7])
                    setTextColor(viewId, colors.subtle)
                }
                DAY_IDS.forEachIndexed { index, viewId ->
                    val day = index - leading + 1
                    if (day in 1..daysInMonth) {
                        val dateKey = String.format(Locale.US, "%04d-%02d-%02d", year, month, day)
                        val isToday = dateKey == todayKey
                        val hasEvent = day in eventDays
                        setViewVisibility(viewId, View.VISIBLE)
                        setTextViewText(viewId, if (hasEvent) "$day•" else "$day")
                        if (isToday) {
                            val bg = if (colors.text == Color.WHITE) Color.WHITE else Color.BLACK
                            setInt(viewId, "setBackgroundColor", bg)
                            setTextColor(viewId, if (bg == Color.WHITE) Color.BLACK else Color.WHITE)
                        } else {
                            setInt(viewId, "setBackgroundColor", colors.bg)
                            setTextColor(viewId, colors.text)
                        }
                        setContentDescription(viewId, dateKey)
                        setOnClickPendingIntent(viewId, EphemeronWidgetTheme.launch(context, "ephemeron://widget/month/day/$dateKey"))
                    } else {
                        setViewVisibility(viewId, View.INVISIBLE)
                        setTextViewText(viewId, "")
                        setInt(viewId, "setBackgroundColor", Color.TRANSPARENT)
                    }
                }
            }
            appWidgetManager.updateAppWidget(widgetId, views)
        }
    }
}
