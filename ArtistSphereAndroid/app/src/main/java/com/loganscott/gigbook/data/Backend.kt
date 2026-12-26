package com.loganscott.gigbook.data

import android.app.Activity
import android.content.Context
import android.content.SharedPreferences
import android.graphics.Bitmap
import android.graphics.ImageDecoder
import android.net.Uri
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.google.firebase.FirebaseApp
import com.google.firebase.appcheck.FirebaseAppCheck
import com.google.firebase.appcheck.playintegrity.PlayIntegrityAppCheckProviderFactory
import com.google.firebase.auth.EmailAuthProvider
import com.google.firebase.auth.FirebaseAuth
import com.google.firebase.auth.OAuthProvider
import com.google.firebase.firestore.FieldValue
import com.google.firebase.firestore.FirebaseFirestore
import com.google.firebase.firestore.ListenerRegistration
import com.google.firebase.firestore.Query
import com.google.firebase.functions.FirebaseFunctions
import com.google.firebase.functions.FirebaseFunctionsException
import com.google.firebase.storage.FirebaseStorage
import com.google.firebase.storage.StorageMetadata
import com.loganscott.gigbook.BuildConfig
import com.loganscott.gigbook.logic.*
import java.io.ByteArrayOutputStream
import java.time.Instant
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.tasks.await
import kotlinx.coroutines.withContext

/** An error with a message written for people. */
class MarketError(message: String) : Exception(message)

/** Firebase setup. app/google-services.json is the project's config (not a secret). */
object Backend {
    lateinit var context: Context
        private set
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)

    val db: FirebaseFirestore get() = FirebaseFirestore.getInstance()
    val auth: FirebaseAuth get() = FirebaseAuth.getInstance()
    val storage: FirebaseStorage get() = FirebaseStorage.getInstance()
    private val functions get() = FirebaseFunctions.getInstance("us-central1")
    val prefs: SharedPreferences get() = context.getSharedPreferences("artistsphere", Context.MODE_PRIVATE)

    fun configure(ctx: Context) {
        context = ctx.applicationContext
        FirebaseApp.initializeApp(context)
        // App Check proves requests come from the real app from Google Play (Play Integrity), so
        // nobody can hit the Firebase project with a script. Debug builds use the debug provider:
        // its token is in Logcat, to add under Firebase console → App Check → Manage debug tokens.
        val appCheck = FirebaseAppCheck.getInstance()
        if (BuildConfig.DEBUG) {
            val factory = Class.forName("com.google.firebase.appcheck.debug.DebugAppCheckProviderFactory")
                .getMethod("getInstance").invoke(null) as com.google.firebase.appcheck.AppCheckProviderFactory
            appCheck.installAppCheckProviderFactory(factory)
        } else {
            appCheck.installAppCheckProviderFactory(PlayIntegrityAppCheckProviderFactory.getInstance())
        }
    }

    /** Calls a Cloud Function. Its error messages are written for people ("Give the event a name."). */
    suspend fun call(name: String, data: Map<String, Any?> = emptyMap(), unreachable: String = "Artist Sphere isn't reachable right now. Check your connection and try again."): Map<String, Any?> {
        try {
            @Suppress("UNCHECKED_CAST")
            return functions.getHttpsCallable(name).call(data).await().getData() as? Map<String, Any?> ?: emptyMap()
        } catch (e: FirebaseFunctionsException) {
            if (e.code == FirebaseFunctionsException.Code.UNAVAILABLE || e.code == FirebaseFunctionsException.Code.INTERNAL) {
                throw MarketError(unreachable)
            }
            throw MarketError(e.message ?: unreachable)
        }
    }
}

/** Who's signed in, and as what. */
object Session {
    sealed class State {
        data object Loading : State()
        data object SignedOut : State()
        data class Ready(val uid: String, val role: Role) : State()
    }

