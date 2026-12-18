package com.example.app_release_center

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat

object ArfProgressNotification {
    private const val CHANNEL = "arf_release_progress_v1"
    private const val PREFIX = "arf-release-"
    private const val RECIPIENT = "recipient"
    private const val DAY_MS = 86_400_000L
    private val batchIdPattern = Regex("[a-zA-Z0-9_-]{1,80}")

    private fun preferences(context: Context) =
        context.getSharedPreferences("arf_release_notifications", Context.MODE_PRIVATE)

    @Synchronized
    fun setRecipient(context: Context, deviceId: String) {
        val prefs = preferences(context)
        if (prefs.getString(RECIPIENT, "") == deviceId) return
        val manager = context.getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            manager?.activeNotifications?.forEach {
                if (it.tag?.startsWith(PREFIX) == true) manager.cancel(it.tag, it.id)
            }
        }
        prefs.edit().clear().putString(RECIPIENT, deviceId).apply()
    }

    @Synchronized
    fun show(context: Context, data: Map<String, String>) {
        if (!ReleaseNotifications.canPost(context)) return
        val prefs = preferences(context)
        val recipient = prefs.getString(RECIPIENT, "").orEmpty()
        if (recipient.isEmpty() || data["deviceId"] != recipient) return
        val batchId = data["batchId"]?.takeIf(batchIdPattern::matches) ?: return
        val revision = data["revision"]?.toLongOrNull() ?: return
        val status = data["status"] ?: return
        val total = data["total"]?.toIntOrNull()?.takeIf { it in 1..32 } ?: return
        val finished = data["finished"]?.toIntOrNull()?.takeIf { it in 0..total } ?: return
        val tag = PREFIX + batchId
        if (revision <= prefs.getLong(tag, 0)) return

        val outcome = when (status) {
            "done" -> ReleaseNotifications.Outcome.SUCCEEDED
            "failed" -> ReleaseNotifications.Outcome.FAILED
            else -> null
        }
        val active = status in setOf("queued", "running", "waiting")
        val canceled = status == "canceled"
        if (!active && !canceled && outcome == null) return
        val title = data["title"].orEmpty().ifBlank { "AMC Remote" }
        val detail = data["detail"].orEmpty()
        val content = if (total > 1 && active) "$finished/$total đã xử lý · $detail" else detail
        val manager = NotificationManagerCompat.from(context)
        try {
            if (outcome != null) {
                // Drop the ongoing notification before switching to the
                // outcome channel with the user's sound and vibration.
                manager.cancel(tag, 0)
                ReleaseNotifications.show(context, outcome, title, content, tag)
            } else {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    manager.createNotificationChannel(
                        NotificationChannel(CHANNEL, "Tiến trình release", NotificationManager.IMPORTANCE_LOW),
                    )
                }
                val open = PendingIntent.getActivity(
                    context, 0,
                    Intent(context, MainActivity::class.java)
                        .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP),
                    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
                )
                val builder = NotificationCompat.Builder(context, CHANNEL)
                    .setSmallIcon(R.drawable.ic_stat_release)
                    .setContentTitle(title)
                    .setContentText(content)
                    .setContentIntent(open)
                    .setCategory(NotificationCompat.CATEGORY_PROGRESS)
                    .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
                    .setPriority(NotificationCompat.PRIORITY_LOW)
                    .setOnlyAlertOnce(true)
                    .setOngoing(active)
                    .setAutoCancel(!active)
                    .setTimeoutAfter(DAY_MS)
                if (status == "running" || status == "queued") {
                    builder.setProgress(total, finished, total == 1)
                }
                manager.notify(tag, 0, builder.build())
            }
            val keepAfter = (System.currentTimeMillis() - 2 * DAY_MS) * 1000
            val editor = prefs.edit().putLong(tag, revision)
            prefs.all.forEach { (key, value) ->
                if (key != tag && value is Long && value < keepAfter) editor.remove(key)
            }
            editor.apply()
        } catch (_: SecurityException) {
            // Android revoked the notification permission after canPost.
        }
    }
}
