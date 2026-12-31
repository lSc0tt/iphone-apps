package com.loganscott.gigbook.ui

import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.layout
import androidx.compose.ui.layout.ContentScale
import coil3.compose.AsyncImage
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Send
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.foundation.border
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.sp
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.loganscott.gigbook.data.*
import com.loganscott.gigbook.logic.*
import kotlinx.coroutines.launch

// MARK: Shared pieces

/** Picks a photo and uploads it, then sets the URL. */
@Composable
fun PhotoRow(url: String, name: String, uid: String, onChange: (String) -> Unit) {
    val scope = rememberCoroutineScope()
    var uploading by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val pick = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri != null) scope.launch {
            uploading = true
            try { onChange(Market.uploadPhoto(uri, uid)) } catch (e: Exception) { error = e.friendly }
            uploading = false
        }
    }
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
        Avatar(url, name, 72.dp)
        TextButton({ pick.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)) }, enabled = !uploading) {
            Text(if (url.isEmpty()) "Add a photo" else "Change photo")
        }
        if (uploading) CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
    }
    Notice(error, "Couldn't upload the photo") { error = null }
}

// MARK: Artist

@Composable
fun ArtistProfileEditor(uid: String, start: ArtistProfile, onSaved: (ArtistProfile) -> Unit) {
    val nav = LocalNav.current
    val scope = rememberCoroutineScope()
    var p by remember { mutableStateOf(start) }
    val savedWork = remember { start.work }
    val uploaded = remember { mutableStateListOf<PortfolioItem>() }
    val savedMusic = remember { start.music }
    val uploadedTracks = remember { mutableStateListOf<Track>() }
    var uploading by remember { mutableStateOf(false) }
    val busy = rememberBusy()

    fun cancel() {
        val unsaved = uploaded.toList()
        val unsavedTracks = uploadedTracks.toList()
        if (unsaved.isNotEmpty() || unsavedTracks.isNotEmpty()) Backend.scope.launchCatching {
            Uploads.deleteFiles(unsaved, uid)
            Uploads.deleteTrackFiles(unsavedTracks, uid)
        }
        nav.pop()
    }

    FormScreen("Your artist profile", "Save", busy.working, !uploading, onCancel = ::cancel, onConfirm = {
        if (p.problems.isNotEmpty()) { busy.error = p.problems.joinToString("\n"); return@FormScreen }
        scope.launch {
            busy.run {
                val saved = p.prepared(uid)
                Market.save(p, uid)
                val gone = Portfolio.removed(savedWork + uploaded, saved.work)
                val goneTracks = Music.removed(savedMusic + uploadedTracks, saved.music)
                Backend.scope.launchCatching {
                    Uploads.deleteFiles(gone, uid)
                    Uploads.deleteTrackFiles(goneTracks, uid)
                }
                onSaved(saved)
                nav.pop()
            }
        }
    }) {
        PhotoRow(p.photoURL, p.name, uid) { p = p.copy(photoURL = it) }
        Field(p.name, { p = p.copy(name = it) }, if (p.isPerformer) "Artist or band name" else "Your name or business name", max = 80)
        RolePicker(p.roles) { p = p.withRoles(it) }
        CityRow("City you're based in", p.city) { p = p.copy(city = it) }
        if (p.isPerformer || p.genres.isNotEmpty()) GenrePicker(p.genres) { p = p.copy(genres = it) }
        SectionTitle("About")
        Field(p.bio, { p = p.copy(bio = it) }, "Bio", singleLine = false, minLines = 4, max = 2000)
        MusicEditor(p.music, { p = p.copy(tracks = it) }, uid, { uploading = it }) { uploadedTracks += it }
        // Photos and videos go in posts now; ones added here before can still be removed.
        if (p.work.isNotEmpty()) PortfolioEditor(p.work, { p = p.copy(portfolio = it) }, uid, Role.ARTIST, { uploading = it }, canAdd = false) { uploaded += it }
        SectionTitle("Services and prices")
        p.services.forEachIndexed { i, s ->
            Row(Modifier.fillMaxWidth().clickable {
                nav.push { ServiceEditor(s) { new -> p = p.copy(services = p.services.toMutableList().also { it[i] = new }) } }
            }.padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Text(s.name.ifEmpty { "New service" })
                    if (s.minutes > 0) Footnote(GigPlan.setLength(s.minutes))
                }
                Text(priceText(s.price))
                IconButton({ p = p.copy(services = p.services.filterIndexed { j, _ -> j != i }) }) { Icon(Icons.Default.Delete, "Remove") }
            }
        }
        TextButton({
            val s = Service()
            p = p.copy(services = p.services + s)
            val i = p.services.lastIndex
            nav.push { ServiceEditor(s) { new -> p = p.copy(services = p.services.toMutableList().also { it[i] = new }) } }
        }) { Icon(Icons.Default.Add, null); Text(" Add a service") }
        Footnote("What a venue can book you for, with a starting price. Leave the price at 0 to show \"Ask\".")
        SectionTitle("Links")
        Field(p.instagram, { p = p.copy(instagram = it) }, "Instagram @handle")
        Field(p.soundcloud, { p = p.copy(soundcloud = it) }, "SoundCloud link")
        Field(p.spotify, { p = p.copy(spotify = it) }, "Spotify link")
        Field(p.youtube, { p = p.copy(youtube = it) }, "YouTube link")
        Field(p.website, { p = p.copy(website = it) }, "Website")
        ToggleRow("Show me in venue searches", p.published, { p = p.copy(published = it) })
        Footnote("Turn this off to take a break from new requests. Your profile stays saved.")
    }
    Notice(busy.error, "Almost there") { busy.error = null }
}

@Composable
private fun ServiceEditor(start: Service, onChange: (Service) -> Unit) {
    var s by remember { mutableStateOf(start) }
    LaunchedEffect(s) { onChange(s) }
    Screen("Service") { pad ->
        FormColumn(pad) {
            Field(s.name, { s = s.copy(name = it) }, "Name, like \"DJ set\" or \"Full band, 3 sets\"", max = 80)
            MinutesStepper("Length", s.minutes) { s = s.copy(minutes = it) }
            NumberField(s.price, { s = s.copy(price = it) }, "Starting price")
            Field(s.details, { s = s.copy(details = it) }, "Details", singleLine = false, minLines = 3, max = 500)
        }
    }
}

