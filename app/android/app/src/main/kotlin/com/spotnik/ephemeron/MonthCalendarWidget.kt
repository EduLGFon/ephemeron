package com.spotnik.ephemeron

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.content.res.Configuration
import android.app.PendingIntent
import android.graphics.Color
import android.net.Uri
import android.view.View
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetProvider
import org.json.JSONArray
import org.json.JSONObject
import java.util.Calendar
import java.util.Locale

class MonthCalendarWidgetProvider : HomeWidgetProvider() {
    companion object {
        private val MONTH_NAMES = arrayOf(
            "January", "February", "March", "April", "May", "June",
            "July", "August", "September", "October", "November", "December",
        )
        private val WEEKDAY_LETTERS = arrayOf("M", "T", "W", "T", "F", "S", "S")
    }

    override fun onAppWidgetOptionsChanged(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetId: Int,
        newOptions: android.os.Bundle,
    ) {
        val prefs = context.getSharedPreferences("HomeWidgetPreferences", Context.MODE_PRIVATE)
        onUpdate(context, appWidgetManager, intArrayOf(appWidgetId), prefs)
    }

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences,
    ) {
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
        val now = Calendar.getInstance()
        if (year == null || month == null || year !in 1970..2100 || month !in 1..12) {
            year = now.get(Calendar.YEAR)
            month = now.get(Calendar.MONTH) + 1
        }

        val firstDay = (widgetData.getString("month_calendar_first_day", null)?.toIntOrNull() ?: 1).coerceIn(1, 7)
        val todayKey = widgetData.getString("month_calendar_today_key", null)
            ?: String.format(Locale.US, "%04d-%02d-%02d", now.get(Calendar.YEAR), now.get(Calendar.MONTH) + 1, now.get(Calendar.DAY_OF_MONTH))
        val monthKey = widgetData.getString("month_calendar_month_key", null)
            ?: String.format(Locale.US, "%04d-%02d", year, month)
        val palette = EphemeronWidgetPalette.from(widgetData, "month_calendar")
        val title = widgetData.getString("month_calendar_title", null)
            ?: widgetData.getString("month_calendar_body", null)
            ?: "${MONTH_NAMES[month - 1]} $year"

        val daysJson = widgetData.getString("month_calendar_days", null)
        val daysObj = try { if (daysJson != null) JSONObject(daysJson) else JSONObject() } catch (_: Throwable) { JSONObject() }

        // Grid dates
        val cal = Calendar.getInstance()
        cal.set(year, month - 1, 1)
        val isoFirst = ((cal.get(Calendar.DAY_OF_WEEK) + 5) % 7) + 1
        val leading = (isoFirst - firstDay + 7) % 7
        val gridStart = Calendar.getInstance()
        gridStart.set(year, month - 1, 1)
        gridStart.add(Calendar.DATE, -leading)

        val cells = mutableListOf<Triple<String, Int, Boolean>>() // dateKey, dayOfMonth, inMonth
        for (i in 0 until 42) {
            val c = gridStart.clone() as Calendar
            c.add(Calendar.DATE, i)
            val dk = String.format(Locale.US, "%04d-%02d-%02d", c.get(Calendar.YEAR), c.get(Calendar.MONTH) + 1, c.get(Calendar.DAY_OF_MONTH))
            val inMonth = c.get(Calendar.YEAR) == year && c.get(Calendar.MONTH) + 1 == month
            cells.add(Triple(dk, c.get(Calendar.DAY_OF_MONTH), inMonth))
        }

        val firstInMonthKey = cells.firstOrNull { it.third }?.first ?: cells[0].first

        // selected key validation
        var selectedKey = widgetData.getString("month_calendar_selected_key", null)
        val validSelected = selectedKey != null && Regex("\\d{4}-\\d{2}-\\d{2}").matches(selectedKey!!) &&
            (monthKey == null || selectedKey!!.startsWith(monthKey + "-"))
        if (!validSelected) {
            selectedKey = if (todayKey.startsWith(monthKey + "-")) todayKey else firstInMonthKey
        }

        appWidgetIds.forEach { widgetId ->
            val heightDp = run {
                val opts = appWidgetManager.getAppWidgetOptions(widgetId)
                val isLandscape =
                    context.resources.configuration.orientation == Configuration.ORIENTATION_LANDSCAPE
                val h = opts.getInt(
                    if (isLandscape) AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT
                    else AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT,
                    0,
                )
                if (h <= 0) 320 else h
            }
            val slots = when {
                heightDp >= 300 -> 2
                heightDp >= 210 -> 1
                else -> 0
            }
            val showAgenda = heightDp >= 290

            val views = RemoteViews(context.packageName, R.layout.ephemeron_month_calendar_widget).apply {
                // palette
                tint(R.id.month_bg, palette.bg)
                tint(R.id.month_border, palette.outline)
                fill(R.id.month_root, Color.TRANSPARENT)
                setTextColor(R.id.month_title, palette.onSurface)
                // prev/next arrows
                setTextColor(R.id.month_prev, palette.onSurfaceVariant)
                setTextColor(R.id.month_next, palette.onSurfaceVariant)
                // today chip
                tint(R.id.month_today_bg, palette.accentSoft)
                setTextColor(R.id.month_today, palette.accent)

                setTextViewText(R.id.month_title, title)
                setContentDescription(R.id.month_prev, "Previous month")
                setContentDescription(R.id.month_next, "Next month")
                setOnClickPendingIntent(R.id.month_prev, EphemeronWidgetTheme.launch(context, "ephemeron://widget/month/prev"))
                setOnClickPendingIntent(R.id.month_next, EphemeronWidgetTheme.launch(context, "ephemeron://widget/month/next"))
                setOnClickPendingIntent(R.id.month_title, EphemeronWidgetTheme.launch(context, "ephemeron://widget/month/today"))
                setOnClickPendingIntent(R.id.month_today, EphemeronWidgetTheme.launch(context, "ephemeron://widget/month/today"))
                setOnClickPendingIntent(R.id.month_today_bg, EphemeronWidgetTheme.launch(context, "ephemeron://widget/month/today"))

                // weekday labels rotate
                for (i in 0 until 7) {
                    val idx = (firstDay - 1 + i) % 7
                    val viewId = context.resources.getIdentifier("month_weekday_$i", "id", context.packageName)
                    setTextViewText(viewId, WEEKDAY_LETTERS[idx])
                    setTextColor(viewId, palette.onSurfaceVariant)
                }

                // cells
                for (i in 0 until 42) {
                    val (dateKey, dayNum, inMonth) = cells[i]
                    val cellBgId = context.resources.getIdentifier("month_cell_bg_$i", "id", context.packageName)
                    val circleId = context.resources.getIdentifier("month_day_circle_$i", "id", context.packageName)
                    val dayId = context.resources.getIdentifier("month_day_$i", "id", context.packageName)
                    val pill1Id = context.resources.getIdentifier("month_pill1_$i", "id", context.packageName)
                    val pill1BarId = context.resources.getIdentifier("month_pill1_bar_$i", "id", context.packageName)
                    val pill1TextId = context.resources.getIdentifier("month_pill1_text_$i", "id", context.packageName)
                    val pill2Id = context.resources.getIdentifier("month_pill2_$i", "id", context.packageName)
                    val pill2BarId = context.resources.getIdentifier("month_pill2_bar_$i", "id", context.packageName)
                    val pill2TextId = context.resources.getIdentifier("month_pill2_text_$i", "id", context.packageName)
                    val moreId = context.resources.getIdentifier("month_more_$i", "id", context.packageName)

                    val isToday = dateKey == todayKey
                    val isSelected = dateKey == selectedKey

                    // cell bg selected
                    if (isSelected) {
                        setViewVisibility(cellBgId, View.VISIBLE)
                        tint(cellBgId, palette.accentSoft)
                    } else {
                        setViewVisibility(cellBgId, View.GONE)
                    }
                    // day circle today
                    if (isToday) {
                        setViewVisibility(circleId, View.VISIBLE)
                        tint(circleId, palette.accent)
                    } else {
                        setViewVisibility(circleId, View.GONE)
                    }
                    setTextViewText(dayId, dayNum.toString())
                    val dayColor = when {
                        isToday -> palette.onAccent
                        !inMonth -> palette.onSurfaceVariant
                        else -> palette.onSurface
                    }
                    setTextColor(dayId, dayColor)

                    // parse items
                    val cellObj = daysObj.optJSONObject(dateKey)
                    val eventsArr = cellObj?.optJSONArray("events") ?: JSONArray()
                    val habitsArr = cellObj?.optJSONArray("habits") ?: JSONArray()

                    data class Item(val title: String, val color: Int, val time: String, val isHabit: Boolean, val done: Boolean, val skipped: Boolean)
                    val items = mutableListOf<Item>()
                    for (e in 0 until eventsArr.length()) {
                        val o = eventsArr.optJSONObject(e) ?: continue
                        val colorStr = o.optString("color", "")
                        val colorInt = EphemeronWidgetPalette.parseColor(colorStr) ?: palette.accent
                        items.add(Item(o.optString("title", ""), colorInt, o.optString("time", ""), false, false, false))
                    }
                    for (h in 0 until habitsArr.length()) {
                        val o = habitsArr.optJSONObject(h) ?: continue
                        val done = o.optBoolean("done", false)
                        val skipped = o.optBoolean("skipped", false)
                        val stripe = if (done) palette.accent else if (skipped) palette.onSurfaceVariant else palette.onSurfaceVariant
                        val prefix = when {
                            done -> "\u2713 "
                            skipped -> "\u2013 "
                            else -> "\u25cb "
                        }
                        items.add(Item(prefix + o.optString("name", ""), stripe, "", true, done, skipped))
                    }

                    // hide pills/more
                    setViewVisibility(pill1Id, View.GONE)
                    setViewVisibility(pill2Id, View.GONE)
                    setViewVisibility(moreId, View.GONE)

                    if (slots > 0 && items.isNotEmpty()) {
                        val shownCount = if (items.size <= slots) items.size else if (slots >= 2) slots - 1 else 1
                        // slot 0
                        if (shownCount >= 1) {
                            val it = items[0]
                            setViewVisibility(pill1Id, View.VISIBLE)
                            tint(pill1BarId, it.color)
                            setTextViewText(pill1TextId, it.title)
                            setTextColor(pill1TextId, palette.onSurface)
                        }
                        if (shownCount >= 2) {
                            val it = items[1]
                            setViewVisibility(pill2Id, View.VISIBLE)
                            tint(pill2BarId, it.color)
                            setTextViewText(pill2TextId, it.title)
                            setTextColor(pill2TextId, palette.onSurface)
                        }
                        if (items.size > shownCount) {
                            setViewVisibility(moreId, View.VISIBLE)
                            setTextViewText(moreId, "+${items.size - shownCount} more")
                            setTextColor(moreId, palette.onSurfaceVariant)
                        }
                    }

                    setContentDescription(dayId, "$dateKey, ${eventsArr.length()} events")

                    // day cell click broadcast
                    val pi = if (inMonth) {
                        val intent = Intent(context, MonthWidgetActionReceiver::class.java).apply {
                            data = Uri.parse("ephemeron://widget-select/month/$dateKey")
                        }
                        PendingIntent.getBroadcast(
                            context,
                            dateKey.hashCode(),
                            intent,
                            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                        )
                    } else {
                        EphemeronWidgetTheme.launch(context, "ephemeron://widget/month/day/$dateKey")
                    }
                    setOnClickPendingIntent(dayId, pi)
                    for (vid in listOf(pill1Id, pill1BarId, pill1TextId, pill2Id, pill2BarId, pill2TextId, moreId)) {
                        setOnClickPendingIntent(vid, pi)
                    }
                    val cellContainerId = context.resources.getIdentifier("month_cell_$i", "id", context.packageName)
                    if (cellContainerId != 0) {
                        setOnClickPendingIntent(cellContainerId, pi)
                        setContentDescription(cellContainerId, "$dateKey, ${eventsArr.length()} events")
                    }
                }

                // agenda
                tint(R.id.month_agenda_divider, palette.outline)
                if (showAgenda) {
                    setViewVisibility(R.id.month_agenda, View.VISIBLE)
                    // selected day data
                    val selObj = if (selectedKey != null) daysObj.optJSONObject(selectedKey) else null
                    val selEvents = selObj?.optJSONArray("events") ?: JSONArray()
                    val selHabits = selObj?.optJSONArray("habits") ?: JSONArray()

                    // header
                    val calSel = Calendar.getInstance()
                    val parts = selectedKey?.split("-")
                    if (parts != null && parts.size == 3) {
                        calSel.set(parts[0].toInt(), parts[1].toInt() - 1, parts[2].toInt())
                    }
                    val dow = calSel.getDisplayName(Calendar.DAY_OF_WEEK, Calendar.SHORT, Locale.getDefault()) ?: ""
                    val mon = calSel.getDisplayName(Calendar.MONTH, Calendar.SHORT, Locale.getDefault()) ?: ""
                    val dayN = calSel.get(Calendar.DAY_OF_MONTH)
                    val totalItems = selEvents.length() + selHabits.length()
                    val countText = when (totalItems) {
                        0 -> "No items"
                        1 -> "1 item"
                        else -> "$totalItems items"
                    }
                    setTextViewText(R.id.month_agenda_header, "$dow, $mon $dayN \u00b7 $countText")
                    setTextColor(R.id.month_agenda_header, palette.onSurface)

                    // agenda items: events then habits
                    data class AgItem(val title: String, val color: Int, val time: String)
                    val agItems = mutableListOf<AgItem>()
                    for (e in 0 until selEvents.length()) {
                        val o = selEvents.optJSONObject(e) ?: continue
                        val colorInt = EphemeronWidgetPalette.parseColor(o.optString("color", "")) ?: palette.accent
                        agItems.add(AgItem(o.optString("title", ""), colorInt, o.optString("time", "")))
                    }
                    for (h in 0 until selHabits.length()) {
                        val o = selHabits.optJSONObject(h) ?: continue
                        val done = o.optBoolean("done", false)
                        val skipped = o.optBoolean("skipped", false)
                        val prefix = when { done -> "\u2713 "; skipped -> "\u2013 "; else -> "\u25cb " }
                        val stripe = if (done) palette.accent else palette.onSurfaceVariant
                        agItems.add(AgItem(prefix + o.optString("name", ""), stripe, ""))
                    }

                    // row 1
                    if (agItems.size >= 1) {
                        val it = agItems[0]
                        setViewVisibility(R.id.month_agenda_row_1, View.VISIBLE)
                        tint(R.id.month_agenda_bar_1, it.color)
                        setTextViewText(R.id.month_agenda_time_1, it.time)
                        setTextColor(R.id.month_agenda_time_1, palette.onSurfaceVariant)
                        setTextViewText(R.id.month_agenda_title_1, it.title)
                        setTextColor(R.id.month_agenda_title_1, palette.onSurface)
                    } else {
                        setViewVisibility(R.id.month_agenda_row_1, View.GONE)
                    }
                    if (agItems.size >= 2) {
                        val it = agItems[1]
                        setViewVisibility(R.id.month_agenda_row_2, View.VISIBLE)
                        tint(R.id.month_agenda_bar_2, it.color)
                        setTextViewText(R.id.month_agenda_time_2, it.time)
                        setTextColor(R.id.month_agenda_time_2, palette.onSurfaceVariant)
                        setTextViewText(R.id.month_agenda_title_2, it.title)
                        setTextColor(R.id.month_agenda_title_2, palette.onSurface)
                    } else {
                        setViewVisibility(R.id.month_agenda_row_2, View.GONE)
                    }
                    if (agItems.isEmpty()) {
                        setViewVisibility(R.id.month_agenda_empty, View.VISIBLE)
                        setTextColor(R.id.month_agenda_empty, palette.onSurfaceVariant)
                    } else {
                        setViewVisibility(R.id.month_agenda_empty, View.GONE)
                    }

                    val openUri = "ephemeron://widget/month/day/$selectedKey"
                    setOnClickPendingIntent(R.id.month_agenda_header, EphemeronWidgetTheme.launch(context, openUri))
                    setOnClickPendingIntent(R.id.month_agenda_row_1, EphemeronWidgetTheme.launch(context, openUri))
                    setOnClickPendingIntent(R.id.month_agenda_row_2, EphemeronWidgetTheme.launch(context, openUri))
                } else {
                    setViewVisibility(R.id.month_agenda, View.GONE)
                    setViewVisibility(R.id.month_agenda_divider, View.GONE)
                }
            }
            appWidgetManager.updateAppWidget(widgetId, views)
        }
    }
}
