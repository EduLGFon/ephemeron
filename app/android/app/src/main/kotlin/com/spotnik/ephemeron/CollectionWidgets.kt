package com.spotnik.ephemeron

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.SharedPreferences
import android.view.View
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetProvider
import org.json.JSONArray

/** Base for scrollable (collection) home-screen widgets.
 * NOTE: setRemoteAdapter(Intent)/notifyAppWidgetViewDataChanged are deprecated
 * on API 31+, but remain the only APIs available below API 31, so they are
 * kept with Suppress rather than branching on SDK level. */

@Suppress("DEPRECATION")
abstract class CollectionWidgetProvider(private val type: String) : HomeWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences,
    ) {
        val palette = EphemeronWidgetPalette.from(widgetData, type)
        val openUri = openUriFor(type)
        appWidgetIds.forEach { id ->
            val views = RemoteViews(context.packageName, R.layout.ephemeron_collection_widget).apply {
                val title = widgetData.getString(type + "_title", null) ?: type
                tint(R.id.collection_panel_bg, palette.bg)
                tint(R.id.collection_panel_border, palette.outline)
                setTextViewText(R.id.collection_title, title)
                setTextColor(R.id.collection_title, palette.onSurface)
                setTextViewText(R.id.collection_empty, context.getString(R.string.collection_widget_empty))
                setTextColor(R.id.collection_empty, palette.onSurfaceVariant)
                val click = if (openUri != null) {
                    EphemeronWidgetTheme.launch(context, openUri)
                } else {
                    EphemeronWidgetTheme.launchApp(context)
                }
                setOnClickPendingIntent(R.id.collection_root, click)
                setOnClickPendingIntent(R.id.collection_title, click)
                val collectionType = type
                val svc = android.content.Intent(context, EphemeronRemoteViewsService::class.java).apply {
                    putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id)
                    putExtra("type", collectionType)
                    data = android.net.Uri.parse("ephemeron://widget-collection/" + collectionType + "/" + id)
                }
                setRemoteAdapter(R.id.collection_list, svc)
                setEmptyView(R.id.collection_list, R.id.collection_empty)
                setPendingIntentTemplate(R.id.collection_list, WidgetCollectionActionReceiver.templatePendingIntent(context))
            }
            appWidgetManager.updateAppWidget(id, views)
            appWidgetManager.notifyAppWidgetViewDataChanged(id, R.id.collection_list)
        }
    }

    companion object {
        internal fun openUriFor(type: String): String? = when (type) {
            "habits_today_collection" -> "ephemeron://widget/habits"
            "pending_tasks_collection" -> "ephemeron://widget/tasks"
            "day_agenda_collection" -> "ephemeron://widget/calendar"
            else -> null
        }
    }
}

@Suppress("DEPRECATION")
class PendingTasksCollectionProvider : CollectionWidgetProvider("pending_tasks_collection")
@Suppress("DEPRECATION")
class DayAgendaCollectionProvider : CollectionWidgetProvider("day_agenda_collection")
@Suppress("DEPRECATION")
class RecentNotesCollectionProvider : CollectionWidgetProvider("recent_notes_collection")
@Suppress("DEPRECATION")
class CountdownsCollectionProvider : CollectionWidgetProvider("all_countdowns_collection")
@Suppress("DEPRECATION")
class HabitsTodayCollectionProvider : CollectionWidgetProvider("habits_today_collection")

class EphemeronRemoteViewsService : android.widget.RemoteViewsService() {
    override fun onGetViewFactory(intent: android.content.Intent): RemoteViewsFactory {
        val type = intent.data
            ?.takeIf { it.scheme == "ephemeron" && it.host == "widget-collection" }
            ?.pathSegments
            ?.firstOrNull()
            ?: intent.getStringExtra("type")
            ?: "pending_tasks_collection"
        return EphemeronRemoteViewsFactory(applicationContext, type)
    }
}

