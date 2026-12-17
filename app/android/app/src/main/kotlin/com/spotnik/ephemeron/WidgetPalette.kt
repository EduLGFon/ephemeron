package com.spotnik.ephemeron

import android.content.SharedPreferences
import android.graphics.Color

internal data class EphemeronWidgetPalette(
    val bg: Int,
    val surfaceAlt: Int,
    val onSurface: Int,
    val onSurfaceVariant: Int,
    val outline: Int,
    val accent: Int,
    val onAccent: Int,
    val accentSoft: Int,
    val isDark: Boolean,
) {
    companion object {
        fun from(widgetData: SharedPreferences, prefix: String): EphemeronWidgetPalette {
            val legacy = legacy(widgetData.getString(prefix + "_theme", null))
            return EphemeronWidgetPalette(
                bg = readColor(widgetData, prefix + "_bg") ?: legacy.bg,
                surfaceAlt = readColor(widgetData, prefix + "_surface_alt") ?: legacy.surfaceAlt,
                onSurface = readColor(widgetData, prefix + "_on_surface") ?: legacy.onSurface,
                onSurfaceVariant = readColor(widgetData, prefix + "_on_surface_variant") ?: legacy.onSurfaceVariant,
                outline = readColor(widgetData, prefix + "_outline") ?: legacy.outline,
                accent = readColor(widgetData, prefix + "_accent") ?: legacy.accent,
                onAccent = readColor(widgetData, prefix + "_on_accent") ?: legacy.onAccent,
                accentSoft = readColor(widgetData, prefix + "_accent_soft") ?: legacy.accentSoft,
                isDark = widgetData.getString(prefix + "_is_dark", null)?.let { it == "1" } ?: legacy.isDark,
            )
        }

        private fun legacy(theme: String?): EphemeronWidgetPalette = when (theme) {
            "dark" -> EphemeronWidgetPalette(
                bg = p("#FF111110"),
                surfaceAlt = p("#FF242322"),
                onSurface = p("#FFF3F0EC"),
                onSurfaceVariant = p("#FFB9B2A9"),
                outline = p("#FF2B2926"),
                accent = p("#FFC2410C"),
                onAccent = p("#FFFFFFFF"),
                accentSoft = p("#26C2410C"),
                isDark = true,
            )
            "transparent" -> EphemeronWidgetPalette(
                bg = p("#00000000"),
                surfaceAlt = p("#CCFAF9F7"),
                onSurface = p("#FF1B1917"),
                onSurfaceVariant = p("#FF5C554E"),
                outline = p("#3D000000"),
                accent = p("#FFC2410C"),
                onAccent = p("#FFFFFFFF"),
                accentSoft = p("#26C2410C"),
                isDark = false,
            )
            else -> EphemeronWidgetPalette(
                bg = p("#FFFAF9F7"),
                surfaceAlt = p("#FFF1EEEA"),
                onSurface = p("#FF1B1917"),
                onSurfaceVariant = p("#FF5C554E"),
                outline = p("#FFE2DED8"),
                accent = p("#FFC2410C"),
                onAccent = p("#FFFFFFFF"),
                accentSoft = p("#26C2410C"),
                isDark = false,
            )
        }

        private fun readColor(widgetData: SharedPreferences, key: String): Int? {
            val raw = widgetData.getString(key, null) ?: return null
            return parseColor(raw)
        }

        internal fun parseColor(raw: String): Int? {
            return try {
                val value = raw.trim()
                if (value.isEmpty()) return null
                val hex = if (value.startsWith("#")) value else "#$value"
                when (hex.length) {
                    7 -> Color.parseColor(hex)
                    9 -> Color.parseColor(hex)
                    else -> null
                }
            } catch (_: Throwable) {
                null
            }
        }

        private fun p(hex: String): Int = Color.parseColor(hex)
    }
}
