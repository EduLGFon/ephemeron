package com.spotnik.ephemeron

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.SharedPreferences
import android.view.View
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetProvider

/** Shared native matrix rendering for [MatrixWidgetProvider] and [MatrixCountsWidgetProvider]. */
abstract class EphemeronMatrixWidgetProvider(
    private val prefix: String,
    private val hideTasks: Boolean,
) : HomeWidgetProvider() {
    companion object {
        private val QUADRANT_IDS = intArrayOf(R.id.matrix_q1, R.id.matrix_q2, R.id.matrix_q3, R.id.matrix_q4)
        private val TITLE_IDS = intArrayOf(R.id.matrix_q1_title, R.id.matrix_q2_title, R.id.matrix_q3_title, R.id.matrix_q4_title)
        private val COUNT_IDS = intArrayOf(R.id.matrix_q1_count, R.id.matrix_q2_count, R.id.matrix_q3_count, R.id.matrix_q4_count)
        private val TASK_IDS = intArrayOf(R.id.matrix_q1_tasks, R.id.matrix_q2_tasks, R.id.matrix_q3_tasks, R.id.matrix_q4_tasks)
        private val FALLBACK_TITLES = arrayOf("Max", "High", "Medium", "Low")
    }

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences,
    ) {
        val colors = EphemeronWidgetTheme.colors(widgetData.getString(prefix + "_theme", null))
        var title = widgetData.getString(prefix + "_title", null) ?: "Matrix"
        val unclassified = widgetData.getString(prefix + "_unclassified_count", null)
        if (!unclassified.isNullOrEmpty() && unclassified != "0") {
            title = title + " (" + unclassified + " unclassified)"
        }
        val uri = "ephemeron://widget/matrix"

        appWidgetIds.forEach { widgetId ->
            val views = RemoteViews(context.packageName, R.layout.ephemeron_matrix_widget).apply {
                setInt(R.id.matrix_root, "setBackgroundColor", colors.bg)
                setTextViewText(R.id.matrix_title, title)
                setTextColor(R.id.matrix_title, colors.text)
                setOnClickPendingIntent(R.id.matrix_root, EphemeronWidgetTheme.launch(context, uri))
                setOnClickPendingIntent(R.id.matrix_title, EphemeronWidgetTheme.launch(context, uri))
                for (i in 0..3) {
                    val q = i + 1
                    setTextViewText(TITLE_IDS[i], widgetData.getString(prefix + "_q" + q + "_title", null) ?: FALLBACK_TITLES[i])
                    setTextColor(TITLE_IDS[i], colors.text)
                    setTextViewText(COUNT_IDS[i], widgetData.getString(prefix + "_q" + q + "_count", null) ?: "0")
                    setTextColor(COUNT_IDS[i], colors.text)
                    setTextViewText(TASK_IDS[i], widgetData.getString(prefix + "_q" + q + "_tasks", null) ?: "")
                    setTextColor(TASK_IDS[i], colors.subtle)
                    setViewVisibility(TASK_IDS[i], if (hideTasks) View.GONE else View.VISIBLE)
                    setOnClickPendingIntent(QUADRANT_IDS[i], EphemeronWidgetTheme.launch(context, uri))
                }
            }
            appWidgetManager.updateAppWidget(widgetId, views)
        }
    }
}

class MatrixWidgetProvider : EphemeronMatrixWidgetProvider("matrix", hideTasks = false)
class MatrixCountsWidgetProvider : EphemeronMatrixWidgetProvider("matrix_counts", hideTasks = true)
