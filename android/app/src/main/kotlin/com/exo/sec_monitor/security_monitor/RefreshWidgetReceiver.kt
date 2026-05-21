package com.exo.sec_monitor.security_monitor

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import androidx.work.Constraints
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager

/**
 * BroadcastReceiver wired to the widget's refresh button (↺).
 * Enqueues a one-time RefreshWorker gated on network connectivity —
 * the job will sit in the queue and execute as soon as the device
 * comes online, rather than failing immediately with UnknownHostException.
 */
class RefreshWidgetReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == ACTION_REFRESH) {
            val constraints = Constraints.Builder()
                .setRequiredNetworkType(NetworkType.CONNECTED)
                .build()
            val request = OneTimeWorkRequestBuilder<RefreshWorker>()
                .setConstraints(constraints)
                .build()
            WorkManager.getInstance(context).enqueue(request)
        }
    }

    companion object {
        const val ACTION_REFRESH = "com.exo.sec_monitor.security_monitor.REFRESH_WIDGET"
    }
}
