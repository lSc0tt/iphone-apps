package com.loganscott.gigbook.ui

import androidx.compose.ui.unit.sp
import androidx.compose.foundation.border
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Send
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.loganscott.gigbook.data.*
import com.loganscott.gigbook.logic.*
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import kotlinx.coroutines.launch

// MARK: Discover (artists, labels and fans): venues, artists and labels, the ones in your city first

private enum class DiscoverTab(val label: String) { VENUES("Venues"), ARTISTS("Artists"), LABELS("Labels") }

@Composable
fun DiscoverScreen() {
    val nav = LocalNav.current
    // Labels open on Artists (who they book and sign); everyone else on the venue map.
    var tab by rememberSaveable { mutableStateOf(if (Session.role == Role.LABEL) DiscoverTab.ARTISTS else DiscoverTab.VENUES) }
    val venuesTab = tab == DiscoverTab.VENUES
    var demosOnly by rememberSaveable { mutableStateOf(false) }
    var labels by remember { mutableStateOf(emptyList<LabelProfile>()) }
    var text by remember { mutableStateOf("") }
    var filter by remember { mutableStateOf(DiscoverFilter()) }
    // Average stars per profile, loaded the first time the filter needs them.
    var ratings by remember { mutableStateOf<Map<String, RatingSummary>?>(null) }
    var venues by remember { mutableStateOf(emptyList<VenueProfile>()) }
    var artists by remember { mutableStateOf(emptyList<ArtistProfile>()) }
    var loading by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(tab) {
        loading = true
        try {
            when (tab) {
                DiscoverTab.VENUES -> venues = Social.venues()
                DiscoverTab.ARTISTS -> artists = Market.artists(null)
                DiscoverTab.LABELS -> labels = Social.labels()
            }
            error = null
        } catch (e: Exception) { error = e.friendly }
        loading = false
    }
    // Fans have no profile, so their city is the private one on their account.
    val fan = Session.role == Role.FAN
    val city = if (fan) Session.city else SocialModel.me?.city ?: ""
    LaunchedEffect(filter.needsRatings) {
        if (filter.needsRatings && ratings == null) ratings = runCatching { Social.ratingsBySubject() }.getOrNull()
    }
    val shownVenues = filter.applyVenues(VenueSearch.filter(venues, text, city, filter.venueKind, Session.blocked), ratings ?: emptyMap())
    val shownArtists = filter.apply(ArtistSearch.filter(artists, text, city, blocked = Session.blocked + Session.me), ratings ?: emptyMap())
    val shownLabels = LabelSearch.filter(labels, text, city, demosOnly, Session.blocked + Session.me)
    val active = filter.activeCount(artists = !venuesTab)
    val openFilter = { nav.push { DiscoverFilterScreen(filter, artists = !venuesTab) { filter = it } } }
    // Discover opens on the venue map, like the iPhone app.
    var onMap by rememberSaveable { mutableStateOf(true) }
    val controls = @Composable {
        Column(Modifier.padding(horizontal = 16.dp, vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            SearchField(text, { text = it }, when (tab) {
                DiscoverTab.VENUES -> "Venue, city or genre"
                DiscoverTab.ARTISTS -> "Name, genre or style"
                DiscoverTab.LABELS -> "Label, city, genre or artist"
            })
            Segmented(DiscoverTab.entries, tab, { it.label }) { tab = it }
            if (tab == DiscoverTab.LABELS) ToggleRow("Taking demos", demosOnly, { demosOnly = it })
            if (tab != DiscoverTab.LABELS && (active > 0 || filter.sort != DiscoverFilter.Sort.RECOMMENDED)) Row(verticalAlignment = Alignment.CenterVertically) {
                TextButton(openFilter) {
                    Icon(Icons.Filled.FilterList, null, Modifier.size(18.dp))
                    Spacer(Modifier.width(6.dp))
                    Text(if (active > 0) "$active filter${if (active == 1) "" else "s"} on" else filter.sort.label(!venuesTab))
                }
                Spacer(Modifier.weight(1f))
                TextButton({ filter = DiscoverFilter() }) { Text("Clear", color = MaterialTheme.colorScheme.onSurfaceVariant) }
            }
            if (venuesTab) Segmented(listOf(false, true), onMap, { if (it) "Map" else "List" }) { onMap = it }
        }
    }
    Screen("Discover", tabRoot = true, navigation = {
        // Labels are searched by name, city, genre and roster, with the Taking demos switch.
        if (tab != DiscoverTab.LABELS) IconButton(openFilter) {
            BadgedBox({ if (active > 0) Badge { Text("$active") } }) { Icon(Icons.Filled.FilterList, "Filter") }
        }
    }) { pad ->
        // The map takes the rest of the screen and doesn't scroll, so dragging moves the map.
        if (venuesTab && onMap) {
            Column(Modifier.padding(pad).fillMaxSize()) {
                controls()
                VenueMap(shownVenues, city, { v -> nav.push { VenueProfileView(v) } },
                    Modifier.weight(1f).fillMaxWidth().padding(start = 16.dp, end = 16.dp, bottom = 16.dp))
            }
            return@Screen
        }
        LazyColumn(Modifier.padding(pad).fillMaxSize()) {
            if (fan) item {
                Column(Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
                    SectionTitle("Near you")
                    CityField()
                    Footnote(if (city.isEmpty()) "Add your city to see venues and artists there first." else "Venues and artists in $city come first.")
                }
            }
            item { controls() }
            if (tab == DiscoverTab.LABELS) {
                val shown = shownLabels
                if (shown.isEmpty()) item { if (loading) Loading() else Empty("No labels found", Icons.Outlined.Album, error ?: "Try another search. Labels are new on Artist Sphere, and more join every week.") }
                shown.firstOrNull()?.let { l -> item(key = "featured") {
                    FeatureCard(l.name, listOf(l.kind.label, l.city, l.genres.take(2).joinToString(", ")).filter { it.isNotEmpty() }.joinToString(" · "),
                        l.photoURL, if (l.acceptingDemos) "Taking demos" else "Featured", modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp)) { nav.push { LabelProfileView(l) } }
                } }
                items(shown.drop(1), key = { it.id }) { l -> LabelRow(l) { nav.push { LabelProfileView(l) } } }
            } else if (venuesTab) {
                val shown = shownVenues
                if (shown.isEmpty()) item { if (loading) Loading() else Empty("No venues found", Icons.Outlined.Business, error ?: "Try changing the filter or search. New venues join every week.") }
                shown.firstOrNull()?.let { v -> item(key = "featured") {
                    FeatureCard(v.name, listOf(v.kind.label, v.city, if (v.capacity > 0) "${v.capacity} cap" else "").filter { it.isNotEmpty() }.joinToString(" · "),
                        v.photoURL, "Featured", modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp)) { nav.push { VenueProfileView(v) } }
                } }
                items(shown.drop(1), key = { it.id }) { v -> VenueRow(v) { nav.push { VenueProfileView(v) } } }
            } else {
                val shown = shownArtists
                shown.firstOrNull()?.let { a -> item(key = "featured") {
                    FeatureCard(a.name, listOf(a.rolesLabel, a.city, if (a.minPrice > 0) "from ${money(a.minPrice)}" else "").filter { it.isNotEmpty() }.joinToString(" · "),
                        a.photoURL, "Featured", modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp)) { nav.push { ArtistProfileView(a) } }
                } }
                if (shown.isEmpty()) item { if (loading) Loading() else Empty("No artists found", Icons.Outlined.MusicNote, error ?: "Try changing the filter or search.") }
                items(shown.drop(1), key = { it.id }) { a -> ArtistRow(a) { nav.push { ArtistProfileView(a) } } }
            }
        }
    }
}

