package com.loganscott.gigbook.data

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import androidx.work.workDataOf
import com.loganscott.gigbook.MainActivity
import com.loganscott.gigbook.R
import com.loganscott.gigbook.logic.*
import java.io.File
import java.time.Duration
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import kotlinx.serialization.json.Json

/**
 * The gig tracker's gigs, kept on the phone in a JSON file (nothing leaves the phone), plus the
 * home address and settings. Like the iPhone app, gigs from accepted bookings are added for you.
 */
object GigStore {
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }
    private val file get() = File(Backend.context.filesDir, "gigs.json")

    var gigs by mutableStateOf(emptyList<Gig>())
        private set

    fun load() {
        gigs = runCatching { json.decodeFromString<List<Gig>>(file.readText()) }.getOrDefault(emptyList())
    }

    private fun save(list: List<Gig>) {
        gigs = list
        runCatching {
            val tmp = File(file.path + ".tmp")
            tmp.writeText(json.encodeToString(list))
            tmp.renameTo(file)
        }
    }

    fun upsert(g: Gig) {
        save(if (gigs.any { it.uid == g.uid }) gigs.map { if (it.uid == g.uid) g else it } else gigs + g)
        Reminders.update(g)
    }

    fun delete(g: Gig) {
        Reminders.cancel(g)
        save(gigs.filter { it.uid != g.uid })
    }

    fun byBooking(id: String) = gigs.firstOrNull { it.bookingId == id }

    /** Accepted bookings become gigs; cancelled ones are marked cancelled. */
    fun sync(bookings: List<Booking>, me: String) {
        for (b in bookings) {
            if (b.artistId != me) continue
            val existing = byBooking(b.id)
            if (b.status == BookingStatus.ACCEPTED && existing == null) {
                upsert(Gig.importing(GigImport(b)))
            } else if (b.status == BookingStatus.CANCELLED && existing != null && existing.status != GigStatus.CANCELLED) {
                upsert(existing.copy(statusRaw = GigStatus.CANCELLED.name))
            }
        }
    }

    /** A booked gig paid in full through Artist Sphere is marked paid. */
    fun markPaid(payments: List<Payment>, me: String) {
        val booked = payments.filter { it.to == me && it.status == PaymentStatus.SUCCEEDED && it.bookingId.isNotEmpty() }
            .map { it.bookingId }.toSet()
        for (id in booked) {
            val g = byBooking(id) ?: continue
            if (g.paid) continue
            if (PaymentList.paidCents(payments, id, me) >= PayMath.cents(g.pay)) {
                upsert(g.copy(paid = true, paymentMethod = g.paymentMethod.ifBlank { "Artist Sphere" }))
            }
        }
    }

    // MARK: Settings

    var homeName: String
        get() = Backend.prefs.getString("homeName", "") ?: ""
        set(v) = Backend.prefs.edit().putString("homeName", v).apply()

    var home: Pair<Double, Double>?
        get() = if (Backend.prefs.contains("homeLat")) {
            Backend.prefs.getFloat("homeLat", 0f).toDouble() to Backend.prefs.getFloat("homeLon", 0f).toDouble()
        } else null
        set(v) {
            val e = Backend.prefs.edit()
            if (v == null) e.remove("homeLat").remove("homeLon") else e.putFloat("homeLat", v.first.toFloat()).putFloat("homeLon", v.second.toFloat())
            e.apply()
        }

    var rateOverride: Double
        get() = Backend.prefs.getFloat("rateOverride", 0f).toDouble()
        set(v) = Backend.prefs.edit().putFloat("rateOverride", v.toFloat()).apply()
}

/**
 * Local reminders (nothing leaves the phone): two hours before load-in, and noon the day after a
 * gig that's still marked owed. Times come from GigPlan.reminders.
 */
object Reminders {
    const val CHANNEL = "reminders"

    var enabled: Boolean
        get() = Backend.prefs.getBoolean("reminders", true)
        set(v) {
            Backend.prefs.edit().putBoolean("reminders", v).apply()
            if (v) GigStore.gigs.forEach(::update) else WorkManager.getInstance(Backend.context).cancelAllWorkByTag("gig")
        }

    private fun time(i: Instant) = DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT).withZone(ZoneId.systemDefault()).format(i)

    fun update(g: Gig) {
        cancel(g)
        if (!enabled) return
        val plan = GigPlan.reminders(g.start, g.loadInAt, g.status, g.pay, g.paid, Instant.now())
        plan.dayOf?.let {
            val body = g.loadInAt?.let { l -> "Load-in at ${time(l)}, on at ${time(g.start)}." } ?: "You're on at ${time(g.start)}."
            schedule("${g.uid}.dayof", it, "${g.title} today", body)
        }
        plan.payChase?.let { schedule("${g.uid}.pay", it, "Did ${g.title} pay you?", "${money(g.pay)} is still marked owed. Open the gig to mark it paid.") }
    }

    fun cancel(g: Gig) {
        val wm = WorkManager.getInstance(Backend.context)
        wm.cancelUniqueWork("${g.uid}.dayof")
        wm.cancelUniqueWork("${g.uid}.pay")
    }

    private fun schedule(id: String, at: Instant, title: String, body: String) {
        val req = OneTimeWorkRequestBuilder<ReminderWorker>()
            .setInitialDelay(Duration.between(Instant.now(), at))
            .setInputData(workDataOf("title" to title, "body" to body, "id" to id))
            .addTag("gig")
            .build()
        WorkManager.getInstance(Backend.context).enqueueUniqueWork(id, androidx.work.ExistingWorkPolicy.REPLACE, req)
    }
}

class ReminderWorker(context: Context, params: WorkerParameters) : Worker(context, params) {
    override fun doWork(): Result {
        val open = PendingIntent.getActivity(applicationContext, 0, Intent(applicationContext, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
        val note = NotificationCompat.Builder(applicationContext, Reminders.CHANNEL)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(inputData.getString("title"))
            .setContentText(inputData.getString("body"))
            .setStyle(NotificationCompat.BigTextStyle().bigText(inputData.getString("body")))
            .setAutoCancel(true)
            .setContentIntent(open)
            .build()
        runCatching { NotificationManagerCompat.from(applicationContext).notify((inputData.getString("id") ?: "").hashCode(), note) }
        return Result.success()
    }
}
