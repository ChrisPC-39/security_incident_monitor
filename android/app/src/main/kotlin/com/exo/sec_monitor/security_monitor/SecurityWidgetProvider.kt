package com.exo.sec_monitor.security_monitor

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Color
import android.widget.RemoteViews
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import java.util.concurrent.TimeUnit

class SecurityWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        for (widgetId in appWidgetIds) {
            updateWidget(context, appWidgetManager, widgetId)
        }
    }

    override fun onEnabled(context: Context) {
        super.onEnabled(context)
        scheduleHourlyRefresh(context)
    }

    override fun onDisabled(context: Context) {
        super.onDisabled(context)
        WorkManager.getInstance(context).cancelUniqueWork(WORK_TAG)
    }

    companion object {
        const val WORK_TAG = "security_widget_hourly_refresh"
        const val PREFS_NAME = "security_widget_prefs"

        fun updateWidget(
            context: Context,
            appWidgetManager: AppWidgetManager,
            widgetId: Int
        ) {
            val views = RemoteViews(context.packageName, R.layout.security_widget_layout)
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

            val hasNew     = prefs.getBoolean("widget_has_new", false)
            val issueCount = prefs.getInt("widget_issue_count", 0)

            // ── Detect system night mode ──
            val isNight = (context.resources.configuration.uiMode
                    and Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES

            // ── Pick background drawable + text colours ──
            //
            //   Clear  light : #F2F2F2 bg  / #1C1C1E text  / #661C1C1E refresh
            //   Clear  dark  : #2C2C2E bg  / #EBEBF5 text  / #66EBEBF5 refresh
            //   Alert  light : #FEF2D6 bg  / #7C5000 text  / #667C5000 refresh
            //   Alert  dark  : #2E1E00 bg  / #F5C069 text  / #66F5C069 refresh

            data class Theme(val bgRes: Int, val textColor: Int, val refreshColor: Int)

            val theme: Theme = when {
                hasNew && isNight -> Theme(
                    bgRes        = R.drawable.widget_bg_alert_dark,
                    textColor    = Color.parseColor("#F5C069"),
                    refreshColor = Color.parseColor("#88F5C069")
                )
                hasNew -> Theme(
                    bgRes        = R.drawable.widget_bg_alert_light,
                    textColor    = Color.parseColor("#7C5000"),
                    refreshColor = Color.parseColor("#887C5000")
                )
                isNight -> Theme(
                    bgRes        = R.drawable.widget_bg_clear_dark,
                    textColor    = Color.parseColor("#EBEBF5"),
                    refreshColor = Color.parseColor("#66EBEBF5")
                )
                else -> Theme(
                    bgRes        = R.drawable.widget_bg_clear_light,
                    textColor    = Color.parseColor("#1C1C1E"),
                    refreshColor = Color.parseColor("#661C1C1E")
                )
            }

            // ── Status text ──
            val statusText = when {
                hasNew && issueCount == 1 -> "1 issue found"
                hasNew && issueCount > 1  -> "$issueCount issues found"
                else                      -> "No issues"
            }

            views.setInt(R.id.widget_root, "setBackgroundResource", theme.bgRes)
            views.setTextViewText(R.id.widget_status_text, statusText)
            views.setTextColor(R.id.widget_status_text, theme.textColor)
            views.setTextColor(R.id.widget_refresh_button, theme.refreshColor)

            // ── Tap widget body → open app ──
            val launchIntent = context.packageManager
                .getLaunchIntentForPackage(context.packageName)
                ?.apply { flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP }
            if (launchIntent != null) {
                val pending = PendingIntent.getActivity(
                    context, 1, launchIntent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                )
                views.setOnClickPendingIntent(R.id.widget_root, pending)
            }

            // ── Tap ↺ → one-time background refresh ──
            val refreshIntent = Intent(RefreshWidgetReceiver.ACTION_REFRESH).apply {
                component = ComponentName(context, RefreshWidgetReceiver::class.java)
            }
            val refreshPending = PendingIntent.getBroadcast(
                context, 0, refreshIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            views.setOnClickPendingIntent(R.id.widget_refresh_button, refreshPending)

            appWidgetManager.updateAppWidget(widgetId, views)
        }

        fun scheduleHourlyRefresh(context: Context) {
            val request = PeriodicWorkRequestBuilder<RefreshWorker>(1, TimeUnit.HOURS)
                .setConstraints(
                    Constraints.Builder()
                        .setRequiredNetworkType(NetworkType.CONNECTED)
                        .build()
                )
                .build()
            WorkManager.getInstance(context).enqueueUniquePeriodicWork(
                WORK_TAG,
                ExistingPeriodicWorkPolicy.KEEP,
                request
            )
        }
    }
}
