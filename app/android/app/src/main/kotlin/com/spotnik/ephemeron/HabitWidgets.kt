package com.spotnik.ephemeron

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.SharedPreferences
import android.graphics.Color
import android.view.View
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetProvider

/** Habits-today summary using the dedicated native layout. */
class HabitsTodayWidgetProvider : HomeWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences,
    ) {
        val colors = EphemeronWidgetTheme.colors(widgetData.getString("habits_today_theme", null))
        val title = widgetData.getString("habits_today_title", null) ?: "Habits today"
        val count = widgetData.getString("habits_today_count", null) ?: widgetData.getString("habits_today_body", null) ?: ""
        val subtitle = widgetData.getString("habits_today_subtitle", null) ?: ""
        val progress = widgetData.getString("habits_today_progress", null)?.toIntOrNull()
        val uri = "ephemeron://widget/habits"

        appWidgetIds.forEach { widgetId ->
            val views = RemoteViews(context.packageName, R.layout.ephemeron_habits_today_widget).apply {
                setInt(R.id.habits_today_root, "setBackgroundColor", colors.bg)
                setTextViewText(R.id.habits_today_title, title)
                setTextColor(R.id.habits_today_title, colors.text)
                setTextViewText(R.id.habits_today_count, count)
                setTextColor(R.id.habits_today_count, colors.text)
                setTextViewText(R.id.habits_today_subtitle, subtitle)
                setTextColor(R.id.habits_today_subtitle, colors.subtle)
                if (progress == null) {
                    setViewVisibility(R.id.habits_today_progress, View.GONE)
                } else {
                    setViewVisibility(R.id.habits_today_progress, View.VISIBLE)
                    setProgressBar(R.id.habits_today_progress, 100, progress.coerceIn(0, 100), false)
                }
                setOnClickPendingIntent(R.id.habits_today_root, EphemeronWidgetTheme.launch(context, uri))
                setOnClickPendingIntent(R.id.habits_today_title, EphemeronWidgetTheme.launch(context, uri))
                setOnClickPendingIntent(R.id.habits_today_count, EphemeronWidgetTheme.launch(context, uri))
            }
            appWidgetManager.updateAppWidget(widgetId, views)
        }
    }
}

/** Shared metric rendering for habit streak / completion widgets. */
abstract class EphemeronMetricWidgetProvider(
    private val prefix: String,
    private val fallbackTitle: String,
) : HomeWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences,
    ) {
        val colors = EphemeronWidgetTheme.colors(widgetData.getString(prefix + "_theme", null))
        val title = widgetData.getString(prefix + "_title", null) ?: fallbackTitle
        val value = widgetData.getString(prefix + "_value", null) ?: widgetData.getString(prefix + "_body", null) ?: ""
        val subtitle = widgetData.getString(prefix + "_subtitle", null) ?: ""
        val progress = widgetData.getString(prefix + "_progress", null)?.toIntOrNull()
        val uri = "ephemeron://widget/habits"

        appWidgetIds.forEach { widgetId ->
            val views = RemoteViews(context.packageName, R.layout.ephemeron_metric_widget).apply {
                setInt(R.id.metric_root, "setBackgroundColor", colors.bg)
                setTextViewText(R.id.metric_title, title)
                setTextColor(R.id.metric_title, colors.text)
                setTextViewText(R.id.metric_value, value)
                setTextColor(R.id.metric_value, colors.text)
                setTextViewText(R.id.metric_subtitle, subtitle)
                setTextColor(R.id.metric_subtitle, colors.subtle)
                if (progress == null) {
                    setViewVisibility(R.id.metric_progress, View.GONE)
                } else {
                    setViewVisibility(R.id.metric_progress, View.VISIBLE)
                    setProgressBar(R.id.metric_progress, 100, progress.coerceIn(0, 100), false)
                }
                setOnClickPendingIntent(R.id.metric_root, EphemeronWidgetTheme.launch(context, uri))
                setOnClickPendingIntent(R.id.metric_title, EphemeronWidgetTheme.launch(context, uri))
                setOnClickPendingIntent(R.id.metric_value, EphemeronWidgetTheme.launch(context, uri))
            }
            appWidgetManager.updateAppWidget(widgetId, views)
        }
    }
}

class HabitStreakWidgetProvider : EphemeronMetricWidgetProvider("habit_streak", "Streak")
class HabitCompletionRateWidgetProvider : EphemeronMetricWidgetProvider("habit_completion_rate", "Completion")

/** Habit heatmap: 84 cells, column-major (index = column * 7 + row), '1' = done. */
class HabitHeatmapWidgetProvider : HomeWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences,
    ) {
        val theme = widgetData.getString("habit_heatmap_theme", null)
        val colors = EphemeronWidgetTheme.colors(theme)
        val title = widgetData.getString("habit_heatmap_title", null) ?: "Heatmap"
        val subtitle = widgetData.getString("habit_heatmap_subtitle", null) ?: widgetData.getString("habit_heatmap_body", null) ?: ""
        val cells = widgetData.getString("habit_heatmap_cells", null) ?: ""
        val doneColor = colors.text
        val offColor = when (theme) {
            "dark" -> Color.parseColor("#FF3A3A3C")
            "transparent" -> Color.parseColor("#33000000")
            else -> Color.parseColor("#FFE3E3E3")
        }
        val uri = "ephemeron://widget/habits"

        appWidgetIds.forEach { widgetId ->
            val views = RemoteViews(context.packageName, R.layout.ephemeron_habits_heatmap_widget).apply {
                setInt(R.id.habits_heatmap_root, "setBackgroundColor", colors.bg)
                setTextViewText(R.id.habits_heatmap_title, title)
                setTextColor(R.id.habits_heatmap_title, colors.text)
                setTextViewText(R.id.habits_heatmap_subtitle, subtitle)
                setTextColor(R.id.habits_heatmap_subtitle, colors.subtle)
                for (i in 0 until 84) {
                    val cellId = context.resources.getIdentifier("heat_cell_" + i, "id", context.packageName)
                    if (cellId != 0) {
                        val done = i < cells.length && cells[i] == '1'
                        setInt(cellId, "setBackgroundColor", if (done) doneColor else offColor)
                    }
                }
                setOnClickPendingIntent(R.id.habits_heatmap_root, EphemeronWidgetTheme.launch(context, uri))
                setOnClickPendingIntent(R.id.habits_heatmap_title, EphemeronWidgetTheme.launch(context, uri))
                setOnClickPendingIntent(R.id.habits_heatmap_grid, EphemeronWidgetTheme.launch(context, uri))
            }
            appWidgetManager.updateAppWidget(widgetId, views)
        }
    }
}
