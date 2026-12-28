package com.spotnik.ephemeron

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.database.Cursor
import android.database.sqlite.SQLiteDatabase
import android.util.Log
import java.io.File
import java.util.UUID

data class AlarmIndexRow(
    val requestCode: Int,
    val fireAtUtc: Long,
    val title: String,
    val sourceType: String,
    val sourceId: String,
    val kind: String,
    val preset: String,
    val state: String,
    val body: String = "",
    val phase: String? = null,
)

object AlarmStore {
    private const val TAG = "EphemeronAlarmStore"
    private const val DB_FILE_NAME = "ephemeron_db.sqlite"
    private const val COLUMNS =
        "request_code, fire_at_utc, title, source_type, source_id, kind, preset, state, body, phase"

    // Drift's driftDatabase(name: 'ephemeron_db') stores <dir>/ephemeron_db.sqlite
    // in path_provider's documents dir (Android getDir("flutter", MODE_PRIVATE)),
    // with a fallback to support dir (context.filesDir). The old lookup used
    // context.getDatabasePath("ephemeron_db") (databases/, no .sqlite suffix), a
    // file that never existed, so every native mirror operation silently no-op'd.
    internal fun candidateDbFiles(context: Context): List<File> = listOf(
        File(context.getDir("flutter", Context.MODE_PRIVATE), DB_FILE_NAME),
        File(context.filesDir, DB_FILE_NAME),
        context.getDatabasePath(DB_FILE_NAME),
    )

    private fun dbFile(context: Context): File? =
        candidateDbFiles(context).firstOrNull { it.isFile }

    private fun openOrNull(context: Context, readOnly: Boolean): SQLiteDatabase? {
        val file = dbFile(context) ?: return null
        return try {
            val db = SQLiteDatabase.openDatabase(
                file.path, null,
                if (readOnly) SQLiteDatabase.OPEN_READONLY else SQLiteDatabase.OPEN_READWRITE,
            )
            try {
                // Drift holds short write transactions; without an explicit busy
                // timeout cross-connection updates fail immediately with SQLITE_BUSY.
                db.rawQuery("PRAGMA busy_timeout = 5000", null).use { }
            } catch (e: Exception) {
                Log.w(TAG, "busy_timeout pragma failed: " + e.javaClass.simpleName)
            }
            db
        } catch (e: Exception) {
            Log.w(TAG, "open failed (" + readOnly + "): " + e.javaClass.simpleName)
            null
        }
    }

    fun upsert(
        context: Context,
        requestCode: Int,
        fireAt: Long,
        title: String = "Alarm",
        preset: String = "notification",
        body: String? = null,
        sourceType: String = "",
        sourceId: String = "",
        kind: String = "alarm",
        phase: String? = null,
    ): Boolean {
        val db = openOrNull(context, false) ?: return false
        return try {
            db.beginTransaction()
            val values = ContentValues().apply {
                put("fire_at_utc", fireAt)
                put("state", "scheduled")
                put("title", title)
                put("preset", preset)
                put("kind", kind)
                if (body != null) put("body", body) else putNull("body")
                if (phase != null) put("phase", phase) else putNull("phase")
            }
            var existingId: String? = null
            db.rawQuery(
                "SELECT id FROM alarms_index WHERE request_code = ? LIMIT 1",
                arrayOf(requestCode.toString()),
            ).use { c -> if (c.moveToFirst()) existingId = c.getString(0) }
            val ok: Int
            if (existingId != null) {
                ok = db.update("alarms_index", values, "id = ?", arrayOf(existingId))
            } else {
                values.put("id", UUID.randomUUID().toString())
                values.put("request_code", requestCode)
                values.put("source_type", sourceType)
                values.put("source_id", sourceId)
                val rowId = db.insertWithOnConflict(
                    "alarms_index", null, values, SQLiteDatabase.CONFLICT_REPLACE,
                )
                ok = if (rowId >= 0) 1 else 0
            }
            db.setTransactionSuccessful()
            db.endTransaction()
            if (ok == 0) Log.w(TAG, "upsert affected 0 rows")
            ok > 0
        } catch (e: Exception) {
            try { if (db.inTransaction()) db.endTransaction() } catch (_: Exception) {}
            Log.w(TAG, "upsert failed: " + e.javaClass.simpleName)
            false
        } finally {
            try { db.close() } catch (_: Exception) {}
        }
    }

    fun setFireAtAndState(context: Context, requestCode: Int, fireAt: Long, state: String): Boolean {
        val db = openOrNull(context, false) ?: return false
        return try {
            val values = ContentValues().apply {
                put("fire_at_utc", fireAt)
                put("state", state)
            }
            db.update("alarms_index", values, "request_code = ?", arrayOf(requestCode.toString())) > 0
        } catch (e: Exception) {
            Log.w(TAG, "setFireAtAndState failed: " + e.javaClass.simpleName)
            false
        } finally {
            try { db.close() } catch (_: Exception) {}
        }
    }

    fun markState(context: Context, requestCode: Int, state: String): Boolean {
        val db = openOrNull(context, false) ?: return false
        return try {
            val values = ContentValues().apply { put("state", state) }
            val updated = db.update("alarms_index", values, "request_code = ?", arrayOf(requestCode.toString()))
            if (updated == 0) Log.w(TAG, "markState matched no row for state=$state")
            updated > 0
        } catch (e: Exception) {
            Log.w(TAG, "markState failed: " + e.javaClass.simpleName)
            false
        } finally {
            try { db.close() } catch (_: Exception) {}
        }
    }

