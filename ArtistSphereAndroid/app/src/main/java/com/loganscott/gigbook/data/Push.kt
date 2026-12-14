package com.loganscott.gigbook.data

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import com.google.firebase.firestore.FieldValue
import com.google.firebase.messaging.FirebaseMessaging
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import com.loganscott.gigbook.MainActivity
import com.loganscott.gigbook.R
import kotlinx.coroutines.launch
import kotlinx.coroutines.tasks.await

// Push notifications for messages, likes, comments, follows, reviews, bookings and payments. The
// Cloud Functions in firebase/functions/ send them to every phone listed under
// users/{uid}/devices/{fcmToken}; this keeps that list up to date for this phone.

/** Which account this phone's push token is saved under. */
object Push {
    const val CHANNEL = "artistsphere"
    private var uid: String? = null
    private var token: String? = null
    private var saved: String? = null

    fun channels(context: Context) {
        val nm = context.getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(NotificationChannel(CHANNEL, "Artist Sphere", NotificationManager.IMPORTANCE_HIGH).apply {
            description = "Messages, bookings, payments, likes and follows"
        })
        nm.createNotificationChannel(NotificationChannel(Reminders.CHANNEL, "Gig reminders", NotificationManager.IMPORTANCE_DEFAULT).apply {
            description = "Before load-in, and the day after a gig that isn't paid yet"
        })
    }

    /** After sign-in: registers this phone for the account. (MainActivity asks for permission.) */
    fun start(uid: String) {
        this.uid = uid
        Backend.scope.launch {
            token = runCatching { FirebaseMessaging.getInstance().token.await() }.getOrNull()
            sync()
        }
    }

    fun tokenChanged(new: String) {
        token = new
        Backend.scope.launch { sync() }
    }

    private suspend fun sync() {
        val u = uid ?: return
        val t = token ?: return
        if (saved == "$u/$t") return
        runCatching {
            device(u, t).set(mapOf("platform" to "android", "updatedAt" to FieldValue.serverTimestamp())).await()
            saved = "$u/$t"
        }
    }

    /** Before signing out (while still signed in, so the rules allow it). */
    suspend fun stop() {
        val u = uid
        val t = token
        if (u != null && t != null) runCatching { device(u, t).delete().await() }
        uid = null
        saved = null
    }

    /** Deleting the account: every phone's entry goes, not just this one's. */
    suspend fun forgetAll(uid: String) {
        runCatching { Backend.db.collection("users/$uid/devices").get().await() }.getOrNull()?.documents?.forEach {
            runCatching { it.reference.delete().await() }
        }
        this.uid = null
        saved = null
    }

    private fun device(uid: String, token: String) =
        Backend.db.collection("users").document(uid).collection("devices").document(token)
}

/** Gets pushes while the app is open (Android shows them itself when it's closed), and new tokens. */
class PushService : FirebaseMessagingService() {
    override fun onNewToken(token: String) {
        Push.tokenChanged(token)
    }

    override fun onMessageReceived(message: RemoteMessage) {
        val n = message.notification ?: return
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP), PendingIntent.FLAG_IMMUTABLE)
        val note = NotificationCompat.Builder(this, Push.CHANNEL)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(n.title)
            .setContentText(n.body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(n.body))
            .setAutoCancel(true)
            .setContentIntent(open)
            .build()
        runCatching { NotificationManagerCompat.from(this).notify(System.currentTimeMillis().toInt(), note) }
    }
}