    var state by mutableStateOf<State>(State.Loading)
        private set
    var blocked by mutableStateOf(emptySet<String>())
        private set
    /**
     * A fan's own city (private, on users/{uid}), so Discover shows what's near them first. Artists
     * and venues use the city on their public profile instead.
     */
    var city by mutableStateOf("")
        private set
    /** Shown once, e.g. when someone signs in to an existing account of the other type. */
    var notice by mutableStateOf<String?>(null)
    /** The choice on the first screen, used when the account is new. */
    var chosenRole: Role?
        get() = Role.of(Backend.prefs.getString("chosenRole", null))
        set(v) = Backend.prefs.edit().putString("chosenRole", v?.raw).apply()

    val uid get() = (state as? State.Ready)?.uid
    val role get() = (state as? State.Ready)?.role
    val me get() = uid ?: ""

    fun start() {
        Backend.auth.addAuthStateListener { a -> Backend.scope.launch { userChanged(a.currentUser?.uid) } }
    }

    val isAppleAccount get() = Backend.auth.currentUser?.providerData?.any { it.providerId == "apple.com" } == true
    val email get() = Backend.auth.currentUser?.email

    private suspend fun userChanged(uid: String?) {
        if (uid == null) {
            state = State.SignedOut
            blocked = emptySet()
            city = ""
            return
        }
        if ((state as? State.Ready)?.uid == uid) return
        state = State.Loading
        val ref = Backend.db.collection("users").document(uid)
        try {
            val snap = ref.get().await()
            val role = Role.of(snap.getString("role"))
            val chosen = chosenRole
            if (role != null) {
                if (chosen != null && chosen != role) {
                    notice = "This is a ${role.label.lowercase()} account, so Artist Sphere opened the ${role.label.lowercase()} side. Use a different email or Apple ID for a separate ${chosen.label.lowercase()} account."
                }
                @Suppress("UNCHECKED_CAST")
                blocked = (snap.get("blocked") as? List<String>).orEmpty().toSet()
                city = snap.getString("city").orEmpty()
                chosenRole = role
                state = State.Ready(uid, role)
            } else if (chosen != null) {
                ref.set(mapOf("role" to chosen.raw, "blocked" to emptyList<String>(), "createdAt" to FieldValue.serverTimestamp())).await()
                state = State.Ready(uid, chosen)
            } else {
                // Signed in without picking a side (shouldn't happen): go back and pick one.
                Backend.auth.signOut()
            }
        } catch (e: Exception) {
            notice = "Couldn't load your account: ${e.message}"
            Backend.auth.signOut()
        }
    }

    // MARK: Signing in

    suspend fun signIn(email: String, password: String, create: Boolean) {
        val e = email.trim()
        if (create) Backend.auth.createUserWithEmailAndPassword(e, password).await()
        else Backend.auth.signInWithEmailAndPassword(e, password).await()
    }

    suspend fun resetPassword(email: String) {
        Backend.auth.sendPasswordResetEmail(email.trim()).await()
    }

    /** Sign in with Apple, in a browser tab (Firebase's Apple provider; README → Android setup). */
    suspend fun signInWithApple(activity: Activity) {
        val provider = OAuthProvider.newBuilder("apple.com").setScopes(listOf("email", "name")).build()
        Backend.auth.startActivityForSignInWithProvider(activity, provider).await()
    }

    fun signOut() {
        Backend.scope.launch {
            // Remove this phone from the account's push list first, while the rules still allow it.
            Push.stop()
            Backend.auth.signOut()
        }
    }

    // MARK: Deleting the account (Google Play requires this in the app)