/** Discover's filter: sort, rating, genre, price and type for artists; pay, type and size for venues. */
@Composable
private fun DiscoverFilterScreen(start: DiscoverFilter, artists: Boolean, onDone: (DiscoverFilter) -> Unit) {
    val nav = LocalNav.current
    var f by remember { mutableStateOf(start) }
    Screen("Filter", navigation = { TextButton({ f = DiscoverFilter() }) { Text("Clear") } },
        actions = { TextButton({ onDone(f); nav.pop() }) { Text("Done", fontWeight = FontWeight.Bold) } }) { pad ->
        LazyColumn(Modifier.padding(pad).fillMaxSize()) {
            item {
                Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    SectionTitle("Sort by")
                    Picker("Sort", DiscoverFilter.Sort.entries, f.sort, { it.label(artists) }) { f = f.copy(sort = it) }
                    SectionTitle("Reviews")
                    Picker("Rating", DiscoverFilter.ratingChoices, f.minRating,
                        { if (it == 0.0) "Any rating" else "${it.toString().removeSuffix(".0")} stars and up" }) { f = f.copy(minRating = it) }
                    SectionTitle("Genre")
                    Picker("Genre", listOf<String?>(null) + Genres.all, f.genre, { g ->
                        when {
                            g == null -> "Any genre"
                            Genres.families.any { it.genres.first() == g && it.genres.size > 1 } -> "$g (all)"
                            else -> g
                        }
                    }) { f = f.copy(genre = it) }
                    if (artists) {
                        SectionTitle("Service needed")
                        Picker("Type", listOf<ArtistKind?>(null) + ArtistKind.entries, f.artistKind, { it?.label ?: "Any type" }) { f = f.copy(artistKind = it) }
                        Field(f.service, { f = f.copy(service = it) }, "Service (e.g. wedding, 3 hours, open bar)")
                        SectionTitle("Price")
                        Picker("Starting price", DiscoverFilter.priceChoices, f.maxPrice,
                            { if (it == 0.0) "Any price" else "Up to ${money(it)}" }) { f = f.copy(maxPrice = it) }
                    } else {
                        SectionTitle("Venue")
                        Picker("Type", listOf<VenueKind?>(null) + VenueKind.entries, f.venueKind, { it?.label ?: "Any type" }) { f = f.copy(venueKind = it) }
                        Picker("Size", DiscoverFilter.capacityChoices, f.minCapacity, { if (it == 0) "Any size" else "Holds $it+" }) { f = f.copy(minCapacity = it) }
                        Picker("Pays", DiscoverFilter.payChoices, f.minPay, { if (it == 0.0) "Any pay" else "${money(it)}+ a gig" }) { f = f.copy(minPay = it) }
                    }
                }
            }
        }
    }
}

