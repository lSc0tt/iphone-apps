package com.loganscott.gigbook.ui

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.OpenInNew
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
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
import kotlin.math.*
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.launch

/**
 * Discover's venue map: Artist Sphere venues as pink pins, and "Search this area" for music venues,
 * bars and clubs on Google Maps (gray pins). Drawn from Google roadmap tiles that come through the
 * mapTiles function (data/Places.kt), so no Google key is ever in the app. The web version is
 * src/ui/map.tsx.
 */
@Composable
fun VenueMap(venues: List<VenueProfile>, city: String, onOpenVenue: (VenueProfile) -> Unit, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val density = LocalDensity.current
    val scope = rememberCoroutineScope()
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
    var selectedVenue by remember { mutableStateOf<VenueProfile?>(null) }
    var selectedPlace by remember { mutableStateOf<NearbyPlace?>(null) }
    var searching by remember { mutableStateOf(false) }
    var moved by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf<String?>(null) }
    var credit by remember { mutableStateOf("") }

    fun worldPx() = tilePx * 2.0.pow(zoom)
    fun bounds(): DoubleArray { // north, south, east, west
        val w = worldPx()
        return doubleArrayOf(
            MapMath.latOf((cy - size.height / 2.0 / w).coerceIn(0.0, 1.0)),
            MapMath.latOf((cy + size.height / 2.0 / w).coerceIn(0.0, 1.0)),
            MapMath.wrapLon(MapMath.lonOf(cx + size.width / 2.0 / w)),
            MapMath.wrapLon(MapMath.lonOf(cx - size.width / 2.0 / w)),
        )
    }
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

    // Start where the person is: their city's venues, else the city itself, else every venue.
    LaunchedEffect(size != IntSize.Zero, venues.isNotEmpty()) {
        if (size == IntSize.Zero || placed) return@LaunchedEffect
        val pinned = venues.filter { it.latitude != null && it.longitude != null }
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

    // Google's data credit for what's on screen, once the map settles.
    LaunchedEffect(Unit) {
        snapshotFlow { Triple(zoom.roundToInt(), (cx * 2000).roundToInt(), (cy * 2000).roundToInt()) }.collectLatest {
            if (size == IntSize.Zero) return@collectLatest
            delay(600)
            val b = bounds()
            runCatching { Places.attribution(zoom.roundToInt(), b[0], b[1], b[2], b[3]) }.getOrNull()?.let { credit = it }
        }
    }

    fun searchArea() {
        if (searching) return
        if (zoom < 9) { error = "Zoom in to a town or city first."; return }
        searching = true; error = null
        scope.launch {
            try {
                val lat = MapMath.latOf(cy); val lon = MapMath.wrapLon(MapMath.lonOf(cx))
                val b = bounds()
                val found = Places.nearby(lat, lon, MapMath.searchRadiusMiles(lat, lon, b[0], b[2]))
                google = found
                moved = false
                if (found.isEmpty()) error = "No music venues, bars or clubs found here on Google Maps."
            } catch (e: Exception) { error = e.friendly }
            searching = false
        }
    }

    Box(
        modifier
            .clip(RoundedCornerShape(14.dp))
            .background(Color(0xFFE8E6E1))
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
                    moved = true
                }
            }
            .pointerInput(Unit) {
                detectTapGestures(
                    onTap = { selectedVenue = null; selectedPlace = null },
                    onDoubleTap = { p ->
                        val before = worldPx()
                        val wx = cx + (p.x - size.width / 2.0) / before
                        val wy = cy + (p.y - size.height / 2.0) / before
                        zoom = (zoom + 1).coerceIn(3.0, 19.0)
                        val after = worldPx()
                        cx = (wx - (p.x - size.width / 2.0) / after).let { it - floor(it) }
                        cy = (wy - (p.y - size.height / 2.0) / after).coerceIn(0.0, 1.0)
                        moved = true
                    },
                )
            },
    ) {
        // Tiles at the nearest whole zoom, scaled for the fraction in between.
        val h = headers
        if (h != null && size != IntSize.Zero) {
            val tz = zoom.roundToInt().coerceIn(3, 19)
            val n = 1 shl tz
            val scale = 2.0.pow(zoom - tz)
            val shown = tilePx * scale
            val centerX = cx * n * tilePx
            val centerY = cy * n * tilePx
            val i0 = floor((centerX - size.width / 2.0 / scale) / tilePx).toInt()
            val i1 = floor((centerX + size.width / 2.0 / scale) / tilePx).toInt()
            val j0 = max(0, floor((centerY - size.height / 2.0 / scale) / tilePx).toInt())
            val j1 = min(n - 1, floor((centerY + size.height / 2.0 / scale) / tilePx).toInt())
            val tileDp = with(density) { shown.toFloat().toDp() }
            val netHeaders = remember(h) { NetworkHeaders.Builder().apply { h.forEach { (k, v) -> set(k, v) } }.build() }
            for (j in j0..j1) for (i in i0..i1) {
                val x = ((i % n) + n) % n
                val url = "${Places.TILES}/$tz/$x/$j"
                val left = size.width / 2.0 + (i * tilePx - centerX) * scale
                val top = size.height / 2.0 + (j * tilePx - centerY) * scale
                key(tz, i, j) {
                    AsyncImage(
                        model = remember(url, netHeaders) {
                            ImageRequest.Builder(context).data(url).httpHeaders(netHeaders)
                                // Google's terms: keep tiles only as long as its Cache-Control says.
                                // The memory cache (this session only) is well within that.
                                .diskCachePolicy(CachePolicy.DISABLED).memoryCacheKey(url).build()
                        },
                        contentDescription = null,
                        contentScale = ContentScale.FillBounds,
                        modifier = Modifier.offset { IntOffset(left.roundToInt(), top.roundToInt()) }.requiredSize(tileDp + 0.5.dp),
                    )
                }
            }
        }

        // Pins: where a lat/lon lands on screen (the nearest copy of the world, after panning around it).
        fun screen(lat: Double, lon: Double): IntOffset {
            val w = worldPx()
            var dx = MapMath.worldX(lon) - cx
            dx -= round(dx)
            return IntOffset((size.width / 2.0 + dx * w).roundToInt(), (size.height / 2.0 + (MapMath.worldY(lat) - cy) * w).roundToInt())
        }
        if (size != IntSize.Zero) {
            val pinPx = with(density) { 32.dp.roundToPx() }
            MapMath.withoutListed(google, venues, { it.name }, { it.latitude }, { it.longitude }).forEach { p ->
                val at = screen(p.latitude, p.longitude)
                val small = with(density) { 24.dp.roundToPx() }
                Icon(Icons.Filled.Place, p.name, tint = Color(0xFF5F6368),
                    modifier = Modifier.offset { IntOffset(at.x - small / 2, at.y - small) }.size(24.dp)
                        .clickable { selectedPlace = p; selectedVenue = null })
            }
            venues.forEach { v ->
                if (v.latitude == null || v.longitude == null) return@forEach
                val at = screen(v.latitude, v.longitude)
                Icon(Icons.Filled.Place, v.name, tint = Pink,
                    modifier = Modifier.offset { IntOffset(at.x - pinPx / 2, at.y - pinPx) }.size(32.dp)
                        .clickable {
                            // An unclaimed page (made from public listings) opens Google's card for the
                            // same place, with its photos, reviews and hours, as before the page existed.
                            val match = if (v.unclaimed) google.firstOrNull { MapMath.sameSpot(it.name, it.latitude, it.longitude, v) } else null
                            if (match != null) { selectedPlace = match; selectedVenue = null } else { selectedVenue = v; selectedPlace = null }
                        })
            }
        }

        // "Search this area", zoom buttons, the error line.
        Column(Modifier.align(Alignment.TopCenter).padding(top = 10.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            if (moved) {
                Surface(onClick = { searchArea() }, shape = RoundedCornerShape(18.dp), shadowElevation = 4.dp, color = MaterialTheme.colorScheme.surface) {
                    Row(Modifier.padding(horizontal = 14.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                        if (searching) CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp)
                        else Icon(Icons.Filled.Search, null, Modifier.size(16.dp))
                        Text("  Search this area", fontWeight = FontWeight.SemiBold)
                    }
                }
            }
            error?.let {
                Text(it, color = Color.White, fontSize = 13.sp, modifier = Modifier.padding(top = 8.dp, start = 16.dp, end = 16.dp)
                    .clip(RoundedCornerShape(10.dp)).background(Color(0xCC000000)).padding(horizontal = 12.dp, vertical = 6.dp))
            }
        }
        Column(Modifier.align(Alignment.CenterEnd).padding(end = 8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            listOf(Icons.Filled.Add to "Zoom in", Icons.Filled.Remove to "Zoom out").forEachIndexed { k, (icon, label) ->
                SmallFloatingActionButton(onClick = { zoom = (zoom + if (k == 0) 1 else -1).coerceIn(3.0, 19.0); moved = true },
                    containerColor = MaterialTheme.colorScheme.surface, shape = CircleShape) { Icon(icon, label) }
            }
        }

        // Google's logo and data credit, bottom left, never covered (Map Tiles API policies).
        Row(Modifier.align(Alignment.BottomStart).padding(start = 10.dp, bottom = 5.dp), verticalAlignment = Alignment.Bottom) {
            Image(painterResource(R.drawable.google_maps_logo), "Google Maps", Modifier.height(18.dp))
            if (credit.isNotEmpty()) {
                Text(credit, fontSize = 10.sp, color = Color(0xFF3C4043), maxLines = 1, overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.padding(start = 8.dp).background(Color(0xBFFFFFFF), RoundedCornerShape(3.dp)).padding(horizontal = 4.dp))
            }
        }

        // The tapped pin.
        val v = selectedVenue
        val p = selectedPlace
        if (v != null || p != null) {
            Card(Modifier.align(Alignment.BottomCenter).padding(start = 10.dp, end = 10.dp, bottom = 34.dp).widthIn(max = 420.dp).fillMaxWidth()
                .shadow(8.dp, RoundedCornerShape(12.dp))) {
                Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    if (v != null) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Avatar(v.photoURL, v.name, 44.dp)
                            Column(Modifier.weight(1f).padding(start = 10.dp)) {
                                Text(v.name, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                Text(listOf(v.kind.label, v.city).filter { it.isNotBlank() }.joinToString(" · "),
                                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                            }
                            IconButton({ selectedVenue = null }) { Icon(Icons.Filled.Close, "Close") }
                        }
                        PrimaryButton("View venue", icon = Icons.Filled.Business) { onOpenVenue(v) }
                    } else if (p != null) {
                        Row(verticalAlignment = Alignment.Top) {
                            Column(Modifier.weight(1f)) {
                                Text(p.name, fontWeight = FontWeight.Bold)
                                Text(listOf(p.type, p.address).filter { it.isNotBlank() }.joinToString(" · "),
                                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                Text("On Google Maps, not on Artist Sphere yet", style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(top = 4.dp))
                            }
                            IconButton({ selectedPlace = null }) { Icon(Icons.Filled.Close, "Close") }
                        }
                        if (p.mapsURL.isNotEmpty()) SecondaryButton("Open in Google Maps", icon = Icons.AutoMirrored.Filled.OpenInNew) { open(context, p.mapsURL) }
                    }
                }
            }
        }
    }
}
