package com.loganscott.gigbook.data

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.google.firebase.firestore.FieldValue
import com.google.firebase.firestore.ListenerRegistration
import com.google.firebase.firestore.Query
import com.loganscott.gigbook.logic.*
import java.time.Instant
import kotlinx.coroutines.tasks.await

/** Direct messages and the activity list. firebase/firestore.rules checks every write. */
object Connect {
    private val db get() = Backend.db
    private val chats get() = db.collection("chats")
    private val activity get() = db.collection("activity")

    /** The chat between me and `other`, started if there isn't one yet. */
    suspend fun open(other: Identity, me: Identity): Chat {
        if (other.uid == me.uid) throw MarketError("That's you.")
        val id = Chat.docId(me.uid, other.uid)
        val ref = chats.document(id)
        ref.get().await().takeIf { it.exists() }?.fields()?.let { return Codec.chat(it) }
        val members = Chat.members(me.uid, other.uid)
        ref.set(mapOf(
            "id" to id, "members" to members,
            "names" to mapOf(me.uid to me.name, other.uid to other.name.take(80)),
            "photos" to mapOf(me.uid to me.photoURL, other.uid to other.photoURL.take(300)),
            "roles" to mapOf(me.uid to me.role.raw, other.uid to other.role.raw),
            "lastText" to "", "lastFrom" to "", "lastAt" to FieldValue.serverTimestamp(), "read" to emptyMap<String, Any>(),
        )).await()
        return Chat(id, members, mapOf(me.uid to me.name, other.uid to other.name),
            mapOf(me.uid to me.photoURL, other.uid to other.photoURL), mapOf(me.uid to me.role, other.uid to other.role))
    }

    fun listenChats(uid: String, onChange: (List<Chat>) -> Unit): ListenerRegistration =
        chats.whereArrayContains("members", uid).orderBy("lastAt", Query.Direction.DESCENDING).limit(100)
            .addSnapshotListener { snap, _ -> onChange(snap?.documents.orEmpty().mapNotNull { it.fields()?.let(Codec::chat) }) }

    fun listenMessages(chat: String, onChange: (List<Message>) -> Unit): ListenerRegistration =
        chats.document(chat).collection("messages").orderBy("at").limitToLast(300)
            .addSnapshotListener { snap, _ -> onChange(snap?.documents.orEmpty().mapNotNull { it.fields()?.let(Codec::message) }) }

    /** The message and the chat's preview change together. */
    suspend fun send(text: String, chat: String, from: String) {
        val body = text.trim().take(Message.MAX_LENGTH)
        if (body.isEmpty()) return
        val c = chats.document(chat)
        val ref = c.collection("messages").document()
        val batch = db.batch()
        batch.set(ref, mapOf("id" to ref.id, "from" to from, "text" to body, "at" to FieldValue.serverTimestamp()))
        batch.update(c, mapOf("lastText" to body.take(Chat.PREVIEW_LENGTH), "lastFrom" to from,
            "lastAt" to FieldValue.serverTimestamp(), "read.$from" to FieldValue.serverTimestamp()))
        batch.commit().await()
    }

    suspend fun markRead(chat: String, uid: String) {
        runCatching { chats.document(chat).update("read.$uid", FieldValue.serverTimestamp()).await() }
    }

    /**
     * A fan's public card (fans/{uid}): the name and photo artists and venues see in messages. Fans
     * have no profile page, so this is all of them anyone sees.
     */
    suspend fun fanCard(uid: String): Identity? {
        val d = db.collection("fans").document(uid).get().await().data ?: return null
        val name = (d["name"] as? String)?.takeIf { it.isNotBlank() } ?: return null
        return Identity(uid, Role.FAN, name, d["photoURL"] as? String ?: "")
    }

    suspend fun saveFanCard(uid: String, name: String, photoURL: String) {
        db.collection("fans").document(uid).set(mapOf(
            "id" to uid, "name" to name.trim().take(60), "photoURL" to photoURL.take(300),
            "updatedAt" to FieldValue.serverTimestamp(),
        )).await()
    }