    suspend fun deleteAccount(activity: Activity, password: String?) {
        val user = Backend.auth.currentUser ?: return
        val ready = state as? State.Ready ?: return
        if (isAppleAccount) {
            val provider = OAuthProvider.newBuilder("apple.com").build()
            user.startActivityForReauthenticateWithProvider(activity, provider).await()
        } else if (password != null && user.email != null) {
            user.reauthenticate(EmailAuthProvider.getCredential(user.email!!, password)).await()
        }
        runCatching { Backend.storage.reference.child(Market.photoPath(ready.uid)).delete().await() }
        Uploads.deleteAllPortfolioFiles(ready.uid)
        // Posts, comments, likes, follows and reviews go too.
        Social.deleteEverything(ready.uid)
        // Messages I sent, my chats, and activity to or from me.
        Connect.deleteEverything(ready.uid)
        // Events: unsold ones go; ones with sales are cancelled (buyers' orders are kept for refunds).
        Tickets.deleteAll()
        val profiles = ready.role.profileCollection
        if (profiles != null) Backend.db.collection(profiles).document(ready.uid).delete().await()
        else runCatching { Backend.db.collection("fans").document(ready.uid).delete().await() }
        // Firestore doesn't delete subcollections with their document, so the push list goes first.
        Push.forgetAll(ready.uid)
        Backend.db.collection("users").document(ready.uid).delete().await()
        user.delete().await()
        chosenRole = null
    }

    /** A fan's city, for Discover. Up to 80 characters (firebase/firestore.rules). */
    suspend fun setCity(value: String) {
        val uid = uid ?: return
        val v = value.trim().take(80)
        if (v == city) return
        Backend.db.collection("users").document(uid).update("city", v).await()
        city = v
    }

    // MARK: Blocking

    suspend fun block(other: String) {
        val uid = uid ?: return
        Backend.db.collection("users").document(uid).update("blocked", FieldValue.arrayUnion(other)).await()
        blocked = blocked + other
    }

    suspend fun unblock(other: String) {
        val uid = uid ?: return
        Backend.db.collection("users").document(uid).update("blocked", FieldValue.arrayRemove(other)).await()
        blocked = blocked - other
    }
}

/** Reads and writes for profiles, bookings, messages and reports. */
object Market {
    private val db get() = Backend.db

    fun photoPath(uid: String) = "profiles/$uid/photo.jpg"

    suspend fun artist(uid: String): ArtistProfile? =
        db.collection("artists").document(uid).get().await().takeIf { it.exists() }?.fields()?.let(Codec::artist)

    suspend fun venue(uid: String): VenueProfile? =
        db.collection("venues").document(uid).get().await().takeIf { it.exists() }?.fields()?.let(Codec::venue)

    suspend fun label(uid: String): LabelProfile? =
        db.collection("labels").document(uid).get().await().takeIf { it.exists() }?.fields()?.let(Codec::label)

    suspend fun save(l: LabelProfile, uid: String) {
        db.collection("labels").document(uid).set(Codec.labelMap(l.prepared(uid))).await()
    }

    suspend fun save(a: ArtistProfile, uid: String) {
        db.collection("artists").document(uid).set(Codec.artistMap(a.prepared(uid))).await()
    }

    suspend fun save(v: VenueProfile, uid: String) {
        db.collection("venues").document(uid).set(Codec.venueMap(v.prepared(uid))).await()
    }

    suspend fun uploadPhoto(uri: Uri, uid: String) = uploadJPEG(uri, photoPath(uid))

    /** Shrinks a photo to `maxSide` px, uploads it as a JPEG to `path`, and returns its download URL. */
    suspend fun uploadJPEG(uri: Uri, path: String, maxSide: Int = 1024): String = uploadJPEG(shrink(uri, maxSide), path)

    suspend fun uploadJPEG(jpeg: ByteArray, path: String): String {
        val ref = Backend.storage.reference.child(path)
        ref.putBytes(jpeg, StorageMetadata.Builder().setContentType("image/jpeg").build()).await()
        return ref.downloadUrl.await().toString()
    }

    /** Reads a photo (turned the right way up), shrinks it to `maxSide` px and makes a JPEG. */
    suspend fun shrink(uri: Uri, maxSide: Int): ByteArray = withContext(Dispatchers.IO) {
        val bitmap = try {
            ImageDecoder.decodeBitmap(ImageDecoder.createSource(Backend.context.contentResolver, uri)) { d, info, _ ->
                val w = info.size.width
                val h = info.size.height
                val scale = minOf(1.0, maxSide.toDouble() / maxOf(w, h))
                d.setTargetSize(maxOf(1, (w * scale).toInt()), maxOf(1, (h * scale).toInt()))
                d.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            }
        } catch (e: Exception) {
            throw MarketError("That file isn't a photo Artist Sphere can read.")
        }
        jpeg(bitmap)
    }