// MARK: Venue

@Composable
fun VenueProfileEditor(uid: String, start: VenueProfile, onSaved: (VenueProfile) -> Unit) {
    val nav = LocalNav.current
    val scope = rememberCoroutineScope()
    var p by remember { mutableStateOf(start) }
    val savedWork = remember { start.work }
    val uploaded = remember { mutableStateListOf<PortfolioItem>() }
    var uploading by remember { mutableStateOf(false) }
    val busy = rememberBusy()

    FormScreen("Your venue", "Save", busy.working, !uploading, onCancel = {
        val unsaved = uploaded.toList()
        if (unsaved.isNotEmpty()) Backend.scope.launchCatching { Uploads.deleteFiles(unsaved, uid) }
        nav.pop()
    }, onConfirm = {
        if (p.problems.isNotEmpty()) { busy.error = p.problems.joinToString("\n"); return@FormScreen }
        scope.launch {
            busy.run {
                val saved = p.prepared(uid)
                Market.save(p, uid)
                Backend.scope.launchCatching { Uploads.deleteFiles(Portfolio.removed(savedWork + uploaded, saved.work), uid) }
                onSaved(saved)
                nav.pop()
            }
        }
    }) {
        PhotoRow(p.photoURL, p.name, uid) { p = p.copy(photoURL = it) }
        Field(p.name, { p = p.copy(name = it) }, "Venue name", max = 80)
        Picker("Type", VenueKind.entries, p.kind, { it.label }) { p = p.copy(kind = it) }
        LabeledRow(p.address.ifEmpty { "Find the address on Google Maps" }, p.city) {
            nav.push {
                PlacePicker("Find your venue") { pl ->
                    p = p.copy(name = p.name.ifEmpty { pl.name }, address = pl.address, city = pl.city.ifEmpty { p.city },
                        latitude = pl.latitude, longitude = pl.longitude)
                }
            }
        }
        Field(p.city, { p = p.copy(city = it) }, "City", max = 80)
        IntField(p.capacity, { p = p.copy(capacity = it) }, "Capacity")
        GenrePicker(p.genres) { p = p.copy(genres = it) }
        SectionTitle("About the room")
        Field(p.about, { p = p.copy(about = it) }, "About", singleLine = false, minLines = 3, max = 2000)
        PortfolioEditor(p.work, { p = p.copy(portfolio = it) }, uid, Role.VENUE, { uploading = it }) { uploaded += it }
        SectionTitle("Stage and gear")
        Field(p.stage, { p = p.copy(stage = it) }, "Stage (size, riser, DJ booth...)", singleLine = false, max = 1000)
        Field(p.soundSystem, { p = p.copy(soundSystem = it) }, "Sound system (PA, mixer, monitors)", singleLine = false, max = 1000)
        Field(p.backline, { p = p.copy(backline = it) }, "Backline (drums, amps, decks, CDJs)", singleLine = false, max = 1000)
        SectionTitle("Booking")
        Field(p.hours, { p = p.copy(hours = it) }, "Music nights (e.g. Thu-Sat, 9 pm-2 am)", max = 80)
        Field(p.typicalPay, { p = p.copy(typicalPay = it) }, "Typical pay (e.g. $200-400 + bar tab)", max = 80)
        SectionTitle("Contact")
        Field(p.contactName, { p = p.copy(contactName = it) }, "Booking contact name", max = 80)
        Field(p.phone, { p = p.copy(phone = it) }, "Phone", keyboard = androidx.compose.ui.text.input.KeyboardType.Phone, max = 80)
        Field(p.email, { p = p.copy(email = it) }, "Email", keyboard = androidx.compose.ui.text.input.KeyboardType.Email)
        Field(p.website, { p = p.copy(website = it) }, "Website")
        Field(p.instagram, { p = p.copy(instagram = it) }, "Instagram @handle")
        Footnote("Shown to artists on Artist Sphere.")
        ToggleRow("Show the venue to artists", p.published, { p = p.copy(published = it) })
    }
    Notice(busy.error, "Almost there") { busy.error = null }
}

// MARK: Profile pages

