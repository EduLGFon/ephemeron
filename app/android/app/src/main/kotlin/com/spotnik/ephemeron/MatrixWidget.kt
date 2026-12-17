package com.spotnik.ephemeron

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.SharedPreferences
import android.graphics.Color
import android.view.View
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetProvider

/** Shared native matrix rendering for [MatrixWidgetProvider] and [MatrixCountsWidgetProvider]. */
abstract class EphemeronMatrixWidgetProvider(
    private val prefix: String,
    private val hideTasks: Boolean,
) : HomeWidgetProvider() {
    companion object {
        private val QUADRANT_ROOT_IDS = intArrayOf(R.id.q1_root, R.id.q2_root, R.id.q3_root, R.id.q4_root)
        private val QUADRANT_BG_IDS = intArrayOf(R.id.q1_bg, R.id.q2_bg, R.id.q3_bg, R.id.q4_bg)
        private val QUADRANT_BORDER_IDS = intArrayOf(R.id.q1_border, R.id.q2_border, R.id.q3_border, R.id.q4_border)
        private val TITLE_IDS = intArrayOf(R.id.q1_title, R.id.q2_title, R.id.q3_title, R.id.q4_title)
        private val COUNT_IDS = intArrayOf(R.id.q1_count, R.id.q2_count, R.id.q3_count, R.id.q4_count)
        private val TASK_IDS = intArrayOf(R.id.q1_tasks, R.id.q2_tasks, R.id.q3_tasks, R.id.q4_tasks)
        private val FALLBACK_TITLES = arrayOf("Max", "High", "Medium", "Low")
        private val PRIORITY_LIGHT = intArrayOf(
            Color.parseColor("#FFB71C1C"),
            Color.parseColor("#FF8D6E00"),
            Color.parseColor("#FF006064"),
            Color.parseColor("#FF616161"),
        )
        private val PRIORITY_DARK = intArrayOf(
            Color.parseColor("#FFEF9A9A"),
            Color.parseColor("#FFFFD54F"),
            Color.parseColor("#FF4DD0E1"),
            Color.parseColor("#FFBDBDBD"),
        )
    }

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences,
    ) {
        val palette = EphemeronWidgetPalette.from(widgetData, prefix)
        val title = widgetData.getString(prefix + "_title", null) ?: "Matrix"
        val unclassified = widgetData.getString(prefix + "_unclassified_count", null)
        val unclassifiedCount = unclassified?.toIntOrNull() ?: 0
        val mode = (widgetData.getString(prefix + "_mode", null) ?: "priority").lowercase()
        val modeLabel = if (mode == "auto") "AUTO" else "PRIORITY"
        val priorityColors = if (palette.isDark) PRIORITY_DARK else PRIORITY_LIGHT
        val uri = "ephemeron://widget/matrix"

        appWidgetIds.forEach { widgetId ->
            val views = RemoteViews(context.packageName, R.layout.ephemeron_matrix_widget).apply {
                tint(R.id.matrix_bg, palette.bg)
                tint(R.id.matrix_border, palette.outline)

                setTextViewText(R.id.matrix_title, title)
                setTextColor(R.id.matrix_title, palette.onSurface)

                if (unclassifiedCount > 0) {
                    setViewVisibility(R.id.matrix_subtitle, View.VISIBLE)
                    setTextViewText(R.id.matrix_subtitle, unclassifiedCount.toString() + " unclassified")
                } else {
                    setViewVisibility(R.id.matrix_subtitle, View.GONE)
                }
                setTextColor(R.id.matrix_subtitle, palette.onSurfaceVariant)

                setTextViewText(R.id.matrix_mode, modeLabel)
                setTextColor(R.id.matrix_mode, palette.accent)

                val launch = EphemeronWidgetTheme.launch(context, uri)
                setOnClickPendingIntent(R.id.matrix_root, launch)
                setOnClickPendingIntent(R.id.matrix_header, launch)

                for (i in 0..3) {
                    val q = i + 1
                    val qTitle = widgetData.getString(prefix + "_q" + q + "_title", null) ?: FALLBACK_TITLES[i]
                    val qCount = widgetData.getString(prefix + "_q" + q + "_count", null) ?: "0"
                    val qTasks = widgetData.getString(prefix + "_q" + q + "_tasks", null) ?: ""
                    val priorityColor = priorityColors[i]

                    tint(QUADRANT_BG_IDS[i], palette.surfaceAlt)
                    tint(QUADRANT_BORDER_IDS[i], priorityColor)

                    setTextViewText(TITLE_IDS[i], qTitle)
                    setTextColor(TITLE_IDS[i], priorityColor)

                    setTextViewText(COUNT_IDS[i], qCount)
                    setTextColor(COUNT_IDS[i], palette.onSurface)
                    setTextViewTextSize(COUNT_IDS[i], android.util.TypedValue.COMPLEX_UNIT_SP, if (hideTasks) 24f else 20f)

                    if (hideTasks) {
                        setViewVisibility(TASK_IDS[i], View.GONE)
                    } else {
                        setViewVisibility(TASK_IDS[i], View.VISIBLE)
                        setTextViewText(TASK_IDS[i], if (qTasks.isEmpty()) "Empty" else qTasks)
                        setTextColor(TASK_IDS[i], palette.onSurfaceVariant)
                    }

                    setCharSequence(QUADRANT_ROOT_IDS[i], "setContentDescription", "$qTitle, $qCount")
                    setOnClickPendingIntent(QUADRANT_ROOT_IDS[i], launch)
                }
            }
            appWidgetManager.updateAppWidget(widgetId, views)
        }
    }
}

class MatrixWidgetProvider : EphemeronMatrixWidgetProvider("matrix", hideTasks = false)
class MatrixCountsWidgetProvider : EphemeronMatrixWidgetProvider("matrix_counts", hideTasks = true)