/** The venues' Discover tab: search artists by genre, type and budget. */
@Composable
fun FindArtistsScreen() {
    val nav = LocalNav.current
    var results by remember { mutableStateOf(emptyList<ArtistProfile>()) }
    var genre by remember { mutableStateOf<String?>(null) }
    var kind by remember { mutableStateOf<ArtistKind?>(null) }
    var text by remember { mutableStateOf("") }
    var maxPrice by remember { mutableDoubleStateOf(0.0) }
    var city by remember { mutableStateOf("") }
    var loading by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(genre) {
        loading = true
        try { results = Market.artists(genre); error = null } catch (e: Exception) { error = e.friendly }
        loading = false
    }
    // Artists from the venue's own city come first.
    LaunchedEffect(Unit) { city = runCatching { Market.venue(Session.me)?.city }.getOrNull() ?: "" }
    val shown = ArtistSearch.filter(results, text, city, maxPrice, kind, Session.blocked)
    Screen("Find artists") { pad ->
        LazyColumn(Modifier.padding(pad).fillMaxSize()) {
            item {
                Column(Modifier.padding(horizontal = 16.dp, vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    SearchField(text, { text = it }, "Name, genre or style")
                    Picker("Genre", listOf<String?>(null) + Genres.all, genre, { it ?: "Any genre" }) { genre = it }
                    Picker("Type", listOf<ArtistKind?>(null) + ArtistKind.entries, kind, { it?.label ?: "Any type" }) { kind = it }
                    Picker("Budget", listOf(0.0, 100.0, 200.0, 300.0, 500.0, 750.0, 1000.0, 2000.0), maxPrice,
                        { if (it == 0.0) "Any budget" else "Up to ${money(it)}" }) { maxPrice = it }
                }
            }
            if (shown.isEmpty()) item {
                if (loading) Loading() else Empty("No artists found", Icons.Outlined.MusicNote, error ?: "Try another genre or a wider budget. New artists join every week.")
            }
            items(shown, key = { it.id }) { a -> ArtistRow(a) { nav.push { ArtistProfileView(a) } } }
        }
    }
}

@Composable
fun SearchField(text: String, onChange: (String) -> Unit, placeholder: String) {
    OutlinedTextField(text, onChange, Modifier.fillMaxWidth(), placeholder = { Text(placeholder) },
        leadingIcon = { Icon(Icons.Default.Search, null) }, singleLine = true, shape = RoundedCornerShape(24.dp))
}

@Composable
private fun VenueRow(v: VenueProfile, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().clickable(onClick = onClick).padding(horizontal = 16.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Thumb(v.photoURL, v.name)
        Column(Modifier.weight(1f)) {
            Text(v.name, fontWeight = FontWeight.Bold)
            Footnote(listOf(v.kind.label, v.city, if (v.unclaimed) "Not on Artist Sphere yet" else "").filter { it.isNotEmpty() }.joinToString(" · "))
            if (v.genres.isNotEmpty()) Footnote(v.genres.take(3).joinToString(", "))
        }
        Column(horizontalAlignment = Alignment.End) {
            if (v.capacity > 0) Footnote("${v.capacity} cap")
            if (v.typicalPay.isNotEmpty()) Text(v.typicalPay, style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.Bold, maxLines = 1)
        }
    }
}

@Composable
private fun LabelRow(l: LabelProfile, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().clickable(onClick = onClick).padding(horizontal = 16.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Thumb(l.photoURL, l.name)
        Column(Modifier.weight(1f)) {
            Text(l.name, fontWeight = FontWeight.Bold)
            Footnote(listOf(l.kind.label, l.city, if (l.unclaimed) "Not on Artist Sphere yet" else "").filter { it.isNotEmpty() }.joinToString(" · "))
            if (l.genres.isNotEmpty()) Footnote(l.genres.take(3).joinToString(", "))
        }
        if (l.acceptingDemos && !l.unclaimed) Text("Demos open", style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.Bold, color = Color(0xFF2E7D32))
    }
}

@Composable
private fun ArtistRow(a: ArtistProfile, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().clickable(onClick = onClick).padding(horizontal = 16.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Thumb(a.photoURL, a.name)
        Column(Modifier.weight(1f)) {
            Text(a.name, fontWeight = FontWeight.Bold)
            Footnote(listOf(a.rolesLabel, a.city).filter { it.isNotEmpty() }.joinToString(" · "))
            Footnote(a.genres.take(3).joinToString(", "))
        }
        if (a.minPrice > 0) Column(horizontalAlignment = Alignment.End) {
            Footnote("from")
            Text(money(a.minPrice), fontWeight = FontWeight.Bold)
        }
    }
}

// MARK: Requesting

/** A venue (or label) asking an artist. `date`: the day from an artist's open-date post, if booking from one.
 *  A label also picks where the show is. */
@Composable
fun BookingRequestForm(artist: ArtistProfile, service: Service?, date: Instant? = null) {
    val nav = LocalNav.current
    val scope = rememberCoroutineScope()
    val isLabel = Session.role == Role.LABEL
    var place by remember { mutableStateOf<PostPlace?>(null) }
    var serviceId by remember { mutableStateOf(service?.id ?: "") }
    var start by remember { mutableStateOf(date ?: Gig.nextShowTime()) }
    var loadIn by remember { mutableStateOf<Instant?>(null) }
    var setMinutes by remember { mutableIntStateOf(service?.minutes ?: 60) }
    var offer by remember { mutableDoubleStateOf(service?.price ?: 0.0) }
    var message by remember { mutableStateOf("") }
    val busy = rememberBusy()
    FormScreen("Booking request", "Send", busy.working, offer >= 0, onConfirm = {
        scope.launch {
            busy.run {
                val uid = Session.me
                val s = artist.services.firstOrNull { it.id == serviceId }
                if (isLabel) {
                    val pl = place ?: throw MarketError("Pick where the show is, so ${artist.name} knows where to go.")
                    val l = Market.label(uid)
                    if (l == null || l.problems.isNotEmpty()) throw MarketError("Set up your label's page first (Profile tab), so ${artist.name} knows who's asking.")
                    Market.request(Booking(venueId = uid, artistId = artist.id, venueName = l.name, artistName = artist.name,
                        venueAddress = pl.address.take(300), venueLatitude = pl.latitude, venueLongitude = pl.longitude,
                        venueContactName = l.contactName, venuePhone = l.phone, venueEmail = l.email,
                        serviceName = s?.name ?: "", date = start, loadIn = loadIn, setMinutes = setMinutes, offer = offer, lastBy = uid,
                        bookerRole = Role.LABEL, placeName = pl.name.trim().take(120)), message)
                    nav.pop()
                    return@run
                }
                val v = Market.venue(uid)
                if (v == null || v.problems.isNotEmpty()) throw MarketError("Set up your venue profile first (Profile tab), so ${artist.name} knows who's asking.")
                Market.request(Booking(venueId = uid, artistId = artist.id, venueName = v.name, artistName = artist.name,
                    venueAddress = v.address, venueLatitude = v.latitude, venueLongitude = v.longitude,
                    venueContactName = v.contactName, venuePhone = v.phone, venueEmail = v.email,
                    serviceName = s?.name ?: "", date = start, loadIn = loadIn, setMinutes = setMinutes, offer = offer, lastBy = uid), message)
                nav.pop()
            }
        }
    }) {
        if (isLabel) {
            SectionTitle("Where's the show?")
            LabeledRow(place?.name ?: "Find the venue on Google Maps", place?.address ?: "") {
                nav.push { PlacePicker("Find the venue") { pl -> place = PostPlace(pl.name, pl.address, pl.city, pl.latitude, pl.longitude) } }
            }
            Footnote("Goes in ${artist.name}'s gig tracker with your contact details.")
        }
        SectionTitle("Book ${artist.name}")
        if (artist.services.isNotEmpty()) Picker("Service", artist.services, artist.services.firstOrNull { it.id == serviceId } ?: artist.services.first(),
            { "${it.name} · ${priceText(it.price)}" }) { s ->
            serviceId = s.id
            setMinutes = s.minutes
            if (s.price > 0) offer = s.price
        }
        TimesFields(start, { start = it }, loadIn, { loadIn = it }, setMinutes, { setMinutes = it })
        NumberField(offer, { offer = it }, "Your offer")
        val cents = PayMath.cents(offer)
        if (cents >= PayMath.MIN_CENTS && cents <= PayMath.MAX_CENTS) {
            Footnote("${artist.name} keeps all ${PayMath.format(cents)}. You'd pay ${PayMath.format(PayMath.bankQuote(cents).total)} from a bank account or ${PayMath.format(PayMath.quote(cents).total)} by card, once the gig is booked.")
        }
        SectionTitle("Message")
        Field(message, { message = it }, "Message", singleLine = false, minLines = 4, max = Message.MAX_LENGTH)
        Footnote("The night, the crowd, what you need. ${artist.name} can accept, decline or send a counter offer.")
    }
    Notice(busy.error, "Couldn't send") { busy.error = null }
}

/** The labels' Bookings tab: their requests, with the payments they've sent a tap away. */
@Composable
fun LabelBookingsScreen() {
    val nav = LocalNav.current
    BookingsList(asTab = true) {
        IconButton({ nav.push { PayScreen() } }) { Icon(Icons.Outlined.Paid, "Payments") }
    }
}

/** Set start, an optional load-in, and the set length. */
@Composable
private fun TimesFields(start: Instant, onStart: (Instant) -> Unit, loadIn: Instant?, onLoadIn: (Instant?) -> Unit, minutes: Int, onMinutes: (Int) -> Unit) {
    DateTimeRow("Set starts", start, onStart, notBefore = Instant.now())
    ToggleRow("Load-in time", loadIn != null, { onLoadIn(if (it) start.minusSeconds(3600) else null) })
    if (loadIn != null) DateTimeRow("Load-in", loadIn, { onLoadIn(it) })
    MinutesStepper("Set length", minutes, onChange = onMinutes)
}

// MARK: The list of requests

/** Every booking, grouped by who has to answer. The venues' Requests tab; at the top of Gigs for artists. */
@Composable
fun BookingsList(asTab: Boolean = false, actions: @Composable RowScope.() -> Unit = {}) {
    val nav = LocalNav.current
    val me = Session.me
    val list = BookingsModel.visible(me, Session.blocked)
    val today = LocalDate.now().atStartOfDay(ZoneId.systemDefault()).toInstant()
    val waiting = list.filter { it.waitingOn(me) }
    val open = list.filter { it.status.isOpen && !it.waitingOn(me) }
    val booked = list.filter { it.status == BookingStatus.ACCEPTED && it.date >= today }
    val rest = list.filter { !it.status.isOpen && it !in booked }
    Screen("Requests", back = !asTab, actions = actions, tabRoot = asTab) { pad ->
        LazyColumn(Modifier.padding(pad).fillMaxSize()) {
            if (BookingsModel.loaded && list.isEmpty()) item {
                Empty("No booking requests yet", Icons.Outlined.Inbox,
                    when (Session.role) {
                        Role.ARTIST -> "Pitch a venue (Discover tab), answer a gig opening in your feed, or post your open dates. Venues and labels can also find you."
                        Role.LABEL -> "Find an artist in Discover and tap Request a booking, or book one from an open date in your feed."
                        else -> "Find an artist and tap Request a booking, or post a gig opening and let artists come to you."
                    })
            }
            for ((title, items) in listOf("Waiting on you" to waiting, "Waiting on them" to open, "Booked" to booked, "Past and closed" to rest)) {
                if (items.isEmpty()) continue
                item { SectionTitle(title, Modifier.padding(horizontal = 16.dp)) }
                items(items, key = { title + it.id }) { b -> BookingRow(b, me) { nav.push { BookingDetail(b.id) } } }
            }
        }
    }
}

@Composable
private fun BookingRow(b: Booking, me: String, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().clickable(onClick = onClick).padding(horizontal = 16.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text(b.otherName(me), fontWeight = FontWeight.Bold)
            Footnote(b.date.dateTime())
            if (b.serviceName.isNotEmpty()) Footnote(b.serviceName)
        }
        Column(horizontalAlignment = Alignment.End) {
            Text(money(b.offer))
            Text(b.status.label, style = MaterialTheme.typography.labelSmall, fontWeight = FontWeight.Bold,
                color = when {
                    b.status == BookingStatus.ACCEPTED -> Color(0xFF2E7D32)
                    b.waitingOn(me) -> Color(0xFFE65100)
                    else -> MaterialTheme.colorScheme.onSurfaceVariant
                })
        }
    }
}

