package com.spotnik.ephemeron

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.net.Uri
import es.antonborri.home_widget.HomeWidgetBackgroundReceiver

/** Handles fill-in intents from collection widget rows/toggles. */
class WidgetCollectionActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val uri = intent.data ?: return
        when (uri.host) {
            "toggle" -> {
                HomeWidgetBackgroundReceiver().onReceive(context, intent)
            }
            "open" -> {
                val target = uri.pathSegments?.firstOrNull() ?: return
                val launch = Intent(context, MainActivity::class.java).apply {
                    data = Uri.parse("ephemeron://widget/$target")
                    flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                        Intent.FLAG_ACTIVITY_CLEAR_TOP or
                        Intent.FLAG_ACTIVITY_SINGLE_TOP
                }
                context.startActivity(launch)
            }
        }
    }

    companion object {
        fun templatePendingIntent(context: Context): PendingIntent {
            val intent = Intent(context, WidgetCollectionActionReceiver::class.java)
            val mutableFlag = if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.S) {
                PendingIntent.FLAG_MUTABLE
            } else {
                0
            }
            return PendingIntent.getBroadcast(
                context,
                0,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or mutableFlag,
            )
        }
    }
}
