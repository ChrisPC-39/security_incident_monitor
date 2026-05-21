package com.exo.sec_monitor.security_monitor

import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import androidx.work.ListenableWorker
import androidx.work.Worker
import androidx.work.WorkerParameters
import com.google.android.gms.tasks.Tasks
import com.google.firebase.FirebaseApp
import com.google.firebase.Timestamp
import com.google.firebase.firestore.FirebaseFirestore
import com.google.firebase.firestore.Query
import com.google.firebase.firestore.Source
import java.util.Date

/**
 * Background worker that:
 *  1. Fetches findings from Firestore (last 7 days, server-only — no cache fallback)
 *  2. Compares the newest finding date against the newest date the user has seen
 *  3. Saves widget_has_new + widget_issue_count to SharedPreferences
 *  4. Triggers the widget to redraw
 *
 * Read-state logic:
 *   - widget_has_new  = newestFindingDate > last_seen_newest_date_ms
 *   - MainActivity resets last_seen_newest_date_ms = widget_newest_date_ms on every open
 *   - This means: the widget only alerts when a NEWER finding arrives than anything
 *     the user has previously seen. Opening the app silences it until new data comes in.
 *
 * Firestore collection: "findings"
 * Document shape: { repo, keyword, url, date: Timestamp, severity, snippet }
 */
class RefreshWorker(
    private val ctx: Context,
    params: WorkerParameters
) : Worker(ctx, params) {

    companion object {
        private const val SEVEN_DAYS_MS = 7L * 24 * 60 * 60 * 1000
    }

    override fun doWork(): ListenableWorker.Result {
        return try {
            if (FirebaseApp.getApps(ctx).isEmpty()) {
                FirebaseApp.initializeApp(ctx)
            }

            val firestore    = FirebaseFirestore.getInstance()
            val sevenDaysAgo = Timestamp(Date(System.currentTimeMillis() - SEVEN_DAYS_MS))

            // Source.SERVER: always fetch from Firestore directly.
            // If the network is unavailable, Tasks.await() will throw → we retry.
            // This prevents the SDK from silently returning stale cached data.
            val snapshot = Tasks.await(
                firestore.collection("findings")
                    .whereGreaterThan("date", sevenDaysAgo)
                    .orderBy("date", Query.Direction.DESCENDING)
                    .get(Source.SERVER)
            )

            val prefs = ctx.getSharedPreferences(SecurityWidgetProvider.PREFS_NAME, Context.MODE_PRIVATE)

            // Timestamp of the most recent finding in this fetch (0 if none)
            val newestDateMs: Long = if (!snapshot.isEmpty) {
                snapshot.documents[0].getTimestamp("date")?.toDate()?.time ?: 0L
            } else {
                0L
            }

            // The newest date the user already saw in the app (-1 = never opened app)
            val lastSeenMs = prefs.getLong("last_seen_newest_date_ms", -1L)

            // Alert if there's a finding newer than anything the user has seen.
            // lastSeenMs == -1 means the app was never opened → alert whenever
            // there are any findings at all.
            val hasNew = newestDateMs > 0L && newestDateMs > lastSeenMs

            prefs.edit()
                .putBoolean("widget_has_new",      hasNew)
                .putInt("widget_issue_count",       snapshot.size())
                .putLong("widget_newest_date_ms",   newestDateMs)
                .apply()

            // Redraw the widget with updated state
            val manager = AppWidgetManager.getInstance(ctx)
            val ids     = manager.getAppWidgetIds(
                ComponentName(ctx, SecurityWidgetProvider::class.java)
            )
            SecurityWidgetProvider().onUpdate(ctx, manager, ids)

            ListenableWorker.Result.success()
        } catch (e: Exception) {
            e.printStackTrace()
            // Network or Firestore error — WorkManager will retry with backoff
            ListenableWorker.Result.retry()
        }
    }
}