// MARK: One booking

@Composable
private fun BookingDetail(id: String) {
    val nav = LocalNav.current
    val scope = rememberCoroutineScope()
    val me = Session.me
    val booking = BookingsModel.all.firstOrNull { it.id == id }
    if (booking == null) {
        Screen("Booking") { pad -> Box(Modifier.padding(pad)) { Empty("Booking not available", Icons.Outlined.Inbox) } }
        return
    }
    var messages by remember { mutableStateOf(emptyList<Message>()) }
    var draft by remember { mutableStateOf("") }
    var confirm by remember { mutableStateOf<BookingAction?>(null) }
    var artist by remember { mutableStateOf<ArtistProfile?>(null) }
    var venue by remember { mutableStateOf<VenueProfile?>(null) }
    var label by remember { mutableStateOf<LabelProfile?>(null) }
    var myReview by remember { mutableStateOf<Review?>(null) }
    var reviewChecked by remember { mutableStateOf(false) }
    val busy = rememberBusy()
    DisposableEffect(id) {
        val l = Market.listenMessages(id) { messages = it }
        onDispose { l.remove() }
    }
    LaunchedEffect(id) {
        if (Session.role?.books == true) artist = runCatching { Market.artist(booking.artistId) }.getOrNull()
        // Both sides need the venue, for the agreement's stage and sound. A label's booking has no room.
        if (booking.byLabel) label = runCatching { Market.label(booking.venueId) }.getOrNull()
        else venue = runCatching { Market.venue(booking.venueId) }.getOrNull()
        if (ReviewRules.canReview(booking, me)) {
            myReview = Social.review(booking.id, me)
            reviewChecked = true
        }
    }
    val actions = BookingRules.actions(booking, me)
    Screen(booking.status.label, actions = { ReportBlockMenu(booking.otherParty(me), "booking:${booking.id}", booking.otherName(me)) { nav.pop() } }) { pad ->
        LazyColumn(Modifier.padding(pad).fillMaxSize().imePadding(), contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            item {
                BookingStub(booking, me)
                // The rest of the details (the stub has the offer, time, length, place and status).
                if (booking.loadIn != null || booking.serviceName.isNotEmpty()) Card {
                    booking.loadIn?.let { LabeledRow("Load-in", it.time()) }
                    if (booking.serviceName.isNotEmpty()) LabeledRow("Service", booking.serviceName)
                }
                if (booking.status.isOpen && !booking.waitingOn(me)) Footnote("Waiting for ${booking.otherName(me)} to answer.")
            }
            if (actions.isNotEmpty()) item {
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    actions.forEach { a ->
                        if (a == BookingAction.ACCEPT) PrimaryButton(BookingRules.label(a, booking, me, money(booking.offer)), enabled = !busy.working) { confirm = a }
                        else SecondaryButton(a.label, enabled = !busy.working) {
                            if (a == BookingAction.COUNTER) nav.push { CounterForm(booking) } else confirm = a
                        }
                    }
                    if (Session.role == Role.ARTIST && BookingAction.ACCEPT in actions) {
                        Footnote("Accepting adds the gig to your Gigs tab with the venue, pay, contact and times filled in.")
                    }
                }
            }
            // What the venue provides, and the whole agreement to share. Before the booking is
            // accepted it's a draft: accepting is both sides agreeing to it.
            if (booking.status == BookingStatus.ACCEPTED || booking.status.isOpen) item {
                val context = LocalContext.current
                val accepted = booking.status == BookingStatus.ACCEPTED
                val room = venue?.let { GigAgreement.Room(it) }
                SectionTitle(if (accepted) "Gig agreement" else "Draft agreement")
                Card {
                    if (room != null && room.lines.isNotEmpty()) room.lines.forEach { (label, value) -> LabeledRow(label, value) }
                    else if (venue != null) Footnote("${booking.venueName} hasn't listed its stage or sound yet. Ask in a message.")
                    TextButton({ share(context, GigAgreement.text(booking, room, ::money)) }) {
                        Icon(Icons.Outlined.Description, null); Text(if (accepted) " Share agreement" else " Share draft agreement")
                    }
                }
                Footnote(if (accepted) "Pay, times, where, what's provided and how changes and cancelling work, all in one place. Save it or send it to your band."
                    else "When this is accepted, these terms are what both sides agreed to. Anything else you need, ask for it in a message or a counter offer.")
            }
            if (booking.status == BookingStatus.ACCEPTED) item {
                val paid = PayModel.forBooking(booking.id)
                SectionTitle("Payment")
                Card {
                    paid.forEach { p -> PaymentRow(p, me) { nav.push { PaymentDetail(p) } } }
                    // The venue pays the artist; the artist just sees the payment arrive.
                    if (PayRules.canPay(Session.role)) TextButton({
                        val other = PayPerson(booking.artistId, booking.artistName, Role.ARTIST)
                        // Offered the agreed fee less what the venue has already sent.
                        val sent = paid.filter { it.from == me && it.status == PaymentStatus.SUCCEEDED }.sumOf { it.amount }
                        val left = maxOf(0, PayMath.cents(booking.offer) - sent)
                        val note = if (booking.serviceName.isEmpty()) "Gig on ${booking.date.date()}" else "${booking.serviceName}, ${booking.date.date()}"
                        nav.push { PayForm(other, PayMath.dollars(left), booking.id, note) }
                    }) { Icon(Icons.Outlined.Paid, null); Text(" Pay ${booking.otherName(me)}") }
                    else if (paid.isEmpty()) Box(Modifier.padding(16.dp)) { Footnote("No payment yet.") }
                }
                Footnote(if (PayRules.canPay(Session.role)) "Pay the artist through Artist Sphere from your bank account or by card. They get the full amount, and the gig is marked paid in their tracker."
                    else "When ${booking.venueName} pays you through Artist Sphere, it shows here and the gig is marked paid in your tracker. Set up payouts in the Pay tab so the money has somewhere to go.")
            }
            if (ReviewRules.canReview(booking, me) && reviewChecked) item {
                val r = myReview
                if (r != null) Row(verticalAlignment = Alignment.CenterVertically) { Text("Your review  "); Stars(r.stars) }
                else Column {
                    TextButton({ nav.push { ReviewForm(booking) { myReview = it } } }) { Icon(Icons.Outlined.StarOutline, null); Text(" Rate ${booking.otherName(me)}") }
                    Footnote("Reviews show on profiles and help artists and venues pick who to work with.")
                }
            }
            item {
                artist?.let { a -> TextButton({ nav.push { ArtistProfileView(a) } }) { Text("View ${a.name}'s profile") } }
                venue?.let { v -> if (Session.role == Role.ARTIST) TextButton({ nav.push { VenueProfileView(v) } }) { Text("View ${v.name}") } }
                label?.let { l -> if (Session.role == Role.ARTIST) TextButton({ nav.push { LabelProfileView(l) } }) { Text("View ${l.name}") } }
            }
            item { SectionTitle("Messages") }
            if (messages.isEmpty()) item { Footnote("No messages yet.") }
            items(messages, key = { it.id }) { m -> MessageBubble(m, m.from == me) }
            item {
                Row(verticalAlignment = Alignment.Bottom) {
                    OutlinedTextField(draft, { draft = it.take(Message.MAX_LENGTH) }, Modifier.weight(1f), placeholder = { Text("Message") }, maxLines = 5)
                    IconButton({
                        val text = draft
                        draft = ""
                        scope.launch { busy.run { Market.send(text, booking.id, me) } }
                    }, enabled = draft.isNotBlank()) { Icon(Icons.Default.ArrowCircleUp, "Send", Modifier.size(32.dp), tint = Pink) }
                }
            }
        }
    }
    confirm?.let { a ->
        val label = BookingRules.label(a, booking, me, money(booking.offer))
        Confirm(label, when (a) {
            BookingAction.ACCEPT -> if (me == booking.venueId) "Book ${booking.artistName} for ${money(booking.offer)} on ${booking.date.dateTime()}? It goes in their gig tracker."
                else "Book this gig for ${money(booking.offer)} on ${booking.date.dateTime()}?"
            BookingAction.DECLINE -> "Turn down this request?"
            else -> if (booking.status == BookingStatus.ACCEPTED) "Cancel a confirmed gig? Let them know why in a message." else "Withdraw your offer?"
        }, label, destructive = a != BookingAction.ACCEPT, onConfirm = { scope.launch { busy.run { Market.answer(booking, a, me) } } }, onDismiss = { confirm = null })
    }
    Notice(busy.error) { busy.error = null }
}