/** An artist's profile. Venues and labels see Request a booking. `onEdit` is set on your own profile in the Profile tab. */
@Composable
fun ArtistProfileView(artist: ArtistProfile, onEdit: (() -> Unit)? = null, extraActions: @Composable RowScope.() -> Unit = {}) {
    val nav = LocalNav.current
    val stats = remember(artist.id) { ProfileSocial(artist.id) }
    val isMine = Session.me == artist.id
    val canBook = Session.role?.books == true && !isMine
    ProfilePage(
        artist.identity, listOf(artist.rolesLabel, artist.city).filter { it.isNotEmpty() }.joinToString(" · "),
        if (artist.minPrice > 0) "From ${money(artist.minPrice)}" else "", artist.bio, artist.genres, artist.work, "Work", stats,
        actions = {
            if (isMine) {
                if (onEdit != null) OwnProfileButtons("Edit profile", artist.published, "Listed in venue searches" to "Hidden from venue searches", onEdit) {
                    nav.push { ComposeScreen { stats.added(it); stats.tab = ProfileTab.POSTS } }
                }
            } else {
                FollowButtons(stats, artist.identity)
                if (canBook) PrimaryButton("Request a booking", icon = Icons.Default.EventAvailable) {
                    nav.push { BookingRequestForm(artist, artist.services.firstOrNull()) }
                }
            }
        },
        services = {
            if (artist.services.isEmpty()) {
                Empty(if (isMine) "List your services" else "No services listed", Icons.Outlined.Sell,
                    if (isMine) "Add what you offer and your prices in Edit profile. Venues and labels can tap one to book it."
                    else "${artist.name} hasn't listed services and prices yet.")
            } else AboutSection(if (canBook) "Tap one to book it" else "Services and prices") {
                artist.services.forEach { s ->
                    Column(Modifier.fillMaxWidth().clickable(enabled = canBook) { nav.push { BookingRequestForm(artist, s) } }) {
                        Row {
                            Text(s.name, Modifier.weight(1f), fontWeight = FontWeight.Bold)
                            Text(priceText(s.price))
                        }
                        if (s.minutes > 0) Footnote(GigPlan.setLength(s.minutes))
                        if (s.details.isNotEmpty()) Text(s.details, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
            }
        },
        about = {
            val links = listOf(Links.instagram(artist.instagram), Links.url(artist.soundcloud), Links.url(artist.spotify),
                Links.url(artist.youtube), Links.url(artist.website))
            if (links.any { it != null }) AboutSection("Listen and follow") {
                LinkRow("Instagram", Icons.Outlined.CameraAlt, links[0])
                LinkRow("SoundCloud", Icons.Outlined.GraphicEq, links[1])
                LinkRow("Spotify", Icons.Outlined.MusicNote, links[2])
                LinkRow("YouTube", Icons.Outlined.PlayCircle, links[3])
                LinkRow("Website", Icons.Outlined.Language, links[4])
            } else Footnote("Nothing here yet.")
        },
        title = artist.name,
        topActions = {
            extraActions()
            if (!isMine) ReportBlockMenu(artist.id, "artist", artist.name) { nav.pop() }
        },
        live = if (artist.published && artist.services.isNotEmpty()) "Taking bookings" else null,
        music = artist.music,
    )
}

/** A venue's page, with its contact details and location under About. */
@Composable
fun VenueProfileView(venue: VenueProfile, onEdit: (() -> Unit)? = null, extraActions: @Composable RowScope.() -> Unit = {}) {
    val nav = LocalNav.current
    val stats = remember(venue.id) { ProfileSocial(venue.id) }
    val isMine = Session.me == venue.id
    ProfilePage(
        venue.identity, listOf(venue.kind.label, venue.city).filter { it.isNotEmpty() }.joinToString(" · "),
        if (venue.capacity > 0) "Capacity ${venue.capacity}" else "", venue.about, venue.genres, venue.work, "The room", stats,
        actions = {
            if (isMine) {
                if (onEdit != null) OwnProfileButtons("Edit venue", venue.published, "Visible to artists" to "Hidden from artists", onEdit) {
                    nav.push { ComposeScreen { stats.added(it); stats.tab = ProfileTab.POSTS } }
                }
            } else if (venue.unclaimed) {
                UnclaimedVenueNote()
            } else {
                FollowButtons(stats, venue.identity)
                if (Session.role == Role.ARTIST) PrimaryButton("Ask to play here", icon = Icons.Default.EventAvailable) { nav.push { PitchForm(venue) } }
            }
        },
        services = null,
        about = {
            val place = PostPlace.of(venue)
            if (place != null) AboutSection("Where") { PlaceCard(place) }
            else if (venue.address.isNotEmpty()) AboutSection("Where") { Text(venue.address) }
            val details = listOf("Stage" to venue.stage, "Sound system" to venue.soundSystem, "Backline" to venue.backline,
                "Music nights" to venue.hours, "Typical pay" to venue.typicalPay).filter { it.second.isNotEmpty() }
            if (details.isNotEmpty()) AboutSection("Details") {
                details.forEach { (k, v) -> Column { Footnote(k); Text(v) } }
            }
            AboutSection("Contact") {
                if (venue.contactName.isNotEmpty()) LabeledRow("Booking", venue.contactName)
                LinkRow(venue.phone, Icons.Outlined.Phone, GigPlan.phoneURL(venue.phone))
                LinkRow(venue.email, Icons.Outlined.Email, GigPlan.emailURL(venue.email))
                LinkRow("Website", Icons.Outlined.Language, Links.url(venue.website))
                LinkRow("Instagram", Icons.Outlined.CameraAlt, Links.instagram(venue.instagram))
            }
        },
        title = venue.name,
        topActions = {
            extraActions()
            if (!isMine) ReportBlockMenu(venue.id, "venue", venue.name) { nav.pop() }
        },
    )
}

@Composable
private fun OwnProfileButtons(editTitle: String, listed: Boolean, text: Pair<String, String>, onEdit: () -> Unit, onCompose: () -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            SecondaryButton(editTitle, Modifier.weight(1f), onClick = onEdit)
            SecondaryButton("New post", Modifier.weight(1f), icon = Icons.Default.Add, onClick = onCompose)
        }
        Row(verticalAlignment = Alignment.CenterVertically) {
            Icon(if (listed) Icons.Outlined.Visibility else Icons.Outlined.VisibilityOff, null, Modifier.size(14.dp),
                tint = if (listed) Color(0xFF2E7D32) else Color(0xFFE65100))
            Spacer(Modifier.width(4.dp))
            Footnote(if (listed) text.first else text.second, if (listed) Color(0xFF2E7D32) else Color(0xFFE65100))
        }
    }
}

/**
 * An Instagram-style profile in the v2 design boards' look (board 6), like the iPhone's ProfilePage: a lit
 * magenta/pink/cyan header with the name huge and faded across it, the avatar with a cyan ring when
 * `live` ("Taking bookings", "Taking demos"), mono readouts, compact buttons, Music and Work, then
 * labelled tabs with a pink underline.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun ProfilePage(
    identity: Identity, subtitle: String, headline: String, bio: String, genres: List<String>, work: List<PortfolioItem>,
    workTitle: String, stats: ProfileSocial, actions: @Composable () -> Unit, services: (@Composable () -> Unit)?,
    about: @Composable () -> Unit, title: String, topActions: @Composable RowScope.() -> Unit,
    live: String? = null, music: List<Track> = emptyList(),
) {
    val nav = LocalNav.current
    val isMine = Session.me == identity.uid
    val tabs = ProfileTab.shown(services != null)
    var bioExpanded by remember { mutableStateOf(false) }
    LaunchedEffect(identity.uid) { stats.load(Session.blocked) }

    Screen(title, actions = topActions) { pad ->
        LazyColumn(Modifier.padding(pad).fillMaxSize()) {
            item {
                // Their first work photo (for a venue with none, its picture) under a lit wash, with the
                // name huge and faded across it, fading into black so the avatar can sit over its edge.
                val cover = work.firstOrNull { it.kind == PortfolioItem.Kind.PHOTO }?.url
                    ?: identity.photoURL.takeIf { identity.role == Role.VENUE && it.isNotEmpty() }
                Box(Modifier.fillMaxWidth().height(170.dp).clipToBounds()
                    .background(androidx.compose.ui.graphics.Brush.linearGradient(listOf(
                        NeonMagenta.copy(alpha = 0.75f), Pink.copy(alpha = 0.45f), LaserCyan.copy(alpha = 0.35f))))) {
                    if (cover != null) AsyncImage(cover, null, Modifier.fillMaxSize().alpha(0.6f), contentScale = ContentScale.Crop)
                    Text(identity.name.uppercase(), Modifier.align(Alignment.BottomStart).wrapContentWidth(Alignment.Start, unbounded = true)
                        .offset(x = (-8).dp, y = 18.dp),
                        color = Color.White.copy(alpha = 0.12f), fontFamily = ArchivoExpanded, fontWeight = FontWeight.Black,
                        fontSize = 96.sp, maxLines = 1, softWrap = false)
                    Box(Modifier.fillMaxSize().background(androidx.compose.ui.graphics.Brush.verticalGradient(0.5f to Color.Transparent, 1f to Color.Black)))
                }
                Column(Modifier.padding(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 12.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    // Pulled up over the cover by 56 dp, taking that much less room below it. A cyan ring when live.
                    Box(Modifier.layout { m, c ->
                            val p = m.measure(c)
                            val lift = 56.dp.roundToPx()
                            layout(p.width, p.height - lift) { p.place(0, -lift) }
                        }.size(100.dp).clip(CircleShape).background(if (live != null) LaserCyan else Color.Black).padding(3.dp)
                        .clip(CircleShape).background(Color.Black), contentAlignment = Alignment.Center) {
                        Avatar(identity.photoURL, identity.name, 88.dp)
                    }
                    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            Text(identity.name, Modifier.weight(1f, fill = false), fontFamily = ArchivoExpanded, fontWeight = FontWeight.ExtraBold,
                                fontSize = 24.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
                            if (live != null) LiveTag(live)
                        }
                        if (subtitle.isNotEmpty()) Text(subtitle, style = MaterialTheme.typography.bodyMedium, color = TextSecondary)
                        // Short mono readouts instead of a paragraph, each one tappable.
                        Row(Modifier.horizontalScroll(rememberScrollState()).padding(vertical = 2.dp), horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                            Readout(stats.postCount, "post", "posts", stats.loaded) { stats.tab = ProfileTab.POSTS }
                            Readout(stats.followers, "follower", "followers", stats.loaded) { nav.push { FollowList(identity.uid, true) } }
                            Readout(stats.followingCount, "following", "following", stats.loaded) { nav.push { FollowList(identity.uid, false) } }
                            val r = stats.rating
                            if (r.count > 0) Text("${r.short} RATING", Modifier.clickable { stats.tab = ProfileTab.REVIEWS }
                                .semantics { contentDescription = "${r.short} stars from ${r.count} reviews" },
                                color = LaserCyan, fontFamily = FontFamily.Monospace, fontWeight = FontWeight.SemiBold, fontSize = 13.sp, maxLines = 1)
                        }
                        val record = TrackRecord(stats.reviews, identity.role).label
                        if (record.isNotEmpty()) Row(Modifier.semantics(mergeDescendants = true) { contentDescription = "Track record: $record" },
                            verticalAlignment = Alignment.CenterVertically) {
                            Icon(Icons.Default.Verified, null, Modifier.size(16.dp), tint = TextSecondary)
                            Text(" $record", style = MaterialTheme.typography.bodyMedium, color = TextSecondary)
                        }
                        if (headline.isNotEmpty()) Text(headline, color = PinkSecondary, fontFamily = FontFamily.Monospace,
                            fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
                        if (bio.isNotEmpty()) Text(bio, Modifier.clickable { bioExpanded = !bioExpanded }, style = MaterialTheme.typography.bodyMedium,
                            maxLines = if (bioExpanded) Int.MAX_VALUE else 4, overflow = TextOverflow.Ellipsis)
                        if (genres.isNotEmpty()) GenreTags(genres)
                    }
                    // Compact buttons (Edit profile, New post, Follow, Message, Send a demo, Request a booking).
                    CompositionLocalProvider(LocalCompactButtons provides true) { actions() }
                    if (music.isNotEmpty()) Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Text("Music", fontWeight = FontWeight.Bold, style = MaterialTheme.typography.bodyMedium)
                        MusicList(music)
                    }
                    if (work.isNotEmpty()) {
                        Text(workTitle, fontWeight = FontWeight.Bold, style = MaterialTheme.typography.bodyMedium)
                        PortfolioStrip(work)
                    }
                }
            }
            stickyHeader {
                // Labelled tabs, the chosen one white with a glowing pink underline.
                Row(Modifier.fillMaxWidth().background(Color.Black).horizontalScroll(rememberScrollState()).padding(start = 16.dp, end = 16.dp, top = 10.dp),
                    horizontalArrangement = Arrangement.spacedBy(22.dp)) {
                    tabs.forEach { t ->
                        val on = stats.tab == t
                        Column(Modifier.width(IntrinsicSize.Max).clickable(role = androidx.compose.ui.semantics.Role.Tab) { stats.tab = t }
                            .semantics { selected = on }, horizontalAlignment = Alignment.CenterHorizontally) {
                            Text(t.label, color = if (on) Color.White else TextSecondary, fontWeight = if (on) FontWeight.Bold else FontWeight.Medium,
                                style = MaterialTheme.typography.bodyMedium, maxLines = 1)
                            Spacer(Modifier.height(8.dp))
                            Box(Modifier.fillMaxWidth().height(2.5.dp).clip(CircleShape).background(if (on) Pink else Color.Transparent))
                        }
                    }
                }
                HorizontalDivider(color = BorderLine)
            }
            item {
                when (stats.tab) {
                    ProfileTab.POSTS -> PostGrid(stats.posts, stats.loaded,
                        if (isMine) "Share your first post" else "No posts yet",
                        if (isMine) "Photos and videos you post show up here, like a grid on Instagram. Tap + to share one." else "When ${identity.name} posts, it shows up here.",
                        Icons.Outlined.PhotoCamera,
                        onAdd = if (isMine) ({ nav.push { ComposeScreen { stats.added(it); stats.tab = ProfileTab.POSTS } } }) else null,
                    ) { stats.removed(it) }
                    ProfileTab.TAGGED -> PostGrid(stats.tagged, stats.loaded,
                        if (isMine) "Photos and videos of you" else "No tagged posts",
                        if (isMine) "When an artist or venue tags you in a post, it shows up here, with where it was." else "When people tag ${identity.name} in a post, it shows up here.",
                        Icons.Outlined.AccountBox) { stats.removed(it) }
                    // One tab for an artist's tickets and their services and prices: tickets on top, then
                    // the services under a divider. Venues have no services, so they see just the tickets.
                    ProfileTab.EVENTS, ProfileTab.SERVICES -> Column {
                        if (services != null) Text("Tickets", Modifier.padding(start = 16.dp, top = 16.dp),
                            style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
                        ProfileEventsTab(TicketMath.upcoming(stats.events), stats.loaded, isMine, identity.name, compact = services != null)
                        if (services != null) {
                            HorizontalDivider(Modifier.padding(horizontal = 16.dp))
                            Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                                Text("Services & prices", style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
                                services()
                            }
                        }
                    }
                    ProfileTab.REVIEWS -> if (stats.reviews.isEmpty()) {
                        Empty(if (stats.loaded) "No reviews yet" else "Loading…", Icons.Outlined.StarOutline,
                            "Reviews come from artists and venues after a gig booked on Artist Sphere.")
                    } else Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        val r = stats.rating
                        Column {
                            Text("${r.short} ★ from ${r.count} ${if (r.count == 1) "review" else "reviews"}", fontWeight = FontWeight.Bold)
                            Footnote("Every review comes from a gig booked and played through Artist Sphere.")
                        }
                        stats.reviews.forEach { ReviewRow(it); HorizontalDivider() }
                    }
                    ProfileTab.ABOUT -> Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) { about() }
                }
            }
        }
    }
}

/** "12 POSTS" in mono, tappable. */
@Composable
private fun Readout(n: Int, one: String, many: String, loaded: Boolean, onClick: () -> Unit) {
    Text("${if (loaded) "$n" else "–"} ${(if (n == 1) one else many).uppercase()}",
        Modifier.clickable(onClick = onClick).semantics { contentDescription = "$n ${if (n == 1) one else many}" },
        color = Color.White, fontFamily = FontFamily.Monospace, fontWeight = FontWeight.SemiBold, fontSize = 13.sp, maxLines = 1)
}

/** The cyan "Taking bookings" / "Taking demos" tag next to the name. */
@Composable
private fun LiveTag(text: String) {
    Text(text.uppercase(), Modifier.clip(CircleShape).border(1.dp, LaserCyan, CircleShape).background(LaserCyan.copy(alpha = 0.12f))
        .padding(horizontal = 8.dp, vertical = 3.dp),
        color = LaserCyan, fontFamily = FontFamily.Monospace, fontWeight = FontWeight.Bold, fontSize = 10.sp, maxLines = 1)
}

/** Shown on a venue page we made from public listings, in place of the follow, message and request
 *  buttons, until the venue claims it. */
@Composable
private fun UnclaimedVenueNote(who: String = "venue", opens: String = "Requests and messages open") {
    Column(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surfaceVariant, RoundedCornerShape(12.dp)).padding(12.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text("Not on Artist Sphere yet", fontWeight = FontWeight.Bold, style = MaterialTheme.typography.bodyMedium)
        Footnote("We made this page from public listings. $opens once the $who claims it. Until then, reach them with the contact details below.")
    }
}

/**
 * Follow and Message, under someone else's profile header. Fans (no profile, so they don't follow
 * or message) get a way to their shows and tickets instead.
 */
@Composable
private fun FollowButtons(stats: ProfileSocial, target: Identity) {
    val nav = LocalNav.current
    if (Session.role == Role.FAN) {
        // Fans don't follow (no profile), but they can see the shows and message.
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            PrimaryButton("Shows and tickets", Modifier.weight(1f), icon = Icons.Default.ConfirmationNumber) { stats.tab = ProfileTab.EVENTS }
            SecondaryButton("Message", Modifier.weight(1f), icon = Icons.AutoMirrored.Outlined.Send) { nav.push { ChatOpener(target) } }
        }
        return
    }
    val scope = rememberCoroutineScope()
    val busy = rememberBusy()
    val following = target.uid in SocialModel.following
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        val toggle = {
            scope.launch {
                busy.run {
                    val now = SocialModel.toggleFollow(target)
                    stats.followers = maxOf(0, stats.followers + if (now) 1 else -1)
                }
            }
            Unit
        }
        if (following) SecondaryButton("Following", Modifier.weight(1f), enabled = !busy.working, onClick = toggle)
        else PrimaryButton("Follow", Modifier.weight(1f), enabled = !busy.working, icon = Icons.Default.Add, onClick = toggle)
        SecondaryButton("Message", Modifier.weight(1f), icon = Icons.AutoMirrored.Outlined.Send) { nav.push { ChatOpener(target) } }
    }
    Notice(busy.error) { busy.error = null }
}

