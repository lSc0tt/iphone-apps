package com.loganscott.gigbook.data

import com.google.firebase.firestore.ListenerRegistration
import com.google.firebase.firestore.Query
import com.loganscott.gigbook.logic.*
import com.stripe.android.paymentsheet.PaymentSheetResult
import kotlinx.coroutines.tasks.await

/**
 * Events and tickets. Every write goes through the Cloud Functions in firebase/functions/tickets.js
 * (sign-in and App Check required), which keep the ticket counts honest; the app only reads Firestore.
 */
object Tickets {
    private val db get() = Backend.db

    // MARK: Hosting

    /** Creates or updates an event; returns its ID. */
    suspend fun save(event: EventListing): String {
        val problems = event.problems()
        if (problems.isNotEmpty()) throw MarketError(problems.joinToString("\n"))
        return Backend.call("eventsSave", event.payload)["id"] as? String ?: throw MarketError("Couldn't save the event. Try again.")
    }

    suspend fun setStatus(event: EventListing, status: EventStatus) {
        Backend.call("eventsSave", event.copy(status = status).payload)
    }

    /** Only for events nobody has bought tickets to. */
    suspend fun delete(id: String) {
        Backend.call("eventsDelete", mapOf("id" to id))
    }

    /** Deleting the account: unsold events go; events with sales are cancelled. */
    suspend fun deleteAll() {
        runCatching { Backend.call("eventsDeleteAll") }
    }

    /** Scans a ticket at the door. `undo` lets it be scanned again (a mistaken scan). */
    suspend fun checkIn(eventId: String, scanned: String, undo: Boolean = false): ScanResult {
        val (event, code) = TicketCode.parse(scanned) ?: return ScanResult.Unknown
        if (event != eventId) return ScanResult.OtherEvent
        return ScanResult.of(Backend.call("ticketsCheckIn", mapOf("eventId" to eventId, "code" to code, "undo" to undo)))
    }

    // MARK: Buying (in the app, never on a website)

    sealed class Purchase {
        data class Bought(val order: BoughtOrder) : Purchase()
        /** The buyer closed the sheet; the tickets went back on sale. */
        data object Cancelled : Purchase()
    }

    /** Holds the tickets, shows Stripe's payment sheet (card or Google Pay), and finishes the order. */
    suspend fun buy(eventId: String, cart: TicketCart, name: String): Purchase {
        if (cart.count == 0) throw MarketError("Pick your tickets.")
        val d = Backend.call("ticketsBuy", mapOf("eventId" to eventId, "items" to cart.items, "name" to name.trim().take(80)))
        val orderId = d["orderId"] as? String
        val secret = d["clientSecret"] as? String
        val key = d["publishableKey"] as? String
        if (orderId == null || secret == null || key.isNullOrEmpty()) throw MarketError("Ticket sales aren't set up on the server yet.")
        val result = try {
            StripeSheet.present(secret, key, delayed = false)
        } catch (e: Exception) {
            runCatching { Backend.call("ticketsConfirm", mapOf("orderId" to orderId, "cancel" to true)) }
            throw e
        }
        return when (result) {
            is PaymentSheetResult.Completed -> {
                // Makes the tickets now rather than waiting for Stripe's webhook. If this fails, the
                // webhook still makes them, and they show in Your tickets.
                val o = runCatching { Backend.call("ticketsConfirm", mapOf("orderId" to orderId)) }.getOrNull()
                    ?.let { BoughtOrder.of(it) }
                    ?: throw MarketError("You've paid. Your tickets will show in Your tickets in a moment.")
                Purchase.Bought(o)
            }
            is PaymentSheetResult.Failed -> {
                runCatching { Backend.call("ticketsConfirm", mapOf("orderId" to orderId, "cancel" to true)) }
                throw MarketError(result.error.message ?: "The payment didn't go through.")
            }
            else -> {
                runCatching { Backend.call("ticketsConfirm", mapOf("orderId" to orderId, "cancel" to true)) }
                Purchase.Cancelled
            }
        }
    }

    /** Tickets the signed-in user bought in the app. */
    suspend fun mine(): List<BoughtOrder> =
        (Backend.call("ticketsMine")["orders"] as? List<*>).orEmpty().filterIsInstance<Map<*, *>>().mapNotNull { BoughtOrder.of(it) }

    // MARK: Reading

    fun listenMine(uid: String, onChange: (List<EventListing>) -> Unit): ListenerRegistration =
        db.collection("events").whereEqualTo("hostId", uid).orderBy("startsAt").limit(300)
            .addSnapshotListener { snap, _ -> onChange(snap?.documents.orEmpty().mapNotNull { it.fields()?.let(Codec::event) }) }

    /** One event, for a ticket link (TicketLink). Null if it doesn't exist. */
    suspend fun event(id: String): EventListing? =
        db.collection("events").document(id).get().await().takeIf { it.exists() }?.fields()?.let(Codec::event)

    /** Someone's events, for their profile. */
    suspend fun events(by: String): List<EventListing> =
        db.collection("events").whereEqualTo("hostId", by).orderBy("startsAt").limit(100).get().await()
            .documents.mapNotNull { it.fields()?.let(Codec::event) }

    fun listenEvent(id: String, onChange: (EventListing?) -> Unit): ListenerRegistration =
        db.collection("events").document(id).addSnapshotListener { snap, _ ->
            onChange(snap?.takeIf { it.exists() }?.fields()?.let(Codec::event))
        }

    /** The guest list. The rules only let the host read orders, so the query names them. */
    fun listenOrders(eventId: String, hostId: String, onChange: (List<TicketOrder>) -> Unit): ListenerRegistration =
        db.collection("ticketOrders").whereEqualTo("eventId", eventId).whereEqualTo("hostId", hostId).limit(2000)
            .addSnapshotListener { snap, _ -> onChange(snap?.documents.orEmpty().mapNotNull { it.fields()?.let(Codec::order) }) }

    fun listenTickets(eventId: String, onChange: (List<Ticket>) -> Unit): ListenerRegistration =
        db.collection("events").document(eventId).collection("tickets").limit(5000)
            .addSnapshotListener { snap, _ -> onChange(snap?.documents.orEmpty().mapNotNull { it.fields()?.let(Codec::ticket) }) }
}