    fun requestCodes(context: Context): List<Int> {
        val out = mutableListOf<Int>()
        val db = openOrNull(context, true) ?: return out
        try {
            db.rawQuery(
                "SELECT request_code FROM alarms_index WHERE state IN ('scheduled','snoozed') AND request_code IS NOT NULL",
                null,
            ).use { c ->
                while (c.moveToNext()) out.add(c.getInt(0))
            }
        } catch (e: Exception) {
            Log.w(TAG, "requestCodes failed: " + e.javaClass.simpleName)
        } finally {
            try { db.close() } catch (_: Exception) {}
        }
        return out
    }

    private fun rowFromCursor(c: Cursor): AlarmIndexRow = AlarmIndexRow(
        requestCode = c.getInt(0),
        fireAtUtc = c.getLong(1),
        title = c.getString(2) ?: "Alarm",
        sourceType = c.getString(3) ?: "",
        sourceId = c.getString(4) ?: "",
        kind = c.getString(5) ?: "alarm",
        preset = c.getString(6) ?: "notification",
        state = c.getString(7) ?: "scheduled",
        body = c.getString(8) ?: "",
        phase = if (c.isNull(9)) null else c.getString(9),
    )

    fun rowForRequestCode(context: Context, requestCode: Int): AlarmIndexRow? {
        val db = openOrNull(context, true) ?: return null
        try {
            db.rawQuery(
                "SELECT $COLUMNS FROM alarms_index WHERE request_code = ? ORDER BY (state = 'fired') DESC LIMIT 1",
                arrayOf(requestCode.toString()),
            ).use { c ->
                return if (c.moveToFirst()) rowFromCursor(c) else null
            }
        } catch (e: Exception) {
            Log.w(TAG, "rowForRequestCode failed: " + e.javaClass.simpleName)
            return null
        } finally {
            try { db.close() } catch (_: Exception) {}
        }
    }

    fun habitGoalAmount(context: Context, habitId: String): Double {
        val db = openOrNull(context, true) ?: return 0.0
        try {
            db.rawQuery(
                "SELECT goal_amount FROM habits WHERE id = ? LIMIT 1",
                arrayOf(habitId),
            ).use { c ->
                return if (c.moveToNext() && !c.isNull(0)) c.getDouble(0) else 0.0
            }
        } catch (e: Exception) {
            Log.w(TAG, "habitGoalAmount failed: " + e.javaClass.simpleName)
            return 0.0
        } finally {
            try { db.close() } catch (_: Exception) {}
        }
    }

    fun dueAlarms(context: Context, nowMs: Long): List<Triple<Int, Long, String>> {
        val out = mutableListOf<Triple<Int, Long, String>>()
        val db = openOrNull(context, true) ?: return out
        try {
            db.rawQuery(
                "SELECT request_code, fire_at_utc, title FROM alarms_index WHERE state IN ('scheduled','snoozed') AND fire_at_utc <= ?",
                arrayOf(nowMs.toString()),
            ).use { c ->
                while (c.moveToNext()) {
                    out.add(Triple(c.getInt(0), c.getLong(1), c.getString(2) ?: "Alarm"))
                }
            }
        } catch (e: Exception) {
            Log.w(TAG, "dueAlarms failed: " + e.javaClass.simpleName)
        } finally {
            try { db.close() } catch (_: Exception) {}
        }
        return out
    }

    fun scheduledRows(context: Context): List<AlarmIndexRow> {
        val out = mutableListOf<AlarmIndexRow>()
        val db = openOrNull(context, true) ?: return out
        try {
            db.rawQuery(
                "SELECT $COLUMNS FROM alarms_index WHERE state IN ('scheduled','snoozed') AND request_code IS NOT NULL",
                null,
            ).use { c ->
                while (c.moveToNext()) out.add(rowFromCursor(c))
            }
        } catch (e: Exception) {
            Log.w(TAG, "scheduledRows failed: " + e.javaClass.simpleName)
        } finally {
            try { db.close() } catch (_: Exception) {}
        }
        return out
    }

    fun rescheduleAll(context: Context) {
        val am = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val now = System.currentTimeMillis()
        for (row in scheduledRows(context)) {
            if (row.fireAtUtc <= now) {
                markState(context, row.requestCode, "missed")
                continue
            }
            try {
                val fullScreen = row.kind == "alarm" && AlarmPlugin.usesFullScreen(row.preset)
                val intent = PendingIntent.getBroadcast(
                    context, row.requestCode,
                    Intent(context, AlarmReceiver::class.java).apply {
                        AlarmPlugin.putAlarmExtras(
                            this, row.requestCode, row.title, row.preset, row.body,
                            row.kind, fullScreen, row.sourceType, row.sourceId, row.phase, row.fireAtUtc,
                        )
                    },
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                )
                AlarmPlugin.scheduleAlarmManager(
                    am, context, row.requestCode, row.fireAtUtc, fullScreen, intent,
                    row.title, row.sourceType, row.sourceId, row.kind, row.phase, row.fireAtUtc,
                )
            } catch (e: Exception) {
                Log.w(TAG, "rescheduleAll failed: " + e.javaClass.simpleName)
            }
        }
    }
}