// MARK: The grid

@Composable
fun PostGrid(posts: List<Post>, loaded: Boolean, emptyTitle: String, emptyDetail: String, emptyIcon: ImageVector,
             onAdd: (() -> Unit)? = null, onRemoved: (String) -> Unit) {
    val nav = LocalNav.current
    if (posts.isEmpty()) {
        if (!loaded) Loading()
        else if (onAdd == null) Empty(emptyTitle, emptyIcon, emptyDetail)
        else Column(Modifier.fillMaxWidth().padding(32.dp), horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(8.dp)) {
            // A round pink plus button that opens New post.
            Box(Modifier.size(68.dp).clip(CircleShape).background(Pink).clickable(onClickLabel = "New post", onClick = onAdd)
                .semantics { contentDescription = "New post" }, contentAlignment = Alignment.Center) {
                Icon(Icons.Default.Add, null, Modifier.size(36.dp), tint = OnPink)
            }
            Spacer(Modifier.height(4.dp))
            Text(emptyTitle, style = MaterialTheme.typography.titleMedium, textAlign = TextAlign.Center)
            Text(emptyDetail, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center)
        }
        return
    }
    Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
        posts.chunked(3).forEach { row ->
            Row(horizontalArrangement = Arrangement.spacedBy(2.dp)) {
                row.forEach { p -> Box(Modifier.weight(1f)) { PostTile(p) { nav.push { PostDetail(p) { onRemoved(p.id) } } } } }
                repeat(3 - row.size) { Spacer(Modifier.weight(1f)) }
            }
        }
    }
}

