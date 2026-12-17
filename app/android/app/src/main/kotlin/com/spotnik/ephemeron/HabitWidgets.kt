package com.spotnik.ephemeron

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.SharedPreferences
import android.util.TypedValue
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
        val palette = EphemeronWidgetPalette.from(widgetData, "habits_today")
        val title = widgetData.getString("habits_today_title", null) ?: "Habits today"
        val count = widgetData.getString("habits_today_count", null)
            ?: widgetData.getString("habits_today_body", null)
            ?: ""
        val subtitle = widgetData.getString("habits_today_subtitle", null) ?: ""
        val progress = widgetData.getString("habits_today_progress", null)?.toIntOrNull()
        val displaySubtitle =
            if (subtitle == "Done today" && progress != null) {
                subtitle + " · " + progress.coerceIn(0, 100).toString() + "%"
            } else {
                subtitle
            }
        val uri = "ephemeron://widget/habits"

        appWidgetIds.forEach { widgetId ->
            val views = RemoteViews(context.packageName, R.layout.ephemeron_habits_today_widget).apply {
                tint(R.id.habits_today_bg, palette.bg)
                tint(R.id.habits_today_border, palette.outline)
                setTextViewText(R.id.habits_today_title, title)
                setTextColor(R.id.habits_today_title, palette.onSurface)
                setTextViewText(R.id.habits_today_count, count)
                setTextColor(R.id.habits_today_count, palette.onSurface)
                setTextViewText(R.id.habits_today_subtitle, displaySubtitle)
                setTextColor(R.id.habits_today_subtitle, palette.onSurfaceVariant)
                if (progress == null) {
                    setViewVisibility(R.id.habits_today_ring_image, View.GONE)
                } else {
                    setViewVisibility(R.id.habits_today_ring_image, View.VISIBLE)
                    setImageViewBitmap(
                        R.id.habits_today_ring_image,
                        ringBitmap(progress, palette.surfaceAlt, palette.accent),
                    )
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
        val palette = EphemeronWidgetPalette.from(widgetData, prefix)
        val title = widgetData.getString(prefix + "_title", null) ?: fallbackTitle
        val value = widgetData.getString(prefix + "_value", null)
            ?: widgetData.getString(prefix + "_body", null)
            ?: ""
        val subtitle = widgetData.getString(prefix + "_subtitle", null) ?: ""
        val progress = widgetData.getString(prefix + "_progress", null)?.toIntOrNull()
        val uri = "ephemeron://widget/habits"

        appWidgetIds.forEach { widgetId ->
            val views = RemoteViews(context.packageName, R.layout.ephemeron_metric_widget).apply {
                tint(R.id.metric_bg, palette.bg)
                tint(R.id.metric_border, palette.outline)
                setTextViewText(R.id.metric_title, title)
                setTextColor(R.id.metric_title, palette.onSurfaceVariant)
                setTextViewText(R.id.metric_value, value)
                setTextColor(R.id.metric_value, palette.onSurface)
                setTextViewText(R.id.metric_subtitle, subtitle)
                setTextColor(R.id.metric_subtitle, palette.onSurfaceVariant)
                if (progress == null) {
                    setViewVisibility(R.id.metric_ring_image, View.GONE)
                    setTextViewTextSize(R.id.metric_value, TypedValue.COMPLEX_UNIT_SP, 24f)
                } else {
                    setViewVisibility(R.id.metric_ring_image, View.VISIBLE)
                    setImageViewBitmap(
                        R.id.metric_ring_image,
                        ringBitmap(progress, palette.surfaceAlt, palette.accent),
                    )
                    setTextViewTextSize(R.id.metric_value, TypedValue.COMPLEX_UNIT_SP, 18f)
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
        val palette = EphemeronWidgetPalette.from(widgetData, "habit_heatmap")
        val title = widgetData.getString("habit_heatmap_title", null) ?: "Heatmap"
        val subtitle = widgetData.getString("habit_heatmap_subtitle", null)
            ?: widgetData.getString("habit_heatmap_body", null)
            ?: ""
        val cells = widgetData.getString("habit_heatmap_cells", null) ?: ""
        val uri = "ephemeron://widget/habits"

        appWidgetIds.forEach { widgetId ->
            val views = RemoteViews(context.packageName, R.layout.ephemeron_habits_heatmap_widget).apply {
                tint(R.id.habits_heatmap_bg, palette.bg)
                tint(R.id.habits_heatmap_border, palette.outline)
                setTextViewText(R.id.habits_heatmap_title, title)
                setTextColor(R.id.habits_heatmap_title, palette.onSurface)
                setTextViewText(R.id.habits_heatmap_subtitle, subtitle)
                setTextColor(R.id.habits_heatmap_subtitle, palette.onSurfaceVariant)
                for (i in 0 until 84) {
                    val cellId = context.resources.getIdentifier("heat_cell_" + i, "id", context.packageName)
                    if (cellId != 0) {
                        val done = i < cells.length && cells[i] == '1'
                        tint(cellId, if (done) palette.accent else palette.surfaceAlt)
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