@Composable
fun MessageBubble(m: Message, mine: Boolean) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = if (mine) Arrangement.End else Arrangement.Start) {
        Column(Modifier.fillMaxWidth(0.8f), horizontalAlignment = if (mine) Alignment.End else Alignment.Start) {
            Text(m.text, Modifier.clip(RoundedCornerShape(16.dp)).background(if (mine) Pink else MaterialTheme.colorScheme.surfaceVariant)
                .padding(horizontal = 12.dp, vertical = 8.dp), color = if (mine) OnPink else MaterialTheme.colorScheme.onSurface)
            Text(m.at.dateTime(), style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

@Composable
private fun CounterForm(booking: Booking) {
    val nav = LocalNav.current
    val scope = rememberCoroutineScope()
    var date by remember { mutableStateOf(booking.date) }
    var loadIn by remember { mutableStateOf(booking.loadIn) }
    var setMinutes by remember { mutableIntStateOf(booking.setMinutes) }
    var offer by remember { mutableDoubleStateOf(booking.offer) }
    var note by remember { mutableStateOf("") }
    val busy = rememberBusy()
    FormScreen("Counter offer", "Send", busy.working, offer >= 0, onConfirm = {
        scope.launch {
            busy.run {
                Market.counter(booking, date, loadIn, setMinutes, offer, Session.me)
                val summary = "Counter offer: ${money(offer)}, ${date.dateTime()}."
                Market.send(if (note.isBlank()) summary else summary + "\n" + note, booking.id, Session.me)
                nav.pop()
            }
        }
    }) {
        SectionTitle("Change what you need")
        NumberField(offer, { offer = it }, "Offer")
        TimesFields(date, { date = it }, loadIn, { loadIn = it }, setMinutes, { setMinutes = it })
        Field(note, { note = it }, "Why (optional)", singleLine = false, minLines = 3)
    }
    Notice(busy.error, "Couldn't send") { busy.error = null }
}

// MARK: Messages

/** All my conversations, newest first, with a search and a + to start a new one. */
@Composable
fun InboxScreen() {
    val nav = LocalNav.current
    val me = Session.me
    var search by rememberSaveable { mutableStateOf("") }
    val all = Inbox.visible(ConnectModel.chats, me, Session.blocked)
    val key = search.searchKey
    val chats = if (key.isEmpty()) all else all.filter { (it.otherName(me) + " " + it.lastText).searchKey.contains(key) }
    Screen("Messages", tabRoot = true, actions = {
        IconButton({ nav.push { NewMessageScreen() } }) { Icon(Icons.Default.Add, "New message") }
    }) { pad ->
        LazyColumn(Modifier.padding(pad).fillMaxSize()) {
            if (all.isNotEmpty()) item {
                Box(Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) { SearchField(search, { search = it }, "Search messages") }
            }
            if (all.isNotEmpty() && chats.isEmpty()) item { Empty("No results", Icons.Default.Search, "Nothing matches \"$search\".") }
            if (all.isEmpty()) item {
                Empty("No messages yet", Icons.AutoMirrored.Outlined.Send, when (Session.role) {
                    Role.ARTIST -> "Open any venue or artist and tap Message to say hi, ask about the room or plan a night together."
                    Role.VENUE -> "Open any artist and tap Message to ask about their sound, their dates or their price."
                    Role.LABEL -> "Open any artist and tap Message to talk releases, dates or a booking. Demos artists send you land here too."
                    else -> "Tap + to message any artist or venue to ask about a show."
                })
            }
            items(chats, key = { it.id }) { c ->
                val unread = c.isUnread(me)
                Row(Modifier.fillMaxWidth().clickable { nav.push { ChatScreen(c) } }.padding(horizontal = 16.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Avatar(c.otherPhoto(me), c.otherName(me), 48.dp)
                    Column(Modifier.weight(1f)) {
                        Row {
                            Text(c.otherName(me), Modifier.weight(1f), fontWeight = FontWeight.Bold)
                            Footnote(c.lastAt.relative())
                        }
                        Text((if (c.lastFrom == me) "You: " else "") + c.lastText, maxLines = 2, overflow = TextOverflow.Ellipsis,
                            style = MaterialTheme.typography.bodyMedium, fontWeight = if (unread) FontWeight.SemiBold else null,
                            color = if (unread) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                    if (unread) Box(Modifier.size(10.dp).clip(CircleShape).background(LaserCyan))
                }
            }
        }
    }
}

/**
 * Pick anyone to message: every listed artist and venue, searchable (fans have no profiles to find,
 * so they're reached by replying). Picking one opens the chat in its place.
 */
@Composable
fun NewMessageScreen() {
    val nav = LocalNav.current
    var people by remember { mutableStateOf<List<Identity>?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    var search by remember { mutableStateOf("") }
    LaunchedEffect(Unit) {
        try {
            // Labels came later: if they can't load, everyone else still shows.
            val list = Market.artists(null).map { it.identity } + Social.venues().map { it.identity } +
                runCatching { Social.labels() }.getOrDefault(emptyList()).map { it.identity }
            people = list.sortedBy { it.name.lowercase() }
        } catch (e: Exception) { error = e.friendly; people = emptyList() }
    }
    val hidden = Session.blocked + Session.me
    val key = search.searchKey
    val shown = people.orEmpty().filter { it.uid !in hidden && (key.isEmpty() || (it.name + " " + it.city).searchKey.contains(key)) }
    Screen("New message") { pad ->
        LazyColumn(Modifier.padding(pad).fillMaxSize()) {
            item { Box(Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) { SearchField(search, { search = it }, "Search artists, venues and labels") } }
            if (people == null) item { Loading() }
            else if (shown.isEmpty()) item {
                Empty(if (search.isEmpty()) "Nobody to show" else "No results", Icons.Outlined.Group,
                    error ?: if (search.isEmpty()) "Artists, venues and labels show up here once they publish a profile." else "Nothing matches \"$search\".")
            }
            items(shown, key = { it.uid }) { p ->
                Row(Modifier.fillMaxWidth().clickable { nav.pop(); nav.push { ChatOpener(p) } }.padding(horizontal = 16.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Avatar(p.photoURL, p.name, 44.dp)
                    Column {
                        Text(p.name, fontWeight = FontWeight.Bold)
                        Footnote(listOf(p.role.label, p.city).filter { it.isNotEmpty() }.joinToString(" · "))
                    }
                }
            }
        }
    }
}

@Composable
fun ChatScreen(chat: Chat) {
    val nav = LocalNav.current
    val scope = rememberCoroutineScope()
    val me = Session.me
    val other = chat.other(me)
    var messages by remember { mutableStateOf(emptyList<Message>()) }
    var draft by remember { mutableStateOf("") }
    val busy = rememberBusy()
    val list = rememberLazyListState()
    DisposableEffect(chat.id) {
        val l = Connect.listenMessages(chat.id) { messages = it }
        scope.launch { Connect.markRead(chat.id, me) }
        onDispose { l.remove() }
    }
    LaunchedEffect(messages) {
        if (messages.isNotEmpty()) list.animateScrollToItem(messages.size)
        if (messages.lastOrNull()?.from?.let { it != me } == true) Connect.markRead(chat.id, me)
    }
    val blocked = other in Session.blocked
    Screen(chat.otherName(me), actions = { ReportBlockMenu(other, "chat:${chat.id}", chat.otherName(me)) }, bottomBar = {
        if (blocked) Box(Modifier.padding(16.dp)) { Footnote("You blocked ${chat.otherName(me)}. Unblock in Profile → Blocked to message again.") }
        else Row(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surface).imePadding().padding(12.dp), verticalAlignment = Alignment.Bottom) {
            OutlinedTextField(draft, { draft = it.take(Message.MAX_LENGTH) }, Modifier.weight(1f), placeholder = { Text("Message") }, maxLines = 5)
            IconButton({
                val text = draft
                draft = ""
                scope.launch {
                    try { Connect.send(text, chat.id, me) } catch (e: Exception) { draft = text; busy.error = e.friendly }
                }
            }, enabled = draft.isNotBlank()) { Icon(Icons.Default.ArrowCircleUp, "Send", Modifier.size(32.dp), tint = Pink) }
        }
    }) { pad ->
        LazyColumn(Modifier.padding(pad).fillMaxSize(), list, contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            item {
                // Fans have no profile page, so their name is just a header.
                val linked = chat.otherRole(me).hasProfile
                Column(Modifier.fillMaxWidth().clickable(enabled = linked) { nav.push { ProfileScreen(other, chat.otherRole(me)) } }.padding(vertical = 12.dp),
                    horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Avatar(chat.otherPhoto(me), chat.otherName(me), 64.dp)
                    Text(chat.otherName(me), fontWeight = FontWeight.Bold)
                    if (linked) Text("View profile", color = Pink, style = MaterialTheme.typography.labelMedium)
                    else Footnote(chat.otherRole(me).label)
                    if (messages.isEmpty()) Footnote("Say hi. Keep it about gigs and music: messages can be reported.")
                }
            }
            items(messages, key = { it.id }) { m -> MessageBubble(m, m.from == me) }
        }
    }
    Notice(busy.error, "Couldn't send") { busy.error = null }
}

/** Opens (or starts) the chat with someone, then shows it. */
@Composable
fun ChatOpener(target: Identity) {
    var chat by remember { mutableStateOf<Chat?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(target.uid) {
        try {
            if (SocialModel.me == null) SocialModel.refresh()
            val me = SocialModel.me
            if (me == null) error = if (Session.role == Role.FAN) "Add your name in the Profile tab first, so ${target.name} knows who's writing."
                else "Set up your profile first (Profile tab), so ${target.name} knows who's writing."
            else chat = Connect.open(target, me)
        } catch (e: Exception) { error = e.friendly }
    }
    chat?.let { ChatScreen(it) } ?: Screen(target.name) { pad ->
        Box(Modifier.padding(pad)) { if (error != null) Empty("Can't message yet", Icons.AutoMirrored.Outlined.Send, error) else Loading() }
    }
}

// MARK: Activity

@Composable
fun ActivityScreen() {
    val nav = LocalNav.current
    val seenBefore = remember { ConnectModel.seen }
    LaunchedEffect(Unit) { ConnectModel.markActivitySeen() }
    val list = ActivityFeed.visible(ConnectModel.activity, Session.blocked)
    Screen("Activity") { pad ->
        LazyColumn(Modifier.padding(pad).fillMaxSize()) {
            if (list.isEmpty()) item {
                Empty("Nothing yet", Icons.Outlined.Notifications, "Likes, comments, tags, new followers and reviews show up here. Post a clip or a gig to get things going.")
            }
            items(list, key = { it.id }) { a ->
                Row(Modifier.fillMaxWidth().clickable {
                    when (a.kind) {
                        ActivityKind.LIKE, ActivityKind.COMMENT, ActivityKind.TAG -> nav.push { PostLoader(a.postId) }
                        ActivityKind.FOLLOW, ActivityKind.REVIEW -> nav.push { ProfileScreen(a.from, a.fromRole) }
                    }
                }.padding(horizontal = 16.dp, vertical = 10.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Box {
                        Avatar(a.fromPhotoURL, a.fromName, 44.dp)
                        val (icon, color) = when (a.kind) {
                            ActivityKind.LIKE -> Icons.Default.Favorite to NeonMagenta
                            ActivityKind.COMMENT -> Icons.Default.ChatBubble to Color(0xFF2196F3)
                            ActivityKind.FOLLOW -> Icons.Default.PersonAdd to Pink
                            ActivityKind.REVIEW -> Icons.Default.Star to Color(0xFFFF9800)
                            ActivityKind.TAG -> Icons.Default.AccountBox to Color(0xFF4CAF50)
                        }
                        Icon(icon, null, Modifier.align(Alignment.BottomEnd).offset(4.dp, 4.dp).size(20.dp).clip(CircleShape).background(color).padding(3.dp), tint = Color.White)
                    }
                    Column(Modifier.weight(1f)) {
                        Text(androidx.compose.ui.text.buildAnnotatedString {
                            pushStyle(androidx.compose.ui.text.SpanStyle(fontWeight = FontWeight.Bold)); append(a.fromName); pop()
                            append(" ${a.summary}")
                        }, style = MaterialTheme.typography.bodyMedium, maxLines = 3, overflow = TextOverflow.Ellipsis)
                        Footnote(a.at.relative())
                    }
                    if (a.at > seenBefore) Box(Modifier.padding(top = 6.dp).size(8.dp).clip(CircleShape).background(LaserCyan))
                }
            }
        }
    }
}

/**
 * The top of a booking, shaped like a ticket stub (branding/redesign/board.png): who it's with
 * above the tear line, and the deal below it with the offer as the biggest thing on screen.
 */
@Composable
private fun BookingStub(booking: Booking, me: String) {
    val waiting = booking.status.isOpen && booking.waitingOn(me)
    val statusColor = when {
        booking.status == BookingStatus.ACCEPTED -> Color(0xFF30D158)
        waiting -> Color(0xFFFF9F0A)
        else -> TextSecondary
    }
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(24.dp)).background(Raised)) {
        Row(Modifier.padding(18.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Avatar("", booking.otherName(me), 48.dp)
            Column {
                Text(booking.otherName(me), fontWeight = FontWeight.Bold)
                Footnote(when {
                    me == booking.venueId -> "You asked to book them"
                    booking.byLabel -> "A label wants to book you"
                    else -> "Wants to book you"
                })
            }
        }
        // The tear line, with a notch cut into each side.
        Box(Modifier.fillMaxWidth().height(22.dp)) {
            androidx.compose.foundation.Canvas(Modifier.fillMaxSize()) {
                drawLine(BorderLine, androidx.compose.ui.geometry.Offset(20.dp.toPx(), size.height / 2),
                    androidx.compose.ui.geometry.Offset(size.width - 20.dp.toPx(), size.height / 2), strokeWidth = 1.5.dp.toPx(),
                    pathEffect = androidx.compose.ui.graphics.PathEffect.dashPathEffect(floatArrayOf(5.dp.toPx(), 5.dp.toPx())))
                drawCircle(Color.Black, 11.dp.toPx(), androidx.compose.ui.geometry.Offset(0f, size.height / 2))
                drawCircle(Color.Black, 11.dp.toPx(), androidx.compose.ui.geometry.Offset(size.width, size.height / 2))
            }
        }
        Column(Modifier.padding(start = 18.dp, end = 18.dp, top = 8.dp, bottom = 18.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Column {
                Footnote(if (booking.status == BookingStatus.COUNTERED) "Counter offer" else "Offer")
                Text(money(booking.offer), color = Pink, fontFamily = ArchivoExpanded, fontWeight = FontWeight.Black, fontSize = 36.sp, maxLines = 1)
            }
            Row(horizontalArrangement = Arrangement.spacedBy(24.dp)) {
                StubFact("Set starts", booking.date.dateTime())
                if (booking.setMinutes > 0) StubFact("Length", GigPlan.setLength(booking.setMinutes))
            }
            if (booking.byLabel || booking.whereName.isNotEmpty()) {
                StubFact("Where", listOf(booking.whereName, booking.venueAddress).filter { it.isNotEmpty() }.joinToString(", "))
            }
            Row(Modifier.border(1.5.dp, statusColor.copy(alpha = 0.5f), CircleShape).padding(horizontal = 10.dp, vertical = 5.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Box(Modifier.size(7.dp).clip(CircleShape).background(statusColor))
                Text(if (waiting) "Needs your answer" else booking.status.label, color = statusColor, fontWeight = FontWeight.Bold, fontSize = 13.sp)
            }
        }
    }
}

@Composable
private fun StubFact(title: String, value: String) {
    Column {
        Footnote(title)
        Text(value, fontWeight = FontWeight.SemiBold, style = MaterialTheme.typography.bodyMedium)
    }
}