// MARK: Followers and following

@Composable
private fun FollowList(uid: String, followers: Boolean) {
    val nav = LocalNav.current
    var list by remember { mutableStateOf<List<Follow>?>(null) }
    LaunchedEffect(uid) { list = runCatching { if (followers) Social.followers(uid) else Social.following(uid) }.getOrDefault(emptyList()) }
    Screen(if (followers) "Followers" else "Following") { pad ->
        val shown = list.orEmpty().filter { (if (followers) it.follower else it.target) !in Session.blocked }
        LazyColumn(Modifier.padding(pad)) {
            if (list == null) item { Loading() }
            else if (shown.isEmpty()) item { Empty(if (followers) "No followers yet" else "Not following anyone yet", Icons.Outlined.Group) }
            items(shown, key = { it.id }) { f ->
                val id = if (followers) f.follower else f.target
                val role = if (followers) f.followerRole else f.targetRole
                PersonRow(if (followers) f.followerPhotoURL else f.targetPhotoURL, if (followers) f.followerName else f.targetName, role.label) {
                    nav.push { ProfileScreen(id, role) }
                }
            }
        }
    }
}

@Composable
fun PersonRow(photo: String, name: String, detail: String, trailing: @Composable () -> Unit = {}, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().clickable(onClick = onClick).padding(horizontal = 16.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Avatar(photo, name, 40.dp)
        Column(Modifier.weight(1f)) {
            Text(name, fontWeight = FontWeight.Bold)
            Footnote(detail)
        }
        trailing()
    }
}

