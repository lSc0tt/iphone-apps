package com.loganscott.gigbook.ui

import android.app.Activity
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.PersonAdd
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import com.loganscott.gigbook.data.*
import com.loganscott.gigbook.logic.ArtistProfile
import com.loganscott.gigbook.logic.LabelProfile
import com.loganscott.gigbook.logic.Role
import com.loganscott.gigbook.logic.VenueProfile
import kotlinx.coroutines.launch

/** The Profile tab: your own profile, laid out like Instagram, with Edit profile and New post. */
@Composable
fun AccountScreen() {
    val nav = LocalNav.current
    val uid = Session.me
    val role = Session.role ?: Role.ARTIST
    var artist by remember { mutableStateOf<ArtistProfile?>(null) }
    var venue by remember { mutableStateOf<VenueProfile?>(null) }
    var label by remember { mutableStateOf<LabelProfile?>(null) }
    var loaded by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    fun edit() = nav.push {
        if (role == Role.ARTIST) ArtistProfileEditor(uid, artist ?: ArtistProfile()) { a ->
            artist = a
            Backend.scope.launchCatching { SocialModel.refresh() }
        } else if (role == Role.LABEL) LabelProfileEditor(uid, label ?: LabelProfile()) { l ->
            label = l
            Backend.scope.launchCatching { SocialModel.refresh() }
        } else VenueProfileEditor(uid, venue ?: VenueProfile()) { v ->
            venue = v
            Backend.scope.launchCatching { SocialModel.refresh() }
        }
    }

    LaunchedEffect(uid) {
        try {
            when (role) {
                Role.ARTIST -> artist = Market.artist(uid)
                Role.LABEL -> label = Market.label(uid)
                else -> venue = Market.venue(uid)
            }
        } catch (e: Exception) {
            error = e.friendly
        }
        loaded = true
        // First time in: go straight to setting up the profile.
        val key = "askedForProfile.$uid"
        if (artist == null && venue == null && label == null && !Backend.prefs.getBoolean(key, false)) {
            Backend.prefs.edit().putBoolean(key, true).apply()
            edit()
        }
    }

    val settings: @Composable RowScope.() -> Unit = {
        IconButton({ nav.push { AccountSettings() } }) { Icon(Icons.Default.Settings, "Account settings") }
    }
    when {
        !loaded -> Screen("Profile", actions = settings) { pad -> Box(Modifier.padding(pad)) { Loading() } }
        artist != null -> ArtistProfileView(artist!!, onEdit = ::edit, extraActions = settings)
        venue != null -> VenueProfileView(venue!!, onEdit = ::edit, extraActions = settings)
        label != null -> LabelProfileView(label!!, onEdit = ::edit, extraActions = settings)
        else -> Screen("Profile", actions = settings) { pad ->
            Column(Modifier.padding(pad)) {
                Empty(when (role) { Role.ARTIST -> "Set up your artist profile"; Role.LABEL -> "Set up your label's page"; else -> "Set up your venue profile" },
                    Icons.Default.PersonAdd,
                    when (role) {
                        Role.ARTIST -> "Your services and prices are what venues see when they search. Your posts and the posts you're tagged in show here."
                        Role.LABEL -> "Your roster, your sound and whether you take demos. Artists see it in Discover and when you book them."
                        else -> "Artists see this when you send a booking request. Your posts and the posts you're tagged in show here."
                    }) {
                    Button(::edit) { Text("Set up") }
                }
            }
        }
    }
    Notice(error) { error = null }
}

/** A fan's Profile tab: no public profile, just their city (for Discover) and the account settings. */
@Composable
fun FanAccountScreen() {
    val nav = LocalNav.current
    Screen("Profile", actions = {
        IconButton({ nav.push { AccountSettings() } }) { Icon(Icons.Default.Settings, "Account settings") }
    }) { pad ->
        FormColumn(pad) {
            SectionTitle("Fan account")
            Card {
                Session.email?.let { LabeledRow("Signed in as", it) }
                LabeledRow("Settings", "") { nav.push { AccountSettings() } }
            }
            Footnote("Find venues and artists with the magnifying glass on Home, and buy tickets from their Events tab. Your tickets are in the Tickets tab.")
            FanCardEditor()
            SectionTitle("Your city")
            CityField()
            Footnote("Discover shows venues and artists here first. Only you can see this.")
        }
    }
}

/**
 * How a fan appears in messages: a name (needed to message anyone) and an optional photo, saved to
 * their fan card (fans/{uid}).
 */
