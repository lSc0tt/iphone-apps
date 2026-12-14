package com.loganscott.gigbook.ui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Send
import androidx.compose.material.icons.automirrored.outlined.Send
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import com.loganscott.gigbook.MainActivity
import com.loganscott.gigbook.data.*
import com.loganscott.gigbook.logic.Role

/** Welcome (artist or venue, then sign in) until there's an account; then that side's tabs. */
@Composable
fun Root() {
    val state = Session.state
    val context = LocalContext.current
    LaunchedEffect(state) {
        val ready = state as? Session.State.Ready
        if (ready != null) {
            // Fans have no bookings or payments to keep live (tickets load on their own), but they
            // do have messages.
            if (ready.role.hasProfile) {
                BookingsModel.start(ready.uid, ready.role)
                PayModel.start(ready.uid)
            }
            ConnectModel.start(ready.uid)
            SocialModel.start(ready.uid, ready.role)
            Push.start(ready.uid)
            (context as? MainActivity)?.askForNotifications()
        } else {
            BookingsModel.stop()
            SocialModel.stop()
            ConnectModel.stop()
            PayModel.stop()
        }
    }
    when (state) {
        Session.State.Loading -> Box(Modifier.fillMaxSize()) { Loading() }
        Session.State.SignedOut -> Welcome()
        is Session.State.Ready -> key(state.uid) { Tabs(state.role) }
    }
    Notice(Session.notice) { Session.notice = null }
}

private class Tab(val label: String, val icon: ImageVector, val selectedIcon: ImageVector, val badge: () -> Int = { 0 }, val root: @androidx.compose.runtime.Composable () -> Unit)

/**
 * Artists: Home · Discover · Messages · Gigs · Pay · Profile (booking requests are at the top of Gigs).
 * Venues: Home · Discover · Messages · Requests · Pay · Profile.
 * Fans: Home · Discover · Messages · Tickets · Profile. The same as the iPhone app.
 */
@Composable
private fun Tabs(role: Role) {
    val me = Session.me
    val waiting = { BookingsModel.waitingCount(me, Session.blocked) }
    val unread = { ConnectModel.unreadChats(Session.blocked) }
    val tabs = remember(role) {
        val messages = Tab("Messages", Icons.AutoMirrored.Outlined.Send, Icons.AutoMirrored.Filled.Send, unread) { InboxScreen() }
        if (role == Role.FAN) listOf(
            Tab("Home", Icons.Outlined.Home, Icons.Filled.Home) { FeedScreen() },
            Tab("Discover", Icons.Outlined.Search, Icons.Filled.Search) { DiscoverScreen() },
            messages,
            Tab("Tickets", Icons.Outlined.ConfirmationNumber, Icons.Filled.ConfirmationNumber) { MyTicketsScreen() },
            Tab("Profile", Icons.Outlined.AccountCircle, Icons.Filled.AccountCircle) { FanAccountScreen() },
        ) else listOf(
            Tab("Home", Icons.Outlined.Home, Icons.Filled.Home) { FeedScreen() },
            if (role == Role.ARTIST) Tab("Discover", Icons.Outlined.Search, Icons.Filled.Search) { DiscoverScreen() }
            else Tab("Discover", Icons.Outlined.Search, Icons.Filled.Search) { FindArtistsScreen() },
            messages,
            if (role == Role.ARTIST) Tab("Gigs", Icons.Outlined.MusicNote, Icons.Filled.MusicNote, waiting) { GigsScreen() }
            else Tab("Requests", Icons.Outlined.Inbox, Icons.Filled.Inbox, waiting) { BookingsList(asTab = true) },
            Tab("Pay", Icons.Outlined.Paid, Icons.Filled.Paid) { PayScreen() },
            Tab("Profile", if (role == Role.ARTIST) Icons.Outlined.AccountCircle else Icons.Outlined.Business,
                if (role == Role.ARTIST) Icons.Filled.AccountCircle else Icons.Filled.Business) { AccountScreen() },
        )
    }
    val navs = remember(role) { tabs.map { Navigator(it.root) } }
    var selected by rememberSaveable { mutableIntStateOf(0) }

    // Artists: accepted bookings become gigs, and gigs paid through Artist Sphere are marked paid.
    if (role == Role.ARTIST) {
        LaunchedEffect(BookingsModel.all) { GigStore.sync(BookingsModel.all, me) }
        LaunchedEffect(PayModel.payments) { GigStore.markPaid(PayModel.payments, me) }
    }

    Scaffold(bottomBar = {
        NavigationBar {
            tabs.forEachIndexed { i, t ->
                NavigationBarItem(
                    selected = selected == i,
                    onClick = { if (selected == i) navs[i].popToRoot() else selected = i },
                    icon = { BadgedIcon(if (selected == i) t.selectedIcon else t.icon, t.badge(), t.label) },
                    label = { Text(t.label) },
                )
            }
        }
    }) { pad ->
        Box(Modifier.padding(bottom = pad.calculateBottomPadding()).fillMaxSize()) {
            // Every tab stays alive, so switching back finds it where it was.
            navs.forEachIndexed { i, nav ->
                Box(if (i == selected) Modifier.fillMaxSize() else Modifier.size(0.dp).clipToBounds()) {
                    NavHost(nav, active = i == selected)
                }
            }
        }
    }
}