/** Loads someone's profile by ID, for links from posts, comments and follower lists. */
@Composable
fun ProfileScreen(uid: String, role: Role) {
    var artist by remember { mutableStateOf<ArtistProfile?>(null) }
    var venue by remember { mutableStateOf<VenueProfile?>(null) }
    var label by remember { mutableStateOf<LabelProfile?>(null) }
    var loaded by remember { mutableStateOf(false) }
    LaunchedEffect(uid) {
        runCatching {
            when (role) {
                Role.ARTIST -> artist = Market.artist(uid)
                Role.LABEL -> label = Market.label(uid)
                else -> venue = Market.venue(uid)
            }
        }
        loaded = true
    }
    when {
        artist != null -> ArtistProfileView(artist!!)
        venue != null -> VenueProfileView(venue!!)
        label != null -> LabelProfileView(label!!)
        else -> Screen("Profile") { pad ->
            Box(Modifier.padding(pad)) {
                if (loaded) Empty("Profile not available", Icons.Outlined.PersonOff, "It may be hidden or deleted.") else Loading()
            }
        }
    }
}

// MARK: Reviews

@Composable
fun ReviewRow(review: Review) {
    val scope = rememberCoroutineScope()
    var menu by remember { mutableStateOf(false) }
    var reporting by remember { mutableStateOf(false) }
    var done by remember { mutableStateOf<String?>(null) }
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Stars(review.stars)
            Text(" ${review.reviewerName}", Modifier.weight(1f), fontWeight = FontWeight.Bold, style = MaterialTheme.typography.bodyMedium)
            Footnote(review.at.date())
            // Like the iPhone's long-press menu: anyone but the reviewer can report it.
            if (review.reviewer != Session.me) Box {
                IconButton({ menu = true }, Modifier.size(32.dp)) { Icon(Icons.Default.MoreVert, "More", Modifier.size(18.dp)) }
                DropdownMenu(menu, { menu = false }) {
                    DropdownMenuItem({ Text("Report review") }, { menu = false; reporting = true }, leadingIcon = { Icon(Icons.Default.Flag, null) })
                }
            }
        }
        if (review.text.isNotEmpty()) Text(review.text, style = MaterialTheme.typography.bodyMedium)
    }
    if (reporting) Prompt("Report this review", "What's wrong?", "Send report", onConfirm = { reason ->
        scope.launch {
            Session.uid?.let { runCatching { Market.report(review.reviewer, "review:${review.id}", reason, it) } }
            done = "Thanks. The report is reviewed within 24 hours."
        }
    }, onDismiss = { reporting = false })
    Notice(done) { done = null }
}

/** Rating the other side after a booked gig. */
@Composable
fun ReviewForm(booking: Booking, onDone: (Review) -> Unit) {
    val nav = LocalNav.current
    val scope = rememberCoroutineScope()
    val me = Session.me
    var stars by remember { mutableIntStateOf(5) }
    var text by remember { mutableStateOf("") }
    val busy = rememberBusy()
    FormScreen("Review", "Post", busy.working, onConfirm = {
        val r = Review.make(booking, me, stars, text) ?: return@FormScreen
        scope.launch { busy.run { Social.leave(r); onDone(r); nav.pop() } }
    }) {
        SectionTitle("Rate ${booking.otherName(me)}")
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.Center) {
            (1..5).forEach { i ->
                IconButton({ stars = i }) {
                    Icon(if (i <= stars) Icons.Default.Star else Icons.Outlined.StarOutline, "$i stars", Modifier.size(36.dp), tint = Color(0xFFFFC107))
                }
            }
        }
        Field(text, { text = it }, "How did it go? (optional)", singleLine = false, minLines = 3, max = 1000)
        Footnote("Shows on their profile with your name. Be fair: other artists and venues use it to decide who to work with.")
    }
    Notice(busy.error, "Couldn't post the review") { busy.error = null }
}

// MARK: An artist asking a venue for a gig

