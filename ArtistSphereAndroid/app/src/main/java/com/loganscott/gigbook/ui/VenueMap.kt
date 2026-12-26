package com.loganscott.gigbook.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.OpenInNew
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil3.compose.AsyncImage
import coil3.network.NetworkHeaders
import coil3.network.httpHeaders
import coil3.request.CachePolicy
import coil3.request.ImageRequest
import com.loganscott.gigbook.R
import com.loganscott.gigbook.data.*
import com.loganscott.gigbook.logic.*
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import kotlin.math.*
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import kotlinx.coroutines.flow.collectLatest

/**
 * Discover's venue map, the same as the iPhone VenueMapView: Google map tiles in the black-and-pink
 * "venues" style (through the mapTiles function, so no Google key is in the app), every Artist Sphere
 * venue plus the bars, clubs, music venues, theaters and event spaces on screen (placesInArea, loaded
 * on their own once the map settles), as laser cyan dots, acid lime where you have an upcoming booked
 * gig. Tapping a pin opens its card (VenuePinCard). The web version is src/ui/map.tsx.
 */
@Composable
fun VenueMap(venues: List<VenueProfile>, city: String, onOpenVenue: (VenueProfile) -> Unit, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val density = LocalDensity.current
    // One 256-point tile, in pixels on this screen. The tiles themselves are 512 pixels, so they stay sharp.
    val tilePx = with(density) { 256.dp.toPx() }

    // Where the map is: the center in world units (0...1 across and down) and a fractional zoom.
    var cx by remember { mutableDoubleStateOf(MapMath.worldX(-98.35)) }
    var cy by remember { mutableDoubleStateOf(MapMath.worldY(39.5)) }
    var zoom by remember { mutableDoubleStateOf(4.0) }
    var size by remember { mutableStateOf(IntSize.Zero) }
    var placed by remember { mutableStateOf(false) }

    var headers by remember { mutableStateOf<Map<String, String>?>(null) }
    var google by remember { mutableStateOf(emptyList<NearbyPlace>()) }
    // Areas already searched (north, south, east, west in world units), so they aren't searched again.
    val searched = remember { mutableListOf<DoubleArray>() }
    var selection by remember { mutableStateOf<String?>(null) }
    var searching by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var credit by remember { mutableStateOf("") }

    fun worldPx() = tilePx * 2.0.pow(zoom)
    fun moveTo(lat: Double, lon: Double, z: Double) {
        cx = MapMath.worldX(lon); cy = MapMath.worldY(lat); zoom = z.coerceIn(3.0, 19.0)
    }
    fun fit(points: List<Pair<Double, Double>>) {
        val xs = points.map { MapMath.worldX(it.second) }
        val ys = points.map { MapMath.worldY(it.first) }
        cx = (xs.min() + xs.max()) / 2; cy = (ys.min() + ys.max()) / 2
        val dx = max(xs.max() - xs.min(), 1e-9) * 1.6
        val dy = max(ys.max() - ys.min(), 1e-9) * 1.6
        zoom = log2(min(size.width / (dx * tilePx), size.height / (dy * tilePx))).coerceIn(3.0, 13.0)
    }

    // The tokens tiles are fetched with, refreshed before they run out (about an hour).
    LaunchedEffect(Unit) {
        while (true) {
            try { headers = Places.tileHeaders() } catch (e: Exception) { error = e.friendly }
            delay(40 * 60 * 1000L)
        }
    }

    val pinned = remember(venues) { venues.filter { it.latitude != null && it.longitude != null } }

    // Start where the person is: their city's venues, else the city itself, else every venue.
    LaunchedEffect(size != IntSize.Zero, venues.isNotEmpty()) {
        if (size == IntSize.Zero || placed) return@LaunchedEffect
        val here = city.trim().lowercase()
        val local = if (here.isEmpty()) emptyList() else pinned.filter { it.city.trim().lowercase() == here }
        when {
            local.isNotEmpty() -> fit(local.map { it.latitude!! to it.longitude!! })
            here.isNotEmpty() -> {
                val r = runCatching { Places.search(city) }.getOrNull()?.firstOrNull()
                if (r != null) moveTo(r.latitude, r.longitude, 12.0) else if (pinned.isNotEmpty()) fit(pinned.map { it.latitude!! to it.longitude!! })
            }
            pinned.isNotEmpty() -> fit(pinned.map { it.latitude!! to it.longitude!! })
            else -> if (venues.isEmpty()) return@LaunchedEffect
        }
        placed = true
    }

    // Whenever the map settles: Google's data credit, and every bar, club, music venue and event space
    // on screen plus a margin (one search per new area: each costs money past Google's free monthly
    // allowance), unless zoomed in a lot further, where a closer look can show more.
    LaunchedEffect(Unit) {
        snapshotFlow { Triple(zoom.roundToInt(), (cx * 4000).roundToInt(), (cy * 4000).roundToInt()) }.collectLatest {
            if (size == IntSize.Zero) return@collectLatest
            delay(250)
            val w = worldPx()
            val halfW = size.width / 2.0 / w
            val halfH = size.height / 2.0 / w
            val north = MapMath.latOf((cy - halfH).coerceIn(0.0, 1.0))
            val south = MapMath.latOf((cy + halfH).coerceIn(0.0, 1.0))
            runCatching {
                Places.attribution(zoom.roundToInt(), north, south, MapMath.wrapLon(MapMath.lonOf(cx + halfW)), MapMath.wrapLon(MapMath.lonOf(cx - halfW)))
            }.getOrNull()?.let { credit = it }

            // Wider than a big metro area: too many places for one look.
            if (north - south >= 1.0 || searching) return@collectLatest
            val visible = doubleArrayOf(cy - halfH, cy + halfH, cx + halfW, cx - halfW)
            if (searched.any { r -> r[0] <= visible[0] && r[1] >= visible[1] && r[3] <= visible[3] && r[2] >= visible[2] && (r[2] - r[3]) < (visible[2] - visible[3]) * 3 }) return@collectLatest
            // The screen plus a quarter of it on each side, within what one search covers.
            val area = doubleArrayOf((cy - halfH * 1.5).coerceIn(0.0, 1.0), (cy + halfH * 1.5).coerceIn(0.0, 1.0), cx + halfW * 1.5, cx - halfW * 1.5)
            searching = true
            try {
                val found = Places.inArea(MapMath.latOf(area[0]), MapMath.latOf(area[1]), MapMath.lonOf(area[2]), MapMath.lonOf(area[3]))
                searched.add(area)
                google = (google.associateBy { it.id } + found.associateBy { it.id }).values.take(2000)
                error = null
            } catch (e: Exception) { error = e.friendly }
            searching = false
        }
    }
    LaunchedEffect(error) { if (error != null) { delay(5000); error = null } }

    // Booked pins: accepted Artist Sphere bookings still to come, plus confirmed gigs in the gig
    // tracker matched to a pin by name and place (a similar name within about 160 m, or any gig within 40 m).
    val today = LocalDate.now().atStartOfDay(ZoneId.systemDefault()).toInstant()
    val bookedVenueIDs = BookingsModel.all
        .filter { it.status == BookingStatus.ACCEPTED && it.date >= today && (it.artistId == Session.me || it.venueId == Session.me) }
        .map { it.venueId }.toSet()
    val gigSpots = GigStore.gigs
        .filter { it.status == GigStatus.CONFIRMED && Instant.ofEpochMilli(it.date) >= today && it.latitude != null && it.longitude != null }
        .map { Triple(nameKey(it.venueName), it.latitude!!, it.longitude!!) }
    fun hasBookedGig(name: String, lat: Double, lon: Double): Boolean {
        val k = nameKey(name)
        return gigSpots.any { (gk, la, lo) ->
            val miles = MapMath.milesBetween(lat, lon, la, lo)
            miles < 0.025 || (miles < 0.1 && k.isNotEmpty() && gk.isNotEmpty() && (k.contains(gk) || gk.contains(k)))
        }
    }

    // An unclaimed page whose business is among the Google places loaded shows as that Google pin, so
    // tapping it opens Google's card with the photo, reviews and hours (and there's one pin, not two).
    // Worked out once each time the venues or Google places change, not on every frame while panning.
    // Worked out in the background: with a couple of thousand places it took long enough to make the
    // map hitch when a new batch arrived. The last result stays on screen until the new one is ready.
    val index by produceState(remember { MapMath.index(emptyList(), emptyList()) }, pinned, google) {
        value = withContext(Dispatchers.Default) { MapMath.index(pinned, google) }
    }
    val twin = { v: VenueProfile -> index.twin[v.id] }
    val shownVenues = index.pinned
    // Booked venues on top, then Artist Sphere venues, then Google places.
    val unlisted = index.unlisted
    val pins = remember(index, bookedVenueIDs, gigSpots) { (unlisted.map { p -> MapPin("g:${p.id}", p.name, p.latitude, p.longitude, hasBookedGig(p.name, p.latitude, p.longitude)) } +
        shownVenues.map { v -> MapPin("as:${v.id}", v.name, v.latitude!!, v.longitude!!, v.id in bookedVenueIDs || hasBookedGig(v.name, v.latitude, v.longitude)) })
        .sortedBy { (if (it.booked) 2 else 0) + (if (it.key.startsWith("as:")) 1 else 0) } }
    val currentPins by rememberUpdatedState(pins)

    // Where a lat/lon lands on screen (the nearest copy of the world, after panning around it). Only
    // called while drawing, laying out or handling a tap, so moving the map redraws it without
    // rebuilding the screen on every frame.
    fun screen(lat: Double, lon: Double): Offset {
        val w = worldPx()
        var dx = MapMath.worldX(lon) - cx
        dx -= round(dx)
        return Offset((size.width / 2.0 + dx * w).toFloat(), (size.height / 2.0 + (MapMath.worldY(lat) - cy) * w).toFloat())
    }
    fun halfW() = size.width / 2.0
    fun halfH() = size.height / 2.0
    val dotTapPx = with(density) { 11.dp.toPx() }
    val nearTapPx = with(density) { 24.dp.toPx() }

    // The map squares on screen: the nearest whole zoom and which columns and rows. Changes only when
    // a square comes into or out of view, not on every frame of a drag or pinch.
    val tiles by remember {
        derivedStateOf {
            if (size == IntSize.Zero) null else {
                val tz = zoom.roundToInt().coerceIn(3, 19)
                val n = 1 shl tz
                val scale = 2.0.pow(zoom - tz)
                val centerX = cx * n * tilePx
                val centerY = cy * n * tilePx
                TileRange(
                    tz,
                    // Plus one square all round, loaded off screen, so panning shows map instead of black.
                    floor((centerX - size.width / 2.0 / scale) / tilePx).toInt() - 1,
                    floor((centerX + size.width / 2.0 / scale) / tilePx).toInt() + 1,
                    max(0, floor((centerY - size.height / 2.0 / scale) / tilePx).toInt() - 1),
                    min(n - 1, floor((centerY + size.height / 2.0 / scale) / tilePx).toInt() + 1),
                )
            }
        }
    }

    Box(
        modifier
            .clip(RoundedCornerShape(14.dp))
            .background(Color.Black)
            .clipToBounds()
            .onSizeChanged { size = it }
            .semantics { contentDescription = "Map of venues" }
            .pointerInput(Unit) {
                detectTransformGestures { centroid, pan, gestureZoom, _ ->
                    // Zoom around the fingers, then pan.
                    val before = worldPx()
                    val wx = cx + (centroid.x - size.width / 2.0) / before
                    val wy = cy + (centroid.y - size.height / 2.0) / before
                    zoom = (zoom + log2(gestureZoom.toDouble())).coerceIn(3.0, 19.0)
                    val after = worldPx()
                    cx = (wx - (centroid.x - size.width / 2.0) / after - pan.x / after).let { it - floor(it) }
                    cy = (wy - (centroid.y - size.height / 2.0) / after - pan.y / after).coerceIn(0.0, 1.0)
                }
            }
            .pointerInput(Unit) {
                detectTapGestures(
                    // A tap on a dot (or within a finger's width of one) opens its card; a tap on
                    // empty map closes it. Where dots overlap, the one drawn on top wins.
                    onTap = { p ->
                        var onDot: MapPin? = null
                        var nearest: MapPin? = null
                        var best = nearTapPx
                        for (pin in currentPins) {
                            val d = (screen(pin.lat, pin.lon) - p).getDistance()
                            if (d <= dotTapPx) onDot = pin // later pins are drawn on top
                            if (d <= best) { best = d; nearest = pin }
                        }
                        selection = (onDot ?: nearest)?.key
                    },
                    onDoubleTap = { p ->
                        val before = worldPx()
                        val wx = cx + (p.x - size.width / 2.0) / before
                        val wy = cy + (p.y - size.height / 2.0) / before
                        zoom = (zoom + 1).coerceIn(3.0, 19.0)
                        val after = worldPx()
                        cx = (wx - (p.x - size.width / 2.0) / after).let { it - floor(it) }
                        cy = (wy - (p.y - size.height / 2.0) / after).coerceIn(0.0, 1.0)
                    },
                )
            },
    ) {
        // Tiles at the nearest whole zoom, scaled for the fraction in between. Each square is placed
        // and scaled while drawing (graphicsLayer), so a drag or pinch only redraws them.
        val h = headers
        val r = tiles
        if (h != null && r != null) {
            val n = 1 shl r.tz
            val netHeaders = remember(h) { NetworkHeaders.Builder().apply { h.forEach { (k, v) -> set(k, v) } }.build() }
            val tileDp = with(density) { tilePx.toDp() }
            for (j in r.j0..r.j1) for (i in r.i0..r.i1) {
                val x = ((i % n) + n) % n
                val url = Places.tileURL(r.tz, x, j)
                key(r.tz, i, j) {
                    AsyncImage(
                        model = remember(url, netHeaders) {
                            ImageRequest.Builder(context).data(url).httpHeaders(netHeaders)
                                // Google's terms: keep tiles only as long as its Cache-Control says.
                                // The memory cache (this session only) is well within that.
                                .diskCachePolicy(CachePolicy.DISABLED).memoryCacheKey(url).build()
                        },
                        contentDescription = null,
                        contentScale = ContentScale.FillBounds,
                        modifier = Modifier.requiredSize(tileDp + 0.5.dp).graphicsLayer {
                            val scale = 2.0.pow(zoom - r.tz)
                            translationX = (halfW() + (i * tilePx - cx * n * tilePx) * scale).toFloat()
                            translationY = (halfH() + (j * tilePx - cy * n * tilePx) * scale).toFloat()
                            scaleX = scale.toFloat()
                            scaleY = scale.toFloat()
                            transformOrigin = TransformOrigin(0f, 0f)
                        },
                    )
                }
            }
        }

        // Every pin, drawn in one go (not a view per pin, which made dragging and pinching stutter
        // with hundreds on screen): a dot is a black ring, the colour, a white centre; the tapped
        // pin is bigger, with a soft glow, a black outline, a white ring, the colour, a black centre.
        val sel = selection
        Canvas(Modifier.fillMaxSize()) {
            if (size.width <= 0f) return@Canvas
            val dp1 = 1.dp.toPx()
            var tapped: MapPin? = null
            for (pin in pins) {
                val at = screen(pin.lat, pin.lon)
                if (at.x < -40f || at.y < -40f || at.x > size.width + 40f || at.y > size.height + 40f) continue
                if (pin.key == sel) { tapped = pin; continue }
                drawCircle(Color.Black, 10f * dp1, at)
                drawCircle(if (pin.booked) AcidLime else LaserCyan, 7.5f * dp1, at)
                drawCircle(Color.White, 3f * dp1, at)
            }
            tapped?.let { pin ->
                val at = screen(pin.lat, pin.lon)
                val color = if (pin.booked) AcidLime else LaserCyan
                drawCircle(color.copy(alpha = 0.22f), 23f * dp1, at)
                drawCircle(Color.Black, 16f * dp1, at)
                drawCircle(Color.White, 14f * dp1, at)
                drawCircle(color, 10f * dp1, at)
                drawCircle(Color.Black, 4f * dp1, at)
            }
        }

        // The tapped pin's name over it.
        pins.firstOrNull { it.key == sel }?.let { pin ->
            Text((if (pin.booked) "Booked · " else "") + pin.name, color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.SemiBold,
                maxLines = 1, overflow = TextOverflow.Ellipsis,
                modifier = Modifier
                    .offset {
                        val at = screen(pin.lat, pin.lon)
                        IntOffset(at.x.roundToInt() - 90.dp.roundToPx(), at.y.roundToInt() - 58.dp.roundToPx())
                    }
                    .widthIn(max = 180.dp).clip(RoundedCornerShape(8.dp)).background(Raised)
                    .border(1.dp, GlowRing, RoundedCornerShape(8.dp)).padding(horizontal = 8.dp, vertical = 4.dp))
        }

        // Loading spinner and the error line.
        Column(Modifier.align(Alignment.TopCenter).padding(top = 10.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            if (error != null) {
                Text(error!!, color = Color.White, fontSize = 13.sp, modifier = Modifier.padding(horizontal = 16.dp)
                    .clip(RoundedCornerShape(10.dp)).background(Color(0xBF000000)).padding(horizontal = 12.dp, vertical = 6.dp))
            } else if (searching) {
                Box(Modifier.clip(CircleShape).background(Color(0xD9000000)).border(1.dp, Pink.copy(alpha = 0.6f), CircleShape).padding(8.dp)) {
                    CircularProgressIndicator(Modifier.size(18.dp), color = Pink, strokeWidth = 2.dp)
                }
            }
        }
        Column(Modifier.align(Alignment.CenterEnd).padding(end = 8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            listOf(Icons.Filled.Add to "Zoom in", Icons.Filled.Remove to "Zoom out").forEachIndexed { k, (icon, label) ->
                SmallFloatingActionButton(onClick = { zoom = (zoom + if (k == 0) 1 else -1).coerceIn(3.0, 19.0) },
                    containerColor = Raised, contentColor = Pink, shape = CircleShape) { Icon(icon, label) }
            }
        }

        // Google's logo and data credit, bottom left, never covered (Map Tiles API policies).
        Row(Modifier.align(Alignment.BottomStart).padding(start = 10.dp, bottom = 5.dp), verticalAlignment = Alignment.Bottom) {
            Image(painterResource(R.drawable.google_maps_logo), "Google Maps", Modifier.height(18.dp))
            if (credit.isNotEmpty()) {
                Text(credit, fontSize = 10.sp, color = Color.White, maxLines = 1, overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.padding(start = 8.dp).background(Color(0xBF000000), RoundedCornerShape(3.dp)).padding(horizontal = 4.dp))
            }
        }
    }

    // The tapped pin's card. An unclaimed page (made from public listings) shows Google's card for the
    // same place, with its photos, reviews and hours, as before the page existed.
    val s = selection
    if (s != null) {
        val pin = pins.firstOrNull { it.key == s }
        val v = if (s.startsWith("as:")) pinned.firstOrNull { "as:${it.id}" == s } else null
        val match = v?.let(twin)
        val p = match ?: if (s.startsWith("g:")) google.firstOrNull { "g:${it.id}" == s } else null
        val nav = LocalNav.current
        VenuePinSheet(onDismiss = { selection = null }) {
            if (p != null) VenuePinCard(p.name, p.type, pin?.booked ?: false, p.id, null)
            // An unclaimed page whose Google place isn't loaded (zoomed out): Google's card all the same,
            // found by the server from the page (and kept on it, so next time it's one step).
            else if (v != null && v.unclaimed) VenuePinCard(v.name, v.kind.label, pin?.booked ?: false, v.googlePlaceId, null,
                lookupVenueID = if (v.googlePlaceId == null) v.id else null)
            else if (v != null) VenuePinCard(v.name, v.kind.label, pin?.booked ?: false, null, v,
                onAskToBook = { selection = null; nav.push { PitchForm(it) } }) { selection = null; onOpenVenue(it) }
        }
    }
}

private data class MapPin(val key: String, val name: String, val lat: Double, val lon: Double, val booked: Boolean)

/** The map squares on screen: a whole zoom and the columns and rows (columns can run past the world's edge). */
private data class TileRange(val tz: Int, val i0: Int, val i1: Int, val j0: Int, val j1: Int)

/** A name boiled down for matching ("The Basement East" and "Basement East" match). */
private fun nameKey(s: String) = s.lowercase().removePrefix("the ").filter { it.isLetterOrDigit() }

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun VenuePinSheet(onDismiss: () -> Unit, content: @Composable () -> Unit) {
    ModalBottomSheet(onDismiss, containerColor = Raised, shape = RoundedCornerShape(topStart = 24.dp, topEnd = 24.dp)) {
        content()
    }
}

/**
 * The card for a tapped pin, the same as the iPhone VenuePinCard: the photo, open now / closed and
 * booked badges, the kind and price in pink capitals, the rating, name and address, the kinds of music
 * as outlined cyan chips, who plays here, about, what people say, Google's latest reviews, today's
 * hours (tap for the week), and Open in Google Maps / Call / Website. Artist Sphere venues show their
 * profile's photo, genres and details with View venue.
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun VenuePinCard(
    title: String, subtitle: String, booked: Boolean, googleID: String?, venue: VenueProfile?,
    /** An unclaimed venue page whose Google place the server should find (when googleID is null). */
    lookupVenueID: String? = null,
    /** An artist asking this Artist Sphere venue for a gig (the "Ask to play" form). */
    onAskToBook: (VenueProfile) -> Unit = {},
    onOpenVenue: (VenueProfile) -> Unit = {},
) {
    val context = LocalContext.current
    // Artists get "Ask to book" on every venue card. A place that isn't on Artist Sphere says so.
    val canAsk = Session.role == Role.ARTIST
    var notOnApp by remember { mutableStateOf(false) }
    // A card opened in the last half hour shows at once.
    var details by remember(googleID, lookupVenueID) { mutableStateOf(Places.detailsSaved(googleID, lookupVenueID)) }
    var problem by remember(googleID, lookupVenueID) { mutableStateOf<String?>(null) }
    var showWeek by remember { mutableStateOf(false) }
    LaunchedEffect(googleID, lookupVenueID) {
        if (details != null) return@LaunchedEffect
        try {
            if (googleID != null) details = Places.details(googleID)
            else if (lookupVenueID != null) details = Places.detailsForVenue(lookupVenueID)
        } catch (e: Exception) { problem = e.friendly }
    }
    val fromGoogle = googleID != null || lookupVenueID != null
    val d = details

    @Composable fun section(text: String) =
        Text(text, color = TextSecondary.copy(alpha = 0.8f), fontSize = 12.sp, fontWeight = FontWeight.SemiBold, letterSpacing = 2.sp)
    @Composable fun chips(items: List<String>, color: Color) = FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        items.forEach { item ->
            Row(Modifier.border(1.5.dp, color.copy(alpha = 0.8f), CircleShape).padding(horizontal = 12.dp, vertical = 7.dp),
                verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.size(7.dp).clip(CircleShape).background(color))
                Spacer(Modifier.width(6.dp))
                Text(item, color = color, fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
            }
        }
    }
    @Composable fun badge(text: String, fill: Color) =
        Text(text, color = Color.Black, fontSize = 12.sp, fontWeight = FontWeight.ExtraBold, letterSpacing = 1.sp,
            modifier = Modifier.clip(RoundedCornerShape(6.dp)).background(fill).padding(horizontal = 8.dp, vertical = 4.dp))

    Column(Modifier.verticalScroll(rememberScrollState()).padding(start = 20.dp, end = 20.dp, bottom = 28.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
        // One photo: the venue's own picture, or the place's main Google photo.
        val photo = if (venue != null) {
            (listOf(venue.photoURL) + venue.work.filter { it.kind != PortfolioItem.Kind.VIDEO }.map { it.url }).firstOrNull { it.startsWith("https://") }?.let { it to "" }
        } else d?.photos?.firstOrNull()?.let { it.url to it.by }
        if (photo != null) {
            Box(Modifier.fillMaxWidth().height(210.dp).clip(RoundedCornerShape(16.dp)).background(RowSurface)) {
                AsyncImage(photo.first, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
                if (photo.second.isNotEmpty()) {
                    Text("Photo: ${photo.second}", color = Color.White, fontSize = 11.sp, modifier = Modifier.align(Alignment.BottomStart).padding(8.dp)
                        .clip(CircleShape).background(Color(0x99000000)).padding(horizontal = 6.dp, vertical = 2.dp))
                }
            }
        } else if (fromGoogle && d == null && problem == null) {
            Box(Modifier.fillMaxWidth().height(210.dp).clip(RoundedCornerShape(16.dp)).background(RowSurface), contentAlignment = Alignment.Center) {
                CircularProgressIndicator(color = Pink)
            }
        }

        // Badges, the kind of place, the rating, the name and address.
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                if (booked) badge("BOOKED", AcidLime)
                d?.openNow?.let { open ->
                    if (open) badge("OPEN NOW", LaserCyan)
                    else Text("CLOSED", color = TextSecondary, fontSize = 12.sp, fontWeight = FontWeight.ExtraBold, letterSpacing = 1.sp,
                        modifier = Modifier.border(1.5.dp, BorderLine, RoundedCornerShape(6.dp)).padding(horizontal = 8.dp, vertical = 4.dp))
                }
                val kind = venue?.kind?.label ?: d?.type?.takeIf { it.isNotEmpty() } ?: subtitle
                Text(listOf(kind, d?.price ?: "").filter { it.isNotEmpty() }.joinToString(" · ").uppercase(), color = Pink, fontSize = 13.sp,
                    fontWeight = FontWeight.Bold, letterSpacing = 1.sp, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                d?.rating?.let { r ->
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Filled.Star, null, Modifier.size(14.dp), tint = Pink)
                        Text(" %.1f".format(r), color = Pink, fontWeight = FontWeight.Bold, fontSize = 13.sp)
                        if (d.ratingCount > 0) Text(" (${"%,d".format(d.ratingCount)})", color = TextSecondary, fontSize = 13.sp)
                    }
                }
            }
            Text(d?.name?.takeIf { it.isNotEmpty() } ?: title, color = Color.White, fontSize = 22.sp, fontWeight = FontWeight.Bold)
            val line = d?.address?.takeIf { it.isNotEmpty() } ?: venue?.let { listOf(it.address, it.city).filter { s -> s.isNotEmpty() }.joinToString(", ") } ?: ""
            if (line.isNotEmpty()) Text(line, color = TextSecondary, fontSize = 15.sp)
        }

        if (venue != null) {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                section("MUSIC")
                if (venue.genres.isEmpty()) Text("This venue hasn't listed its music yet.", color = TextSecondary, fontSize = 15.sp)
                else chips(venue.genres, LaserCyan)
            }
            if (venue.about.isNotEmpty()) Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                section("ABOUT")
                Text(venue.about, color = Color.White, fontSize = 15.sp, maxLines = 6, overflow = TextOverflow.Ellipsis)
            }
            val facts = listOf(if (venue.capacity > 0) "Holds ${venue.capacity}" else "", venue.hours, if (venue.typicalPay.isEmpty()) "" else "Pays ${venue.typicalPay}").filter { it.isNotEmpty() }
            if (facts.isNotEmpty()) Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                section("DETAILS")
                facts.forEach { Text(it, color = TextSecondary, fontSize = 15.sp) }
            }
        } else if (problem != null) {
            Text(problem!!, color = TextSecondary, fontSize = 13.sp)
        } else if (d != null) {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                section("MUSIC")
                if (d.music.isEmpty()) Text("Google doesn't say what kind of music plays here yet.", color = TextSecondary, fontSize = 15.sp)
                else {
                    chips(d.music, LaserCyan)
                    Text("From what Google and its reviewers say about this place.", color = TextSecondary.copy(alpha = 0.7f), fontSize = 11.sp)
                }
            }
            val who = d.performers.map { if (it == "DJs" && d.djStyles.isNotEmpty()) "DJs: " + d.djStyles.joinToString(", ") else it }
            if (who.isNotEmpty()) Column(verticalArrangement = Arrangement.spacedBy(10.dp)) { section("WHO PLAYS HERE"); chips(who, Pink) }
            if (d.about.isNotEmpty()) Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                section("ABOUT"); Text(d.about, color = Color.White, fontSize = 15.sp)
            }
            if (d.whatPeopleSay.isNotEmpty()) Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                section("WHAT PEOPLE SAY"); Text(d.whatPeopleSay, color = TextSecondary, fontSize = 15.sp)
            }
            if (d.reviews.isNotEmpty()) Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                section("REVIEWS")
                d.reviews.forEach { rv ->
                    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(RowSurface).border(1.dp, BorderLine, RoundedCornerShape(12.dp)).padding(12.dp),
                        verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text(rv.author, color = Color.White, fontWeight = FontWeight.SemiBold, fontSize = 15.sp, maxLines = 1, overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.weight(1f, fill = false))
                            rv.rating?.let { Text("  " + "★".repeat(it.coerceIn(0, 5)), color = Pink, fontSize = 12.sp) }
                            Spacer(Modifier.weight(1f))
                            Text(rv.whenText, color = TextSecondary, fontSize = 12.sp)
                        }
                        Text(rv.text, color = TextSecondary, fontSize = 15.sp, maxLines = 6, overflow = TextOverflow.Ellipsis)
                    }
                }
            }
            if (d.hours.isNotEmpty()) Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                section("HOURS")
                Row(Modifier.fillMaxWidth().clickable { showWeek = !showWeek }, verticalAlignment = Alignment.CenterVertically) {
                    Text(d.hoursToday?.let { "Today: $it" } ?: "This week", color = Color.White, fontSize = 15.sp, modifier = Modifier.weight(1f))
                    Icon(if (showWeek) Icons.Filled.KeyboardArrowUp else Icons.Filled.KeyboardArrowDown, if (showWeek) "Hide the week" else "Show the week", tint = Pink)
                }
                if (showWeek) d.hours.forEach { Text(it, color = TextSecondary, fontSize = 13.sp) }
            }
        }

        // Buttons.
        val phone = venue?.phone ?: d?.phone ?: ""
        val website = venue?.website ?: d?.website ?: ""
        val phoneLink = if (phone.isNotEmpty()) "tel:" + phone.filter { it.isDigit() || it == '+' } else null
        val websiteLink = if (website.isNotEmpty()) (if (website.startsWith("http")) website else "https://$website") else null
        // The main button is pink; with "Ask to book" on top, View venue / Google Maps become outlined.
        @Composable fun mainButton(text: String, icon: androidx.compose.ui.graphics.vector.ImageVector, filled: Boolean, onClick: () -> Unit) {
            if (filled) Button(onClick, Modifier.fillMaxWidth().height(52.dp), shape = RoundedCornerShape(14.dp)) {
                Icon(icon, null); Spacer(Modifier.width(8.dp)); Text(text, fontWeight = FontWeight.Bold)
            } else OutlinedButton(onClick, Modifier.fillMaxWidth().height(48.dp), shape = RoundedCornerShape(14.dp), border = BorderStroke(1.5.dp, Pink)) {
                Icon(icon, null, tint = Pink); Spacer(Modifier.width(8.dp)); Text(text, color = Pink, fontWeight = FontWeight.Bold)
            }
        }
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            if (canAsk) mainButton("Ask to book", Icons.Filled.EventAvailable, true) {
                if (venue != null) onAskToBook(venue) else notOnApp = true
            }
            if (venue != null) mainButton("View venue", Icons.Filled.Business, !canAsk) { onOpenVenue(venue) }
            else if (!d?.mapsURL.isNullOrEmpty()) mainButton("Open in Google Maps", Icons.AutoMirrored.Filled.OpenInNew, !canAsk) { open(context, d!!.mapsURL) }
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                if (phoneLink != null) OutlinedButton({ open(context, phoneLink) }, Modifier.weight(1f).height(48.dp),
                    shape = RoundedCornerShape(14.dp), border = BorderStroke(1.5.dp, Pink)) {
                    Icon(Icons.Filled.Phone, null, tint = Pink); Spacer(Modifier.width(6.dp)); Text("Call", color = Pink, fontWeight = FontWeight.Bold)
                }
                if (websiteLink != null) OutlinedButton({ open(context, websiteLink) }, Modifier.weight(1f).height(48.dp),
                    shape = RoundedCornerShape(14.dp), border = BorderStroke(1.5.dp, Pink)) {
                    Icon(Icons.Filled.Language, null, tint = Pink); Spacer(Modifier.width(6.dp)); Text("Website", color = Pink, fontWeight = FontWeight.Bold)
                }
            }
        }
        if (fromGoogle) {
            Text("Place details and photos from Google", color = TextSecondary.copy(alpha = 0.7f), fontSize = 11.sp,
                modifier = Modifier.fillMaxWidth(), textAlign = androidx.compose.ui.text.style.TextAlign.Center)
        }

        if (notOnApp) {
            val name = d?.name?.takeIf { it.isNotEmpty() } ?: title
            AlertDialog({ notOnApp = false },
                title = { Text("$name isn't on Artist Sphere yet") },
                text = {
                    Text(if (phoneLink == null && websiteLink == null) "Booking requests open once the venue joins. Google doesn't list a phone number or website for it."
                         else "Booking requests open once the venue joins. Until then, ask them directly.")
                },
                confirmButton = {
                    Row {
                        if (phoneLink != null) TextButton({ notOnApp = false; open(context, phoneLink) }) { Text("Call") }
                        if (websiteLink != null) TextButton({ notOnApp = false; open(context, websiteLink) }) { Text("Website") }
                        TextButton({ notOnApp = false }) { Text("OK") }
                    }
                })
        }
    }
}
