package com.loganscott.gigbook.data

import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import com.google.firebase.firestore.ListenerRegistration
import com.google.firebase.firestore.Query
import com.loganscott.gigbook.logic.*
import com.stripe.android.PaymentConfiguration
import com.stripe.android.paymentsheet.PaymentSheet
import com.stripe.android.paymentsheet.PaymentSheetResult
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.tasks.await

/**
 * Stripe's payment sheet, shared by Pay and tickets. It has to be made while the screen is being
 * built, so MainActivity calls `Install()` once; `present` then shows it from anywhere.
 */
object StripeSheet {
    private var sheet: PaymentSheet? = null
    private var waiting: CompletableDeferred<PaymentSheetResult>? = null

    @Composable
    fun Install() {
        sheet = remember { PaymentSheet.Builder { result -> waiting?.complete(result) } }.build()
    }

    /** Shows the sheet for a PaymentIntent (card and Google Pay, plus bank when `delayed`). */
    suspend fun present(clientSecret: String, publishableKey: String, delayed: Boolean): PaymentSheetResult {
        val s = sheet ?: throw MarketError("Couldn't open the payment screen.")
        PaymentConfiguration.init(Backend.context, publishableKey)
        val env = if (publishableKey.startsWith("pk_live")) PaymentSheet.GooglePayConfiguration.Environment.Production
        else PaymentSheet.GooglePayConfiguration.Environment.Test
        val config = PaymentSheet.Configuration.Builder("Artist Sphere")
            .googlePay(PaymentSheet.GooglePayConfiguration(env, "US", "USD"))
            .allowsDelayedPaymentMethods(delayed)
            .build()
        val done = CompletableDeferred<PaymentSheetResult>()
        waiting = done
        s.presentWithPaymentIntent(clientSecret, config)
        return done.await().also { waiting = null }
    }
}

/**
 * Payments through Stripe Connect. The Stripe calls happen in firebase/functions/payments.js,
 * which holds the secret key; the app only sees a payment's one-time client secret and Stripe's
 * publishable key, both handed out by the Cloud Function.
 */
object Pay {
    private val db get() = Backend.db
    private const val UNREACHABLE = "Payments aren't reachable right now. Check your connection and try again."

    /** Stripe's sign-up page for this user's payout account (made the first time). */
    suspend fun setupLink(): String = Backend.call("payoutsSetup", unreachable = UNREACHABLE)["url"] as? String
        ?: throw MarketError("Stripe didn't return a sign-up link. Try again.")

    /** Asks Stripe where the account stands and saves it to payouts/{uid}. */
    suspend fun refreshPayouts(): PayoutAccount = Codec.payout(Backend.call("payoutsStatus", unreachable = UNREACHABLE))

    /** A one-time link into the user's Stripe dashboard (balance, payouts, bank, tax forms). */
    suspend fun dashboardLink(): String = Backend.call("payoutsDashboard", unreachable = UNREACHABLE)["url"] as? String
        ?: throw MarketError("Couldn't open your payouts. Try again.")

    fun listenPayout(uid: String, onChange: (PayoutAccount?) -> Unit): ListenerRegistration =
        db.collection("payouts").document(uid).addSnapshotListener { snap, _ ->
            onChange(snap?.takeIf { it.exists() }?.fields()?.let(Codec::payout))
        }

    /** Whether `uid` has finished setting up payouts. A hint for the screen; the server checks again. */
    suspend fun canBePaid(uid: String) =
        runCatching { db.collection("payouts").document(uid).get().await().getBoolean("ready") == true }.getOrDefault(false)

    /** Starts a payment and shows Stripe's sheet. True if it went through (bank: was sent). */
    suspend fun pay(to: String, cents: Int, note: String, bookingId: String, method: PayMethod): Boolean {
        PayMath.problem(cents, method)?.let { throw MarketError(it) }
        val d = Backend.call("paymentsCreate", mapOf(
            "to" to to, "amount" to cents, "note" to note.trim().take(Payment.NOTE_LENGTH),
            "bookingId" to bookingId, "method" to method.raw,
        ), UNREACHABLE)
        val id = d["id"] as? String
        val secret = d["clientSecret"] as? String
        val key = d["publishableKey"] as? String
        if (id == null || secret == null || key.isNullOrEmpty()) throw MarketError("Payments aren't set up on the server yet.")
        val result = StripeSheet.present(secret, key, delayed = method == PayMethod.BANK)
        // Update the list now rather than waiting for Stripe's webhook. Best effort.
        runCatching { Backend.call("paymentsConfirm", mapOf("id" to id)) }
        return when (result) {
            is PaymentSheetResult.Completed -> true
            is PaymentSheetResult.Canceled -> false
            is PaymentSheetResult.Failed -> throw MarketError(result.error.message ?: "The payment didn't go through.")
            else -> false
        }
    }

    fun listenPayments(uid: String, onChange: (List<Payment>) -> Unit): ListenerRegistration =
        db.collection("payments").whereArrayContains("participants", uid)
            .orderBy("createdAt", Query.Direction.DESCENDING).limit(300)
            .addSnapshotListener { snap, _ -> onChange(snap?.documents.orEmpty().mapNotNull { it.fields()?.let(Codec::payment) }) }
}

/** The signed-in user's payments and payout account, kept live. */
object PayModel {
    var payments by mutableStateOf(emptyList<Payment>())
        private set
    var payout by mutableStateOf<PayoutAccount?>(null)
        private set
    var loaded by mutableStateOf(false)
        private set
    private var listeners = listOf<ListenerRegistration>()
    private var uid = ""

    fun start(uid: String) {
        if (this.uid == uid) return
        stop()
        this.uid = uid
        listeners = listOf(
            Pay.listenPayments(uid) { payments = it; loaded = true },
            Pay.listenPayout(uid) { payout = it },
        )
    }

    fun stop() {
        listeners.forEach { it.remove() }
        listeners = emptyList()
        uid = ""
        payments = emptyList()
        payout = null
        loaded = false
    }

    val stage get() = payout?.stage ?: PayoutAccount.Stage.NONE

    fun visible(blocked: Set<String>) = PaymentList.visible(payments, uid, blocked)

    fun forBooking(id: String) = PaymentList.visible(payments, uid, emptySet()).filter { it.bookingId == id }
}
