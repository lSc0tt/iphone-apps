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
import com.loganscott.gigbook.logic.EventStatus
import com.loganscott.gigbook.logic.Role
import com.loganscott.gigbook.logic.TicketRules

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
 * Artists: Home · Discover · Messages · Pay (Gigs & Pay on one page, with booking requests) · Profile.
 * Venues: Home · Messages · Requests · Pay · Profile (finding artists is behind Home's search button).
 * Labels: Home · Discover · Messages · Bookings (with the payments they've sent) · Profile.
 * Fans: Home · Discover · Messages · Tickets · Profile.
 * Posting is on your own profile. The same as the iPhone app.
 */
@Composable
private fun Tabs(role: Role) {
    val me = Session.me
    val waiting = { BookingsModel.waitingCount(me, Session.blocked) }
    val unread = { ConnectModel.unreadChats(Session.blocked) }
    val tabs = remember(role) {
        val messages = Tab("Messages", Icons.AutoMirrored.Outlined.Send, Icons.AutoMirrored.Filled.Send, unread) { InboxScreen() }
        val discover = Tab("Discover", Icons.Outlined.Search, Icons.Filled.Search) { DiscoverScreen() }
        when (role) {
            Role.FAN -> listOf(
                Tab("Home", Icons.Outlined.Home, Icons.Filled.Home) { FeedScreen() },
                discover,
                messages,
                Tab("Tickets", Icons.Outlined.ConfirmationNumber, Icons.Filled.ConfirmationNumber) { MyTicketsScreen() },
                Tab("Profile", Icons.Outlined.AccountCircle, Icons.Filled.AccountCircle) { FanAccountScreen() },
            )
            Role.ARTIST -> listOf(
                Tab("Home", Icons.Outlined.Home, Icons.Filled.Home) { FeedScreen() },
                discover,
                messages,
                Tab("Pay", Icons.Outlined.Paid, Icons.Filled.Paid, waiting) { PayTabScreen() },
                Tab("Profile", Icons.Outlined.AccountCircle, Icons.Filled.AccountCircle) { AccountScreen() },
            )
            // The same tabs as artists: Discover is the same page for everyone, and booking
            // requests are at the top of Pay (the waiting count is on the Pay tab).
            Role.VENUE -> listOf(
                Tab("Home", Icons.Outlined.Home, Icons.Filled.Home) { FeedScreen() },
                discover,
                messages,
                Tab("Pay", Icons.Outlined.Paid, Icons.Filled.Paid, waiting) { PayScreen(showsRequests = true) },
                Tab("Profile", Icons.Outlined.Business, Icons.Filled.Business) { AccountScreen() },
            )
            Role.LABEL -> listOf(
                Tab("Home", Icons.Outlined.Home, Icons.Filled.Home) { FeedScreen() },
                discover,
                messages,
                Tab("Bookings", Icons.Outlined.Inbox, Icons.Filled.Inbox, waiting) { LabelBookingsScreen() },
                Tab("Profile", Icons.Outlined.Album, Icons.Filled.Album) { AccountScreen() },
            )
        }
    }
    val navs = remember(role) { tabs.map { Navigator(it.root) } }
    var selected by rememberSaveable { mutableIntStateOf(0) }

    // An opened event link (artistsphere.app/e/<event>): the ticket screen, or why it can't be bought.
    var linkMessage by remember { mutableStateOf<String?>(null) }
    val link = MainActivity.ticketLink.value
    LaunchedEffect(link) {
        val id = link ?: return@LaunchedEffect
        MainActivity.ticketLink.value = null
        linkMessage = try {
            val e = Tickets.event(id)
            when {
                e == null -> "That event isn't on Artist Sphere anymore."
                !TicketRules.canBuy(role) -> "Artists sell tickets rather than buy them. Share the link with fans instead."
                !e.canBuy() -> when {
                    e.isCancelled -> "This event was cancelled."
                    e.status == EventStatus.PAUSED -> "Tickets for ${e.title} aren't on sale yet."
                    else -> "${e.title} is sold out or over."
                }
                else -> { navs[selected].push { BuyTickets(e) }; null }
            }
        } catch (e: Exception) { e.friendly }
    }
    Notice(linkMessage, "Tickets") { linkMessage = null }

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
