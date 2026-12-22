package com.musesapp.muses.updates

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import com.musesapp.muses.MainActivity
import com.musesapp.muses.R
import java.util.concurrent.TimeUnit

class UpdateWorker(context: Context, params: WorkerParameters) : Worker(context, params) {
    override fun doWork(): Result = try {
        UpdateManager.get(applicationContext).run("worker").get()
        Result.success()
    } catch (_: Exception) {
        Result.retry()
    }
}

internal object UpdateNotice {
    const val ACTION = "com.musesapp.muses.UPDATE_DETAILS"
    private const val CHANNEL = "app_updates"
    private const val ID = 62801
    fun allowed(context: Context) = NotificationManagerCompat.from(context).areNotificationsEnabled() &&
        (Build.VERSION.SDK_INT < 26 ||
            context.getSystemService(NotificationManager::class.java).getNotificationChannel(CHANNEL)?.importance != 0)

    fun clear(context: Context) = NotificationManagerCompat.from(context).cancel(ID)

    fun schedule(context: Context, enabled: Boolean) {
        val work = WorkManager.getInstance(context)
        if (!enabled) {
            work.cancelUniqueWork(CHANNEL)
            return
        }
        val task = PeriodicWorkRequestBuilder<UpdateWorker>(24, TimeUnit.HOURS)
            .setInitialDelay(24, TimeUnit.HOURS)
            .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
            .build()
        work.enqueueUniquePeriodicWork(CHANNEL, ExistingPeriodicWorkPolicy.KEEP, task)
    }

    fun shouldPost(version: String, previous: String?, allowed: Boolean) = allowed && version != previous

    @Suppress("MissingPermission")
    fun post(context: Context, prefs: SharedPreferences, version: String) {
        if (!shouldPost(version, prefs.getString("notified", null), allowed(context))) return
        val manager = context.getSystemService(NotificationManager::class.java)
        val title = context.getString(R.string.muses_updates)
        if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(NotificationChannel(CHANNEL, title, NotificationManager.IMPORTANCE_DEFAULT))
        }
        val intent = Intent(context, MainActivity::class.java).setAction(ACTION)
            .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val tap = PendingIntent.getActivity(context, ID, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val notification = NotificationCompat.Builder(context, CHANNEL)
            .setSmallIcon(R.drawable.ic_notification_muses).setContentTitle(title)
            .setContentText(context.getString(R.string.muses_update_available, version))
            .setContentIntent(tap).setAutoCancel(true).setOnlyAlertOnce(true).build()
        try {
            manager.notify(ID, notification)
            prefs.edit().putString("notified", version).apply()
        } catch (_: SecurityException) {
            // Permission can change between checking and posting.
        }
    }
}