    /** Storage rules turn away photos of 2 MB or more (firebase/storage.rules), with a "permission" error. */
    private const val MAX_PHOTO_BYTES = 2 * 1024 * 1024 - 1024

    /** A JPEG under MAX_PHOTO_BYTES, lowering the quality if it has to. */
    fun jpeg(bitmap: Bitmap): ByteArray {
        for (quality in listOf(80, 65, 50)) {
            val out = ByteArrayOutputStream().also { bitmap.compress(Bitmap.CompressFormat.JPEG, quality, it) }.toByteArray()
            if (out.size < MAX_PHOTO_BYTES) return out
        }
        throw MarketError("That photo is too big to upload.")
    }

    /** Published artists, newest first, optionally of one genre. Further filtering is ArtistSearch. */
    suspend fun artists(genre: String?): List<ArtistProfile> {
        var q: Query = db.collection("artists").whereEqualTo("published", true)
        if (genre != null) q = q.whereArrayContainsAny("genres", Genres.matching(genre))
        return q.orderBy("updatedAt", Query.Direction.DESCENDING).limit(200).get().await().documents
            .mapNotNull { it.fields()?.let(Codec::artist) }
    }

    // MARK: Bookings

    fun listenBookings(uid: String, role: Role, onChange: (List<Booking>) -> Unit): ListenerRegistration =
        db.collection("bookings").whereEqualTo(if (role == Role.ARTIST) "artistId" else "venueId", uid)
            .orderBy("updatedAt", Query.Direction.DESCENDING).limit(300)
            .addSnapshotListener { snap, _ -> onChange(snap?.documents.orEmpty().mapNotNull { it.fields()?.let(Codec::booking) }) }

    suspend fun request(booking: Booking, message: String) {
        val ref = db.collection("bookings").document()
        val b = booking.copy(id = ref.id)
        ref.set(Codec.bookingMap(b)).await()
        // A venue's request or an artist's pitch: the message is from whoever asked.
        if (message.isNotBlank()) send(message, b.id, b.lastBy)
    }

    /** Accept, decline or cancel. */
    suspend fun answer(b: Booking, action: BookingAction, by: String) {
        db.collection("bookings").document(b.id).update(mapOf(
            "status" to BookingRules.statusAfter(action).raw, "lastBy" to by, "updatedAt" to FieldValue.serverTimestamp(),
        )).await()
    }

    suspend fun counter(b: Booking, date: Instant, loadIn: Instant?, setMinutes: Int, offer: Double, by: String) {
        db.collection("bookings").document(b.id).update(mapOf(
            "status" to BookingStatus.COUNTERED.raw, "lastBy" to by, "date" to date.ts(),
            "loadIn" to (loadIn?.ts() ?: FieldValue.delete()), "setMinutes" to setMinutes, "offer" to offer,
            "updatedAt" to FieldValue.serverTimestamp(),
        )).await()
    }

    // MARK: Messages

    fun listenMessages(booking: String, onChange: (List<Message>) -> Unit): ListenerRegistration =
        db.collection("bookings").document(booking).collection("messages").orderBy("at").limitToLast(500)
            .addSnapshotListener { snap, _ -> onChange(snap?.documents.orEmpty().mapNotNull { it.fields()?.let(Codec::message) }) }

    suspend fun send(text: String, booking: String, from: String) {
        val ref = db.collection("bookings").document(booking).collection("messages").document()
        ref.set(mapOf("id" to ref.id, "from" to from, "text" to text.trim().take(Message.MAX_LENGTH),
            "at" to FieldValue.serverTimestamp())).await()
    }

    // MARK: Reports (read them in the Firebase console)

    suspend fun report(target: String, kind: String, reason: String, by: String) {
        db.collection("reports").add(mapOf("reporter" to by, "target" to target, "kind" to kind,
            "reason" to reason.trim().take(1000), "at" to FieldValue.serverTimestamp())).await()
    }
}