@Composable
private fun FanCardEditor() {
    val scope = rememberCoroutineScope()
    val busy = rememberBusy()
    var name by remember { mutableStateOf("") }
    var photo by remember { mutableStateOf("") }
    LaunchedEffect(Unit) {
        if (SocialModel.me == null) runCatching { SocialModel.refresh() }
        name = SocialModel.me?.name ?: ""
        photo = SocialModel.me?.photoURL ?: ""
    }
    val changed = name.trim() != (SocialModel.me?.name ?: "") || photo != (SocialModel.me?.photoURL ?: "")
    SectionTitle("How you appear in messages")
    PhotoRow(photo, name, Session.me) { photo = it }
    Field(name, { name = it.take(60) }, "Your name")
    PrimaryButton(if (busy.working) "Saving..." else "Save", enabled = !busy.working && name.isNotBlank() && changed) {
        scope.launch { busy.run { Connect.saveFanCard(Session.me, name, photo); SocialModel.refresh() } }
    }
    Footnote("Artists and venues see this name and photo when you message them. Add a name to start a conversation.")
    Notice(busy.error) { busy.error = null }
}

/**
 * A fan's city, picked from a city search and saved straight away. On their Profile tab and at the
 * top of Discover. Only the city's name is kept, never an address.
 */
@Composable
fun CityField() {
    val scope = rememberCoroutineScope()
    var error by remember { mutableStateOf<String?>(null) }
    Card {
        CityRow("City", Session.city) { v -> scope.launch { try { Session.setCity(v) } catch (e: Exception) { error = e.friendly } } }
    }
    Notice(error) { error = null }
}

/** The account: type, email, blocked accounts, terms, sign out and delete (Google Play requires deleting in the app). */
@Composable
fun AccountSettings() {
    val nav = LocalNav.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var confirmDelete by remember { mutableStateOf(false) }
    var askPassword by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    fun delete(password: String?) = scope.launch {
        try {
            Session.deleteAccount(context as Activity, password)
        } catch (e: Exception) {
            error = "Couldn't delete the account: ${e.friendly}"
        }
    }

    Screen("Settings") { pad ->
        FormColumn(pad) {
            SectionTitle("Account")
            Card {
                LabeledRow("Account type", Session.role?.label ?: "")
                Session.email?.let { LabeledRow("Signed in as", it) }
                LabeledRow("Blocked accounts", "${Session.blocked.size}") { nav.push { Blocked() } }
                LabeledRow("Terms", "") { nav.push { Terms() } }
                LabeledRow("Privacy policy", "") { open(context, Legal.PRIVACY) }
                LabeledRow("Help and contact", "") { open(context, Legal.SUPPORT) }
            }
            SecondaryButton("Sign out") { Session.signOut() }
            Spacer(Modifier.height(16.dp))
            OutlinedButton({ confirmDelete = true }, Modifier.fillMaxWidth(),
                colors = ButtonDefaults.outlinedButtonColors(contentColor = MaterialTheme.colorScheme.error)) { Text("Delete account") }
        }
    }
    val fan = Session.role == Role.FAN
    if (confirmDelete) Confirm("Delete your account?",
        if (fan) "Your account and likes are removed for good. Tickets you've bought still work at the door, but they won't be in the app anymore, so screenshot any you still need first."
        else "Your profile, posts and photos are removed for good, and your tags come off other people's posts. Your gigs on this phone stay.",
        if (fan) "Delete account" else "Delete account and profile", onConfirm = { if (Session.isAppleAccount) delete(null) else askPassword = true },
        onDismiss = { confirmDelete = false })
    if (askPassword) Prompt("Enter your password to delete the account", "Password", "Delete", password = true,
        onConfirm = { delete(it) }, onDismiss = { askPassword = false })
    Notice(error) { error = null }
}

/** People you've blocked, with Unblock. */
@Composable
private fun Blocked() {
    val scope = rememberCoroutineScope()
    val names = remember { mutableStateMapOf<String, String>() }
    LaunchedEffect(Unit) {
        for (id in Session.blocked) {
            // Anyone can block anyone (from posts, comments and messages), so try each kind.
            names[id] = runCatching { Market.artist(id)?.name ?: Market.venue(id)?.name ?: Connect.fanCard(id)?.name }.getOrNull()
                ?: "Artist Sphere user"
        }
    }
    Screen("Blocked") { pad ->
        FormColumn(pad) {
            if (Session.blocked.isEmpty()) Footnote("You haven't blocked anyone.")
            Session.blocked.sorted().forEach { id ->
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(names[id] ?: "Artist Sphere user", Modifier.weight(1f))
                    TextButton({ scope.launch { runCatching { Session.unblock(id) } } }) { Text("Unblock") }
                }
            }
        }
    }
}
