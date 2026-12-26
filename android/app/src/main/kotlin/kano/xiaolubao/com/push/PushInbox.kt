package kano.xiaolubao.com.push

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import android.os.Build
import android.os.Bundle
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.database.sqlite.transaction
import kano.xiaolubao.com.MainActivity
import kano.xiaolubao.com.R
import org.json.JSONObject
import java.io.File

internal const val PUSH_ROUTE = "kano.push.route"
internal const val SERVICE_CHANNEL = "kano_push_service"
internal const val CONTENT_CHANNEL = "kano_push_updates"
internal const val SERVICE_ID = -10
private const val RECOVERY_ID = -11

// Android binds rawQuery arguments as strings. Use numeric affinity for
// seq even on a direct message sent while the server queue was unavailable.
internal const val PUSH_DUPLICATE = """
    SELECT 1 WHERE EXISTS (SELECT 1 FROM seen WHERE event_id=?1)
    OR (CAST(?3 AS INTEGER)>0 AND (
        EXISTS (SELECT 1 FROM cursor WHERE seq>=?3) OR
        EXISTS (SELECT 1 FROM seen WHERE notify_id=?2 AND seq>=?3)
    ))
"""

// A launcher Intent can be supplied by another app. Only remember the opaque
// event ID. Never use its seq or notifyId to acknowledge other messages.
internal const val PUSH_REMEMBER_TAP = "INSERT OR IGNORE INTO seen(event_id) VALUES(?)"
private const val TRIM_SEEN = "DELETE FROM seen WHERE rowid <= (SELECT max(rowid)-2048 FROM seen)"

internal fun Context.channelEnabled(id: String): Boolean {
    if (!NotificationManagerCompat.from(this).areNotificationsEnabled()) return false
    if (Build.VERSION.SDK_INT < 26) return true
    return getSystemService(NotificationManager::class.java).getNotificationChannel(id)
        ?.importance != NotificationManager.IMPORTANCE_NONE
}

private fun Context.pushText(id: Int): String {
    val locale = push.prefs.getString("locale", null) ?: resources.configuration.locales[0].toLanguageTag()
    val index = when {
        locale.startsWith("zh-Hant") || locale.startsWith("zh-TW") || locale.startsWith("zh-HK") -> 1
        locale.startsWith("zh") -> 0
        locale.startsWith("ja") -> 2
        else -> 3
    }
    return resources.getStringArray(id)[index]
}

internal fun Context.createPushChannels() {
    if (Build.VERSION.SDK_INT < 26) return
    val manager = getSystemService(NotificationManager::class.java)
    manager.createNotificationChannel(
        NotificationChannel(SERVICE_CHANNEL, pushText(R.array.push_service), NotificationManager.IMPORTANCE_LOW),
    )
    manager.createNotificationChannel(
        NotificationChannel(CONTENT_CHANNEL, pushText(R.array.push_updates), NotificationManager.IMPORTANCE_DEFAULT),
    )
}

private fun Context.openApp(id: Int, route: String? = null): PendingIntent {
    val target = Intent(this, MainActivity::class.java).apply {
        flags = Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
        if (route != null) putExtra(PUSH_ROUTE, route)
    }
    return PendingIntent.getActivity(
        this, id, target, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )
}

internal fun Context.serviceNotification(recover: Boolean = false): Notification {
    val text = if (recover) R.array.push_reconnect else R.array.push_listening
    return NotificationCompat.Builder(this, SERVICE_CHANNEL)
        .setSmallIcon(R.drawable.ic_push)
        .setContentTitle(pushText(R.array.push_service))
        .setContentText(pushText(text))
        .setOngoing(!recover)
        .setAutoCancel(recover)
        .setOnlyAlertOnce(true)
        .setContentIntent(openApp(if (recover) RECOVERY_ID else SERVICE_ID))
        .build()
}

internal fun Context.remindToReconnect(show: Boolean) {
    val manager = getSystemService(NotificationManager::class.java)
    if (show && channelEnabled(SERVICE_CHANNEL)) {
        createPushChannels()
        manager.notify(RECOVERY_ID, serviceNotification(recover = true))
    } else {
        manager.cancel(RECOVERY_ID)
    }
}

// All transports use this one ledger. A direct message may arrive several
// pages ahead, so it may suppress a duplicate but cannot move the cursor.
internal class PushInbox(private val app: Context) : SQLiteOpenHelper(
    app, File(app.noBackupFilesDir, "kano-push.db").absolutePath, null, 1,
) {
    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL("CREATE TABLE seen(event_id TEXT PRIMARY KEY, notify_id INTEGER, seq INTEGER)")
        db.execSQL("CREATE TABLE cursor(seq INTEGER NOT NULL)")
        db.execSQL("INSERT INTO cursor VALUES (0)")
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) = Unit

    val since: Long
        get() = readableDatabase.compileStatement("SELECT seq FROM cursor").use { it.simpleQueryForLong() }

    fun moveTo(seq: Long, reset: Boolean = false) {
        writableDatabase.transaction {
            if (reset) delete("seen", null, null)
            execSQL("UPDATE cursor SET seq=?", arrayOf(seq))
        }
    }

    fun rememberTap(eventId: String) {
        writableDatabase.transaction {
            execSQL(PUSH_REMEMBER_TAP, arrayOf(eventId))
            execSQL(TRIM_SEEN)
        }
    }

    fun deliver(data: JSONObject, fromPoll: Boolean, opened: Boolean): Boolean {
        val eventId = data.getString("event_id")
        val seq = data.getLong("seq")
        val notifyId = data.getInt("notifyId")
        require(eventId.isNotBlank() && notifyId >= 0 && seq >= 0)
        return writableDatabase.transaction {
            // Do not let a delayed vendor copy overwrite newer content from
            // the same author. A failed queue write has no sequence (zero).
            val duplicate = rawQuery(
                PUSH_DUPLICATE, arrayOf(eventId, notifyId.toString(), seq.toString()),
            ).use { it.moveToFirst() }
            if (!duplicate) {
                check(app.channelEnabled(CONTENT_CHANNEL)) { "notifications_disabled" }
                val manager = app.getSystemService(NotificationManager::class.java)
                if (!opened && !manager.alreadyShown(data)) {
                    val notification = NotificationCompat.Builder(app, CONTENT_CHANNEL)
                        .setSmallIcon(R.drawable.ic_push)
                        .setContentTitle(data.getString("title"))
                        .setContentText(data.getString("body"))
                        .setStyle(NotificationCompat.BigTextStyle().bigText(data.getString("body")))
                        .setContentIntent(app.openApp(notifyId, data.getString("route")))
                        .addExtras(Bundle().apply { putString("event_id", eventId) })
                        .setSilent(app.push.foreground)
                        .setAutoCancel(true)
                        .build()
                    manager.notify(notifyId, notification)
                }
                execSQL("INSERT INTO seen VALUES(?,?,?)", arrayOf(eventId, notifyId, seq))
                execSQL(TRIM_SEEN)
            }
            if (fromPoll) execSQL("UPDATE cursor SET seq=?", arrayOf(seq))
            !duplicate
        }
    }

    private fun NotificationManager.alreadyShown(data: JSONObject): Boolean {
        if (app.push.prefs.getString("token", null).isNullOrBlank()) return false
        return activeNotifications.any { active ->
            val extras = active.notification.extras
            matchesPush(
                data, active.id, extras.getCharSequence(Notification.EXTRA_TITLE)?.toString(),
                extras.getCharSequence(Notification.EXTRA_TEXT)?.toString(), extras.getString("event_id"),
            )
        }
    }
}
