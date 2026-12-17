package com.spotnik.ephemeron

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
import android.widget.RemoteViews

internal fun RemoteViews.tint(viewId: Int, color: Int) {
    setInt(viewId, "setColorFilter", color)
}

internal fun RemoteViews.fill(viewId: Int, color: Int) {
    setInt(viewId, "setBackgroundColor", color)
}

internal fun ringBitmap(
    progress: Int,
    trackColor: Int,
    accentColor: Int,
    size: Int = 224,
    strokeFraction: Float = 0.1f,
): Bitmap {
    val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
    val canvas = Canvas(bitmap)
    val stroke = size * strokeFraction
    val inset = stroke / 2f
    val rect = RectF(inset, inset, size - inset, size - inset)
    val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = stroke
        strokeCap = Paint.Cap.ROUND
    }
    paint.color = trackColor
    canvas.drawArc(rect, -90f, 360f, false, paint)
    val clamped = progress.coerceIn(0, 100)
    if (clamped > 0) {
        paint.color = accentColor
        canvas.drawArc(rect, -90f, 360f * clamped / 100f, false, paint)
    }
    return bitmap
}
