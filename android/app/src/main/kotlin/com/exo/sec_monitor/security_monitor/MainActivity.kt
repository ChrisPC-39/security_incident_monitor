package com.exo.sec_monitor.security_monitor

import android.appwidget.AppWidgetManager
import android.content.ComponentName
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {

    override fun onResume() {
        super.onResume()

        val prefs = getSharedPreferences(SecurityWidgetProvider.PREFS_NAME, MODE_PRIVATE)

        // Record the newest finding date the user has now seen.
        // RefreshWorker compares future fetches against this value:
        //   - same newest date → stay quiet (user already saw those findings)
        //   - newer date → alert (a new finding arrived since last open)
        val newestDateMs = prefs.getLong("widget_newest_date_ms", 0L)

        prefs.edit()
            .putLong("last_seen_newest_date_ms", newestDateMs)
            .putBoolean("widget_has_new", false)
            .apply()

        // Keep the hourly WorkManager job alive
        SecurityWidgetProvider.scheduleHourlyRefresh(this)

        // Redraw widget immediately — it will show "No issues" now
        val manager = AppWidgetManager.getInstance(this)
        val ids = manager.getAppWidgetIds(
            ComponentName(this, SecurityWidgetProvider::class.java)
        )
        if (ids.isNotEmpty()) {
            SecurityWidgetProvider().onUpdate(this, manager, ids)
        }
    }
}