class EphemeronRemoteViewsFactory(
    private val context: Context,
    private val type: String,
) : android.widget.RemoteViewsService.RemoteViewsFactory {
    private data class Item(val id: String, val title: String, val done: Boolean)

    private val items = mutableListOf<Item>()
    private var theme: String? = null
    private var palette: EphemeronWidgetPalette = EphemeronWidgetPalette.from(
        context.getSharedPreferences("HomeWidgetPreferences", Context.MODE_PRIVATE),
        type,
    )

    override fun onCreate() {}
    override fun onDataSetChanged() {
        items.clear()
        val prefs = context.getSharedPreferences("HomeWidgetPreferences", Context.MODE_PRIVATE)
        theme = prefs.getString(type + "_theme", null)
        palette = EphemeronWidgetPalette.from(prefs, type)
        val raw = prefs.getString(type + "_items", "[]")
        try {
            val arr = JSONArray(raw)
            for (i in 0 until arr.length()) {
                val o = arr.optJSONObject(i)
                if (o != null) {
                    val id = o.optString("id")
                    val title = o.optString("title")
                    val doneRaw = o.optString("done")
                    val done = doneRaw == "1" || doneRaw == "true"
                    items.add(Item(id, title, done))
                } else {
                    items.add(Item("", arr.optString(i), false))
                }
            }
        } catch (_: Exception) {
        }
    }
    override fun onDestroy() { items.clear() }
    override fun getCount(): Int = items.size
    override fun getViewAt(position: Int): RemoteViews {
        val views = RemoteViews(context.packageName, R.layout.ephemeron_collection_item)
        val item = items.getOrElse(position) { Item("", "", false) }
        val kind = when (type) {
            "pending_tasks_collection" -> "task"
            "habits_today_collection" -> "habit"
            else -> ""
        }
        views.tint(R.id.collection_item_bg, palette.surfaceAlt)
        views.setTextViewText(R.id.collection_item_text, item.title)
        views.setTextColor(R.id.collection_item_text, if (item.done) palette.onSurfaceVariant else palette.onSurface)

        if (item.done) {
            views.setImageViewResource(R.id.collection_item_check_bg, R.drawable.widget_circle)
            views.tint(R.id.collection_item_check_bg, palette.accent)
            views.setTextViewText(R.id.collection_item_check, "✓")
            views.setTextColor(R.id.collection_item_check, palette.onAccent)
        } else {
            views.setImageViewResource(R.id.collection_item_check_bg, R.drawable.widget_circle_stroke)
            views.tint(R.id.collection_item_check_bg, palette.outline)
            views.setTextViewText(R.id.collection_item_check, "")
            views.setTextColor(R.id.collection_item_check, palette.onSurfaceVariant)
        }

        val openAction = when (type) {
            "habits_today_collection" -> "habits"
            "pending_tasks_collection" -> "tasks"
            "day_agenda_collection" -> "calendar"
            else -> null
        }
        if (openAction != null) {
            val fillIn = android.content.Intent().apply {
                data = android.net.Uri.parse("ephemeron://open/" + openAction)
            }
            views.setOnClickFillInIntent(R.id.collection_item_text, fillIn)
        }
        if (kind.isNotEmpty() && item.id.isNotEmpty()) {
            views.setViewVisibility(R.id.collection_item_toggle_frame, View.VISIBLE)
            views.setViewVisibility(R.id.collection_item_toggle, View.VISIBLE)
            views.setTextViewText(R.id.collection_item_toggle, if (item.done) "Undo" else "Done")
            if (item.done) {
                views.tint(R.id.collection_item_toggle_bg, palette.outline)
                views.setTextColor(R.id.collection_item_toggle, palette.onSurfaceVariant)
            } else {
                views.tint(R.id.collection_item_toggle_bg, palette.accent)
                views.setTextColor(R.id.collection_item_toggle, palette.onAccent)
            }
            val toggleFillIn = android.content.Intent().apply {
                data = android.net.Uri.parse("ephemeron://toggle/" + kind + "/" + item.id)
            }
            views.setOnClickFillInIntent(R.id.collection_item_toggle, toggleFillIn)
        } else {
            views.setViewVisibility(R.id.collection_item_toggle_frame, View.GONE)
        }
        return views
    }
    override fun getLoadingView(): RemoteViews? = null
    override fun getViewTypeCount(): Int = 1
    override fun getItemId(position: Int): Long = position.toLong()
    override fun hasStableIds(): Boolean = false
}