@Composable
fun PitchForm(venue: VenueProfile, opening: Post? = null) {
    val nav = LocalNav.current
    val scope = rememberCoroutineScope()
    var me by remember { mutableStateOf<ArtistProfile?>(null) }
    var serviceId by remember { mutableStateOf("") }
    var date by remember { mutableStateOf(opening?.gigDate ?: Gig.nextShowTime()) }
    var setMinutes by remember { mutableIntStateOf(opening?.setMinutes ?: 60) }
    var offer by remember { mutableDoubleStateOf(opening?.pay ?: 0.0) }
    var message by remember { mutableStateOf("") }
    val busy = rememberBusy()

    LaunchedEffect(Unit) {
        me = runCatching { Market.artist(Session.me) }.getOrNull()
        me?.services?.firstOrNull()?.let { s ->
            serviceId = s.id
            if (opening == null) { setMinutes = s.minutes; if (s.price > 0) offer = s.price }
        }
    }

    FormScreen(if (opening == null) "Ask to play" else "I'm interested", "Send", busy.working, offer >= 0, onConfirm = {
        scope.launch {
            busy.run {
                val uid = Session.me
                val a = Market.artist(uid)
                if (a == null || a.problems.isNotEmpty()) throw MarketError("Set up your artist profile first (Profile tab), so ${venue.name} can see who you are and hear your stuff.")
                // The venue's details as they are now; the database rules check they match its profile.
                val v = Market.venue(venue.id) ?: throw MarketError("${venue.name} isn't on Artist Sphere anymore.")
                val service = a.services.firstOrNull { it.id == serviceId }
                Market.request(Booking(venueId = v.id, artistId = uid, venueName = v.name, artistName = a.name,
                    venueAddress = v.address, venueLatitude = v.latitude, venueLongitude = v.longitude,
                    venueContactName = v.contactName, venuePhone = v.phone, venueEmail = v.email,
                    serviceName = if (opening != null) "Gig opening" else service?.name ?: "",
                    date = date, setMinutes = setMinutes, offer = offer, lastBy = uid), message)
                nav.pop()
            }
        }
    }) {
        SectionTitle(if (opening == null) "Play at ${venue.name}" else "${venue.name}'s gig opening")
        val services = me?.services.orEmpty()
        if (services.isNotEmpty()) Picker("Service", services, services.firstOrNull { it.id == serviceId } ?: services.first(),
            { "${it.name} · ${priceText(it.price)}" }) { s ->
            serviceId = s.id
            if (opening == null) { setMinutes = s.minutes; if (s.price > 0) offer = s.price }
        }
        DateTimeRow("Set starts", date, { date = it }, notBefore = java.time.Instant.now())
        MinutesStepper("Set length", setMinutes) { setMinutes = it }
        NumberField(offer, { offer = it }, if (opening == null) "Your price" else "Pay")
        SectionTitle("Message")
        Field(message, { message = it }, "Message", singleLine = false, minLines = 4, max = Message.MAX_LENGTH)
        Footnote("Say who you are and why you'd fit the room; your profile links your mixes. ${venue.name} can book you, decline or send a counter offer.")
    }
    Notice(busy.error, "Couldn't send") { busy.error = null }
}

// MARK: Labels

/** A record label's page: roster, demo policy and contact under About. Artists see Send a demo. */
@Composable
fun LabelProfileView(label: LabelProfile, onEdit: (() -> Unit)? = null, extraActions: @Composable RowScope.() -> Unit = {}) {
    val nav = LocalNav.current
    val stats = remember(label.id) { ProfileSocial(label.id) }
    val isMine = Session.me == label.id
    ProfilePage(
        label.identity, listOf(label.kind.label, label.city).filter { it.isNotEmpty() }.joinToString(" · "),
        when (label.roster.size) { 0 -> ""; 1 -> "1 artist"; else -> "${label.roster.size} artists" },
        label.about, label.genres, label.work, "Releases and nights", stats,
        actions = {
            if (isMine) {
                if (onEdit != null) OwnProfileButtons("Edit label", label.published, "Visible on Artist Sphere" to "Hidden from Artist Sphere", onEdit) {
                    nav.push { ComposeScreen { stats.added(it); stats.tab = ProfileTab.POSTS } }
                }
            } else if (label.unclaimed) {
                UnclaimedVenueNote("label", "Messages and demos open")
            } else {
                FollowButtons(stats, label.identity)
                if (Session.role == Role.ARTIST && label.acceptingDemos) {
                    PrimaryButton("Send a demo", icon = Icons.Default.LibraryMusic) { nav.push { DemoForm(label) } }
                }
            }
        },
        services = null,
        about = {
            AboutSection("Demos") {
                Text(if (label.acceptingDemos) "Accepting demos" else "Not taking demos right now", fontWeight = FontWeight.Bold,
                    color = if (label.acceptingDemos) Color(0xFF2E7D32) else MaterialTheme.colorScheme.onSurfaceVariant)
                if (label.acceptingDemos && label.demoNotes.isNotEmpty()) Text(label.demoNotes, style = MaterialTheme.typography.bodyMedium)
            }
            if (label.roster.isNotEmpty()) AboutSection("Roster") { label.roster.forEach { Text(it) } }
            AboutSection("Contact") {
                if (label.contactName.isNotEmpty()) LabeledRow("Contact", label.contactName)
                LinkRow(label.phone, Icons.Outlined.Phone, GigPlan.phoneURL(label.phone))
                LinkRow(label.email, Icons.Outlined.Email, GigPlan.emailURL(label.email))
                LinkRow("Instagram", Icons.Outlined.CameraAlt, Links.instagram(label.instagram))
                LinkRow("SoundCloud", Icons.Outlined.GraphicEq, Links.url(label.soundcloud))
                LinkRow("Spotify", Icons.Outlined.MusicNote, Links.url(label.spotify))
                LinkRow("Website", Icons.Outlined.Language, Links.url(label.website))
            }
        },
        title = label.name,
        topActions = {
            extraActions()
            if (!isMine) ReportBlockMenu(label.id, "label", label.name) { nav.pop() }
        },
        live = if (label.acceptingDemos && !label.unclaimed) "Taking demos" else null,
    )
}