    /**
     * Tells `to` about a like, comment, follow, review or tag. Best effort. Fans' likes don't send
     * one (activity is between artists and venues, whose profiles people can open).
     */
    suspend fun notify(kind: ActivityKind, to: String, from: Identity?, postId: String = "", ref: String = "",
                       text: String = "", stars: Int? = null) {
        val me = from ?: return
        if (!me.role.hasProfile || to.isEmpty() || to == me.uid) return
        val id = Activity.docId(kind, me.uid, to, postId, ref)
        val data = buildMap<String, Any> {
            put("id", id); put("to", to); put("from", me.uid); put("fromRole", me.role.raw); put("fromName", me.name)
            put("fromPhotoURL", me.photoURL); put("kind", kind.raw); put("postId", postId); put("ref", ref)
            put("text", text.clipped(Activity.MAX_TEXT)); put("at", FieldValue.serverTimestamp())
            stars?.let { put("stars", it) }
        }
        runCatching { activity.document(id).set(data).await() }
    }

    suspend fun unnotify(id: String) {
        runCatching { activity.document(id).delete().await() }
    }

    fun listenActivity(uid: String, onChange: (List<Activity>) -> Unit): ListenerRegistration =
        activity.whereEqualTo("to", uid).orderBy("at", Query.Direction.DESCENDING).limit(100)
            .addSnapshotListener { snap, _ -> onChange(snap?.documents.orEmpty().mapNotNull { it.fields()?.let(Codec::activity) }) }

    /** Removes my chats (and what I wrote in them) and activity to or from me. Best effort. */
    suspend fun deleteEverything(uid: String) {
        runCatching { chats.whereArrayContains("members", uid).get().await() }.getOrNull()?.documents?.forEach { chat ->
            runCatching { chat.reference.collection("messages").whereEqualTo("from", uid).get().await() }.getOrNull()
                ?.documents?.forEach { runCatching { it.reference.delete().await() } }
            runCatching { chat.reference.delete().await() }
        }
        for (field in listOf("to", "from")) {
            runCatching { activity.whereEqualTo(field, uid).get().await() }.getOrNull()?.documents?.forEach {
                runCatching { it.reference.delete().await() }
            }
        }
    }
}

/** The signed-in user's chats and activity, kept live for the badges on Home. */
object ConnectModel {
    var chats by mutableStateOf(emptyList<Chat>())
        private set
    var activity by mutableStateOf(emptyList<Activity>())
        private set
    /** When the activity list was last opened. */
    var seen by mutableStateOf(Instant.MIN)
        private set
    private var listeners = listOf<ListenerRegistration>()
    private var uid = ""

    fun start(uid: String) {
        if (this.uid == uid) return
        stop()
        this.uid = uid
        seen = Backend.prefs.getLong("activitySeen.$uid", 0).let { if (it == 0L) Instant.MIN else Instant.ofEpochMilli(it) }
        listeners = listOf(Connect.listenChats(uid) { chats = it }, Connect.listenActivity(uid) { activity = it })
    }

    fun stop() {
        listeners.forEach { it.remove() }
        listeners = emptyList()
        uid = ""
        chats = emptyList()
        activity = emptyList()
        seen = Instant.MIN
    }

    fun unreadChats(blocked: Set<String>) = Inbox.unreadCount(chats, uid, blocked)
    fun newActivity(blocked: Set<String>) = ActivityFeed.newCount(activity, seen, blocked)

    fun markActivitySeen() {
        seen = Instant.now()
        Backend.prefs.edit().putLong("activitySeen.$uid", seen.toEpochMilli()).apply()
    }
}

/** The signed-in user's bookings, kept live. */
object BookingsModel {
    var all by mutableStateOf(emptyList<Booking>())
        private set
    var loaded by mutableStateOf(false)
        private set
    private var listener: ListenerRegistration? = null
    private var key = ""

    fun start(uid: String, role: Role) {
        if (key == uid + role.raw) return
        key = uid + role.raw
        listener?.remove()
        listener = Market.listenBookings(uid, role) {
            all = it
            loaded = true
        }
    }

    fun stop() {
        listener?.remove()
        listener = null
        key = ""
        all = emptyList()
        loaded = false
    }

    fun visible(me: String, blocked: Set<String>) = all.filter { it.otherParty(me) !in blocked }
    fun waitingCount(me: String, blocked: Set<String>) = visible(me, blocked).count { it.waitingOn(me) }
}