@Composable
fun LabelProfileEditor(uid: String, start: LabelProfile, onSaved: (LabelProfile) -> Unit) {
    val nav = LocalNav.current
    val scope = rememberCoroutineScope()
    var p by remember { mutableStateOf(start) }
    var newArtist by remember { mutableStateOf("") }
    val savedWork = remember { start.work }
    val uploaded = remember { mutableStateListOf<PortfolioItem>() }
    var uploading by remember { mutableStateOf(false) }
    val busy = rememberBusy()

    fun addArtist() {
        val name = newArtist.trim().take(80)
        if (name.isEmpty() || p.roster.size >= LabelProfile.MAX_ROSTER) return
        if (p.roster.none { it.searchKey == name.searchKey }) p = p.copy(roster = p.roster + name)
        newArtist = ""
    }

    FormScreen("Your label", "Save", busy.working, !uploading, onCancel = {
        val unsaved = uploaded.toList()
        if (unsaved.isNotEmpty()) Backend.scope.launchCatching { Uploads.deleteFiles(unsaved, uid) }
        nav.pop()
    }, onConfirm = {
        addArtist()
        if (p.problems.isNotEmpty()) { busy.error = p.problems.joinToString("\n"); return@FormScreen }
        scope.launch {
            busy.run {
                val saved = p.prepared(uid)
                Market.save(p, uid)
                Backend.scope.launchCatching { Uploads.deleteFiles(Portfolio.removed(savedWork + uploaded, saved.work), uid) }
                onSaved(saved)
                nav.pop()
            }
        }
    }) {
        PhotoRow(p.photoURL, p.name, uid) { p = p.copy(photoURL = it) }
        Field(p.name, { p = p.copy(name = it) }, "Label name", max = 80)
        Picker("Type", LabelKind.entries, p.kind, { it.label }) { p = p.copy(kind = it) }
        Field(p.city, { p = p.copy(city = it) }, "City", max = 80)
        GenrePicker(p.genres) { p = p.copy(genres = it) }
        SectionTitle("About the label")
        Field(p.about, { p = p.copy(about = it) }, "About", singleLine = false, minLines = 3, max = 2000)
        SectionTitle("Roster")
        p.roster.forEach { name ->
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(name, Modifier.weight(1f))
                IconButton({ p = p.copy(roster = p.roster - name) }) { Icon(Icons.Default.Close, "Remove $name") }
            }
        }
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Box(Modifier.weight(1f)) { Field(newArtist, { newArtist = it }, "Add an artist", max = 80) }
            SecondaryButton("Add", enabled = newArtist.isNotBlank() && p.roster.size < LabelProfile.MAX_ROSTER) { addArtist() }
        }
        Footnote("Artists on the label, shown on your page.")
        SectionTitle("Demos")
        ToggleRow("Accepting demos", p.acceptingDemos, { p = p.copy(acceptingDemos = it) })
        if (p.acceptingDemos) Field(p.demoNotes, { p = p.copy(demoNotes = it) }, "What to send (e.g. private SoundCloud links, up to 3 tracks)",
            singleLine = false, max = LabelProfile.DEMO_NOTES_LENGTH)
        Footnote(if (p.acceptingDemos) "Artists see a Send a demo button on your page. Demos arrive in Messages, so you can reply there."
                 else "The Send a demo button is hidden. Artists can still message you.")
        PortfolioEditor(p.work, { p = p.copy(portfolio = it) }, uid, Role.LABEL, { uploading = it }) { uploaded += it }
        SectionTitle("Contact and links")
        Field(p.contactName, { p = p.copy(contactName = it) }, "Contact name (A&R, booking)", max = 80)
        Field(p.phone, { p = p.copy(phone = it) }, "Phone", keyboard = androidx.compose.ui.text.input.KeyboardType.Phone, max = 80)
        Field(p.email, { p = p.copy(email = it) }, "Email", keyboard = androidx.compose.ui.text.input.KeyboardType.Email)
        Field(p.website, { p = p.copy(website = it) }, "Website")
        Field(p.instagram, { p = p.copy(instagram = it) }, "Instagram @handle")
        Field(p.soundcloud, { p = p.copy(soundcloud = it) }, "SoundCloud link")
        Field(p.spotify, { p = p.copy(spotify = it) }, "Spotify link")
        Footnote("Shown on your page on Artist Sphere.")
        ToggleRow("Show the label on Artist Sphere", p.published, { p = p.copy(published = it) })
    }
    Notice(busy.error, "Almost there") { busy.error = null }
}

/** An artist sends a label a track: a link and a note, delivered as a message in the label's Messages. */
@Composable
fun DemoForm(label: LabelProfile) {
    val nav = LocalNav.current
    val scope = rememberCoroutineScope()
    var title by remember { mutableStateOf("") }
    var link by remember { mutableStateOf("") }
    var note by remember { mutableStateOf("") }
    var sent by remember { mutableStateOf(false) }
    val busy = rememberBusy()
    FormScreen("Send a demo", "Send", busy.working, link.isNotBlank(), onConfirm = {
        val problem = Demo.problems(link).firstOrNull()
        if (problem != null) { busy.error = problem; return@FormScreen }
        scope.launch {
            busy.run {
                if (SocialModel.me == null) SocialModel.refresh()
                val me = SocialModel.me ?: throw MarketError("Set up your artist profile first (Profile tab), so ${label.name} can see who you are and hear more of your stuff.")
                val chat = Connect.open(label.identity, me)
                Connect.send(Demo.message(title, link, note), chat.id, Session.me)
                sent = true
            }
        }
    }) {
        if (label.demoNotes.isNotEmpty()) {
            SectionTitle("What ${label.name} wants")
            Text(label.demoNotes, style = MaterialTheme.typography.bodyMedium)
        }
        SectionTitle("The track")
        Field(title, { title = it }, "Track title", max = Demo.TITLE_LENGTH)
        Field(link, { link = it }, "Link (SoundCloud, Dropbox, Google Drive...)", keyboard = androidx.compose.ui.text.input.KeyboardType.Uri)
        Footnote("Use a private or unlisted link if it isn't out yet.")
        SectionTitle("Message")
        Field(note, { note = it }, "Message", singleLine = false, minLines = 4, max = Demo.NOTE_LENGTH)
        Footnote("Who you are and why it fits the label. It arrives in ${label.name}'s Messages with your profile, so they can reply there.")
    }
    Notice(busy.error, "Couldn't send") { busy.error = null }
    if (sent) Notice("It's in your messages with ${label.name}. Their reply shows up there.", "Demo sent") { sent = false; nav.pop() }
}
