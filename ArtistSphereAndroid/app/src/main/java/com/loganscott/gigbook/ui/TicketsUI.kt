package com.loganscott.gigbook.ui

import android.Manifest
import android.content.pm.PackageManager
import android.os.VibrationEffect
import android.os.Vibrator
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Undo
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.core.content.ContextCompat
import com.google.mlkit.vision.barcode.BarcodeScannerOptions
import com.google.mlkit.vision.barcode.BarcodeScanning
import com.google.mlkit.vision.barcode.common.Barcode
import com.google.mlkit.vision.common.InputImage
import com.loganscott.gigbook.data.*
import com.loganscott.gigbook.logic.*
import java.time.Instant
import kotlinx.coroutines.launch

// Tickets: a host's events, the editor, the sales dashboard and guest list, the door scanner, the
// Events tab on profiles, buying (Stripe's payment sheet) and Your tickets with their QR codes.
// Nothing in the app sends anyone to the website; the ticket page is for people without the app.

// MARK: Your events

@Composable
fun EventsScreen() {
    val nav = LocalNav.current
    var events by remember { mutableStateOf<List<EventListing>?>(null) }
    var preparing by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    DisposableEffect(Session.me) {
        val l = Tickets.listenMine(Session.me) { events = it }
        onDispose { l.remove() }
    }
    val all = events.orEmpty()
    val upcoming = all.filter { !it.isCancelled && !it.isPast() }
    val finished = all.filter { it.isCancelled || it.isPast() }.reversed()
    Screen("Events") { pad ->
        LazyColumn(Modifier.padding(pad).fillMaxSize(), contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            if (PayModel.stage != PayoutAccount.Stage.READY) item {
                Footnote("Set up payouts in the Pay tab before you sell tickets, so the money has somewhere to go. You can make events now and put them on sale after.")
            }
            item {
                PrimaryButton("New event", icon = Icons.Default.Add, enabled = !preparing) {
                    scope.launch {
                        var draft = EventListing()
                        if (PayModel.stage != PayoutAccount.Stage.READY) draft = draft.copy(status = EventStatus.PAUSED)
                        // A venue's own address is filled in to start with.
                        if (Session.role == Role.VENUE) {
                            preparing = true
                            runCatching { Market.venue(Session.me) }.getOrNull()?.let { PostPlace.of(it) }?.let { draft = draft.copy(place = it) }
                            preparing = false
                        }
                        nav.push { EventEditor(draft) }
                    }
                }
                Footnote("People on Artist Sphere buy right in the app from your profile's Events tab, with a card or Google Pay. Fans without the app can use your ticket link. Buyers pay a service fee on top, so you get the full ticket price. You scan their tickets at the door.")
            }
            if (upcoming.isNotEmpty()) item { SectionTitle("Coming up") }
            items(upcoming, key = { it.id }) { e -> EventRow(e) { nav.push { EventDashboard(e) } } }
            if (finished.isNotEmpty()) item { SectionTitle("Past and cancelled") }
            items(finished, key = { "f" + it.id }) { e -> EventRow(e) { nav.push { EventDashboard(e) } } }
            if (events != null && all.isEmpty()) item { Empty("No events yet", Icons.Outlined.ConfirmationNumber, "Make one for your next show and share its ticket link.") }
        }
    }
}

@Composable
private fun EventRow(e: EventListing, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().clickable(onClick = onClick).padding(vertical = 6.dp), horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically) {
        EventDateBadge(e.startsAt)
        Column {
            Text(e.title, fontWeight = FontWeight.Bold, maxLines = 2)
            Footnote(e.place.name)
            val sold = "${e.ticketsSold} of ${e.capacity} sold"
            Text(when {
                e.isCancelled -> "Cancelled"
                e.isPast() -> sold
                e.status == EventStatus.PAUSED -> "Paused · $sold"
                else -> sold
            }, style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.Bold,
                color = if (e.isCancelled) Color.Red else if (e.status == EventStatus.PAUSED) Color(0xFFE65100) else MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

/** "MAR / 14", like a ticket stub. */
@Composable
fun EventDateBadge(date: Instant) {
    Column(Modifier.size(48.dp, 52.dp).clip(RoundedCornerShape(8.dp)).background(PinkSoft), horizontalAlignment = Alignment.CenterHorizontally) {
        Text(java.time.format.DateTimeFormatter.ofPattern("MMM").withZone(java.time.ZoneId.systemDefault()).format(date).uppercase(),
            Modifier.fillMaxWidth().background(Pink).padding(vertical = 2.dp), color = OnPink,
            style = MaterialTheme.typography.labelSmall, fontWeight = FontWeight.Bold, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
        Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            Text(date.atZone(java.time.ZoneId.systemDefault()).dayOfMonth.toString(), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold)
        }
    }
}

// MARK: Editing

@Composable
private fun EventEditor(start: EventListing) {
    val nav = LocalNav.current
    val scope = rememberCoroutineScope()
    var e by remember { mutableStateOf(start) }
    val busy = rememberBusy()
    val isNew = e.id.isEmpty()
    FormScreen(if (isNew) "New event" else "Edit event", "Save", busy.working, onConfirm = {
        scope.launch { busy.run { Tickets.save(e); nav.pop() } }
    }) {
        Field(e.title, { e = e.copy(title = it) }, "Event name", max = TicketRules.TITLE_LENGTH)
        DateTimeRow("Starts", e.startsAt, { e = e.copy(startsAt = it) }, notBefore = if (isNew) Instant.now() else null)
        LabeledRow(if (e.place.isValid) e.place.name else "Where? Find it on Google Maps", e.place.address) {
            nav.push { PlacePicker("Where is it?") { p -> e = e.copy(place = PostPlace(p.name, p.address, p.city, p.latitude, p.longitude)) } }
        }
        SectionTitle("About the event")
        Field(e.details, { e = e.copy(details = it) }, "Details", singleLine = false, minLines = 4, max = TicketRules.DETAILS_LENGTH)
        Footnote("The lineup, door time, age limit: anything buyers should know.")
        SectionTitle("Tickets")
        e.tiers.forEachIndexed { i, t ->
            Row(Modifier.fillMaxWidth().clickable {
                nav.push { TierEditor(t, e.minimumCapacity(t)) { new -> e = e.copy(tiers = e.tiers.toMutableList().also { it[i] = new }) } }
            }.padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Text(t.name.ifEmpty { "New ticket" })
                    Footnote("${t.capacity} for sale" + if (e.sold(t) > 0) " · ${e.sold(t)} sold" else "")
                }
                Text(if (t.price > 0) PayMath.format(t.price) else "Set a price")
                IconButton({
                    if (e.canRemove(t)) e = e.copy(tiers = e.tiers.filterIndexed { j, _ -> j != i })
                    else busy.error = "Tickets that have sold can't be removed. Lower how many are for sale instead."
                }) { Icon(Icons.Default.Delete, "Remove") }
            }
        }
        if (e.tiers.size < TicketRules.MAX_TIERS) TextButton({
            e = e.copy(tiers = e.tiers + TicketTier(name = "", price = e.tiers.lastOrNull()?.price ?: 2000))
        }) { Icon(Icons.Default.Add, null); Text(" Add a kind of ticket") }
        Footnote("For example General admission, VIP or Early bird, each with its own price and number. Buyers pay a service fee on top, so you get the full price.")
        Segmented(listOf(EventStatus.ON_SALE, EventStatus.PAUSED), e.status, { if (it == EventStatus.ON_SALE) "On sale" else "Paused" }) { e = e.copy(status = it) }
        Footnote(if (PayModel.stage != PayoutAccount.Stage.READY) "Set up payouts in the Pay tab before putting tickets on sale. Until then, save it as Paused."
            else "Paused keeps the ticket page up but stops sales.")
    }
    Notice(busy.error, "Almost there") { busy.error = null }
}

@Composable
private fun TierEditor(start: TicketTier, minimum: Int, onChange: (TicketTier) -> Unit) {
    var t by remember { mutableStateOf(start) }
    LaunchedEffect(t) { onChange(t) }
    Screen(t.name.ifEmpty { "Ticket" }) { pad ->
        FormColumn(pad) {
            Field(t.name, { t = t.copy(name = it) }, "Name, like General admission or VIP", max = TicketRules.TIER_NAME_LENGTH)
            NumberField(PayMath.dollars(t.price), { t = t.copy(price = PayMath.cents(it)) }, "Price")
            IntField(t.capacity, { t = t.copy(capacity = it) }, "How many for sale")
            if (minimum > 0) Footnote("$minimum already sold or being bought, so it can't go below that.")
            Field(t.details, { t = t.copy(details = it) }, "Details (optional): what's included", singleLine = false, max = TicketRules.TIER_DETAILS_LENGTH)
            if (t.price >= TicketRules.MIN_PRICE) {
                val q = PayMath.ticketQuote(t.price, 1)
                SectionTitle("For one ticket")
                Card {
                    LabeledRow("You get", PayMath.format(t.price))
                    LabeledRow("Service fee", PayMath.format(q.fee))
                    LabeledRow("Buyer pays", PayMath.format(q.total), bold = true)
                }
                Footnote("The service fee covers card processing and Artist Sphere (5% + 99¢ a ticket). Buyers see the price with fees included.")
            }
        }
    }
}

// MARK: An event's dashboard

@Composable
private fun EventDashboard(start: EventListing) {
    val nav = LocalNav.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var event by remember { mutableStateOf<EventListing?>(start) }
    var orders by remember { mutableStateOf(emptyList<TicketOrder>()) }
    var tickets by remember { mutableStateOf(emptyList<Ticket>()) }
    var scanning by remember { mutableStateOf(false) }
    var confirmCancel by remember { mutableStateOf(false) }
    var confirmDelete by remember { mutableStateOf(false) }
    val busy = rememberBusy()
    DisposableEffect(start.id) {
        val ls = listOf(
            Tickets.listenEvent(start.id) { if (it == null) nav.pop() else event = it },
            Tickets.listenOrders(start.id, start.hostId) { orders = it },
            Tickets.listenTickets(start.id) { tickets = it },
        )
        onDispose { ls.forEach { it.remove() } }
    }
    val e = event ?: return
    val (soldCount, earned) = TicketMath.sales(orders)
    val admitted = TicketMath.checkedIn(tickets)
    val valid = tickets.count { it.status != TicketStatus.VOID }
    Screen("Event", actions = { if (!e.isCancelled) TextButton({ nav.push { EventEditor(e) } }) { Text("Edit") } }) { pad ->
        FormColumn(pad) {
            Text(e.title, style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
            Text(e.startsAt.fullDateTime())
            Footnote(e.place.label)
            Text(if (e.isPast() && !e.isCancelled) "Over" else e.status.label, fontWeight = FontWeight.Bold,
                color = if (e.isCancelled) Color.Red else if (e.status == EventStatus.PAUSED) Color(0xFFE65100) else Color(0xFF2E7D32))
            if (!e.isCancelled) {
                PrimaryButton("Scan tickets at the door", icon = Icons.Default.QrCodeScanner) { scanning = true }
                e.webURL?.let { url -> SecondaryButton("Share the ticket link", icon = Icons.Default.Share) { share(context, "Tickets for ${e.title}\n$url") } }
                Footnote("People with the app buy from your profile's Events tab. For everyone else, post the link, put it in your bio, or turn it into a QR code for posters.")
            }
            SectionTitle("Sales")
            Card {
                e.tiers.forEach { t -> LabeledRow(t.name, "${e.sold(t)} of ${t.capacity} · ${PayMath.format(t.price)}") }
                LabeledRow("Tickets sold", "$soldCount")
                LabeledRow("You've made", PayMath.format(earned))
                LabeledRow("Checked in", "$admitted of $valid")
            }
            Footnote("Ticket money lands in your Stripe balance, then your bank, like other payments (Pay → Balance, payouts and bank).")
            Card { LabeledRow("Guest list", "${TicketMath.guests(orders).size} orders") { nav.push { GuestList(orders, tickets) } } }
            if (!e.isCancelled) {
                if (!e.isPast()) SecondaryButton(if (e.status == EventStatus.ON_SALE) "Pause sales" else "Put tickets on sale", enabled = !busy.working) {
                    scope.launch { busy.run { Tickets.setStatus(e, if (e.status == EventStatus.ON_SALE) EventStatus.PAUSED else EventStatus.ON_SALE) } }
                }
                TextButton({ confirmCancel = true }, enabled = !busy.working) { Text("Cancel event", color = MaterialTheme.colorScheme.error) }
            }
            if (orders.isEmpty() && e.ticketsSold == 0) TextButton({ confirmDelete = true }, enabled = !busy.working) {
                Text("Delete event", color = MaterialTheme.colorScheme.error)
            }
        }
    }
    if (scanning) Scanner(e, tickets) { scanning = false }
    if (confirmCancel) Confirm("Cancel ${e.title}?",
        if (e.ticketsSold > 0) "Sales stop and the ticket page says it's cancelled. ${e.ticketsSold} tickets have been sold, and buyers aren't refunded automatically: contact Artist Sphere (Profile → gear → Help and contact) to refund them. This can't be undone."
        else "Sales stop and the ticket page says it's cancelled. This can't be undone.",
        "Cancel event", onConfirm = { scope.launch { busy.run { Tickets.setStatus(e, EventStatus.CANCELLED) } } }, onDismiss = { confirmCancel = false })
    if (confirmDelete) Confirm("Delete ${e.title}?", "Its ticket page stops working.", "Delete event",
        onConfirm = { scope.launch { busy.run { Tickets.delete(e.id); nav.pop() } } }, onDismiss = { confirmDelete = false })
    Notice(busy.error) { busy.error = null }
}

/** Who bought tickets, A to Z, and how many of each order have come in. */
@Composable
private fun GuestList(orders: List<TicketOrder>, tickets: List<Ticket>) {
    var search by remember { mutableStateOf("") }
    val all = TicketMath.guests(orders)
    val key = search.searchKey
    val shown = if (key.isEmpty()) all else all.filter { (it.name + " " + it.email).searchKey.contains(key) }
    val refunded = orders.filter { it.status == OrderStatus.REFUNDED || it.status == OrderStatus.DISPUTED }
    Screen("Guest list") { pad ->
        LazyColumn(Modifier.padding(pad).fillMaxSize(), contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            item { SearchField(search, { search = it }, "Name or email") }
            if (all.isEmpty()) item { Empty("No tickets sold yet", Icons.Outlined.Groups, "Buyers show up here as soon as they've paid.") }
            items(shown, key = { it.id }) { o ->
                val scanned = TicketMath.scanned(o, tickets)
                Column {
                    Row {
                        Text(o.name.ifEmpty { "No name" }, Modifier.weight(1f), fontWeight = FontWeight.Bold)
                        Text("$scanned/${o.count} in", style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.Bold,
                            color = if (scanned == o.count) Color(0xFF2E7D32) else MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                    Text(o.summary, style = MaterialTheme.typography.bodyMedium)
                    if (o.email.isNotEmpty()) Footnote(o.email)
                }
            }
            if (refunded.isNotEmpty()) {
                item { SectionTitle("Refunded or disputed") }
                items(refunded, key = { "r" + it.id }) { o -> Column { Text(o.name.ifEmpty { "No name" }); Footnote("${o.summary} · ${o.status.label}") } }
            }
        }
    }
}

// MARK: The door

/** Full-screen camera that checks each ticket's QR code with the server, so a copy can't get in twice. */
@Composable
private fun Scanner(event: EventListing, tickets: List<Ticket>, onClose: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var allowed by remember { mutableStateOf(ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) }
    var denied by remember { mutableStateOf(false) }
    val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { allowed = it; denied = !it }
    LaunchedEffect(Unit) { if (!allowed) ask.launch(Manifest.permission.CAMERA) }
    // Back from Settings with the camera allowed: start scanning.
    androidx.lifecycle.compose.LifecycleEventEffect(androidx.lifecycle.Lifecycle.Event.ON_RESUME) {
        if (ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) { allowed = true; denied = false }
    }
    var result by remember { mutableStateOf<ScanResult?>(null) }
    var problem by remember { mutableStateOf<String?>(null) }
    var busy by remember { mutableStateOf(false) }
    var lastText by remember { mutableStateOf("") }
    var lastAt by remember { mutableLongStateOf(0L) }
    var undoText by remember { mutableStateOf<String?>(null) }

    fun buzz(good: Boolean) {
        val v = context.getSystemService(Vibrator::class.java) ?: return
        v.vibrate(VibrationEffect.createPredefined(if (good) VibrationEffect.EFFECT_CLICK else VibrationEffect.EFFECT_DOUBLE_CLICK))
    }

    fun handle(text: String) {
        if (busy) return
        // The camera sees the same code many times a second.
        val now = System.currentTimeMillis()
        if (text == lastText && now - lastAt < 4000) return
        lastText = text
        lastAt = now
        busy = true
        problem = null
        scope.launch {
            try {
                val r = Tickets.checkIn(event.id, text)
                result = r
                undoText = if (r.isGood) text else null
                buzz(r.isGood)
            } catch (e: Exception) {
                problem = e.friendly
                lastText = ""
                buzz(false)
            }
            busy = false
        }
    }

    Dialog(onClose, DialogProperties(usePlatformDefaultWidth = false)) {
        Box(Modifier.fillMaxSize().background(Color.Black)) {
            if (allowed) {
                QRCamera(::handle)
                Box(Modifier.align(Alignment.Center).size(240.dp).border(3.dp, Color.White.copy(alpha = 0.8f), RoundedCornerShape(24.dp)))
            } else if (denied) {
                Column(Modifier.align(Alignment.Center).padding(24.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                    Text("Artist Sphere needs the camera to scan tickets.", color = Color.White, fontWeight = FontWeight.Bold)
                    // After "Don't allow" twice Android stops asking, so this goes to the app's settings, as on the iPhone.
                    Button({
                        context.startActivity(android.content.Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                            android.net.Uri.fromParts("package", context.packageName, null)))
                    }) { Text("Open Settings") }
                }
            }
            Row(Modifier.fillMaxWidth().statusBarsPadding().padding(12.dp).clip(RoundedCornerShape(16.dp)).background(Color.Black.copy(alpha = 0.55f)).padding(12.dp),
                verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Text(event.title, color = Color.White, fontWeight = FontWeight.Bold, maxLines = 1)
                    Text("Checked in ${TicketMath.checkedIn(tickets)} of ${tickets.count { it.status != TicketStatus.VOID }}", color = Color.White)
                }
                Button(onClose) { Text("Done") }
            }
            Column(Modifier.align(Alignment.BottomCenter).navigationBarsPadding().padding(16.dp), horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(10.dp)) {
                val r = result
                when {
                    busy -> CircularProgressIndicator(color = Color.White)
                    problem != null -> ScanCard(Color.Gray, Icons.Default.WifiOff, "Couldn't check", problem!!)
                    r != null -> {
                        ScanCard(if (r.isGood) Color(0xFF2E7D32) else if (r == ScanResult.Undone) Color.Gray else Color(0xFFC62828),
                            if (r.isGood) Icons.Default.CheckCircle else if (r == ScanResult.Undone) Icons.AutoMirrored.Filled.Undo else Icons.Default.Block,
                            r.title, r.detail { it.time() })
                        if (r.isGood && undoText != null) OutlinedButton({
                            val t = undoText ?: return@OutlinedButton
                            scope.launch {
                                busy = true
                                try { result = Tickets.checkIn(event.id, t, undo = true); undoText = null; lastText = "" } catch (e: Exception) { problem = e.friendly }
                                busy = false
                            }
                        }) { Text("Undo this scan", color = Color.White) }
                    }
                    else -> Text("Point the camera at a ticket's QR code.", Modifier.clip(RoundedCornerShape(50)).background(Color.Black.copy(alpha = 0.55f)).padding(12.dp), color = Color.White)
                }
            }
        }
    }
}

@Composable
private fun ScanCard(color: Color, icon: androidx.compose.ui.graphics.vector.ImageVector, title: String, detail: String) {
    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(20.dp)).background(color).padding(16.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(14.dp)) {
        Icon(icon, null, Modifier.size(40.dp), tint = Color.White)
        Column {
            Text(title, color = Color.White, style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
            Text(detail, color = Color.White)
        }
    }
}

/** The back camera, reporting each QR code it reads (ML Kit, on the phone). */
@Composable
private fun QRCamera(onCode: (String) -> Unit) {
    val context = LocalContext.current
    val lifecycle = LocalLifecycleOwner.current
    val latest by rememberUpdatedState(onCode)
    AndroidView({ ctx ->
        val view = PreviewView(ctx)
        val future = ProcessCameraProvider.getInstance(ctx)
        future.addListener({
            val provider = future.get()
            val preview = Preview.Builder().build().also { it.surfaceProvider = view.surfaceProvider }
            val scanner = BarcodeScanning.getClient(BarcodeScannerOptions.Builder().setBarcodeFormats(Barcode.FORMAT_QR_CODE).build())
            val analysis = ImageAnalysis.Builder().setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST).build()
            analysis.setAnalyzer(ContextCompat.getMainExecutor(ctx)) { proxy ->
                val media = proxy.image
                if (media == null) { proxy.close(); return@setAnalyzer }
                scanner.process(InputImage.fromMediaImage(media, proxy.imageInfo.rotationDegrees))
                    .addOnSuccessListener { codes -> codes.firstOrNull()?.rawValue?.let { latest(it) } }
                    .addOnCompleteListener { proxy.close() }
            }
            provider.unbindAll()
            provider.bindToLifecycle(lifecycle, CameraSelector.DEFAULT_BACK_CAMERA, preview, analysis)
        }, ContextCompat.getMainExecutor(ctx))
        view
    }, Modifier.fillMaxSize(), onRelease = { runCatching { ProcessCameraProvider.getInstance(context).get().unbindAll() } })
}

// MARK: On profiles

/** A profile's Events tab: upcoming events with Tickets buttons. On your own, a way in to sell tickets. */
@Composable
fun ProfileEventsTab(events: List<EventListing>, loaded: Boolean, isMine: Boolean, name: String, compact: Boolean = false) {
    val nav = LocalNav.current
    Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        if (isMine) SecondaryButton("Sell tickets to your events", icon = Icons.Outlined.ConfirmationNumber) { nav.push { EventsScreen() } }
        if (events.isEmpty()) {
            // Sharing the tab with services and prices: one quiet line, not a big empty screen.
            if (loaded && compact) Footnote(if (isMine) "No upcoming events. Make one and people buy tickets right here." else "No upcoming shows with tickets right now.")
            else if (loaded) Empty("No upcoming events", Icons.Outlined.ConfirmationNumber,
                if (isMine) "Make an event. People buy tickets right here on your profile, or from its ticket link." else "When $name sells tickets to a show, it shows up here.")
            else Loading()
        }
        events.forEach { e -> EventCard(e, isMine) }
    }
}

@Composable
private fun EventCard(event: EventListing, mine: Boolean) {
    val nav = LocalNav.current
    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(MaterialTheme.colorScheme.surfaceVariant.copy(alpha = 0.5f))
        .clickable(enabled = mine) { nav.push { EventDashboard(event) } }.padding(12.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        EventDateBadge(event.startsAt)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(event.title, fontWeight = FontWeight.Bold)
            Footnote(event.startsAt.dateTime())
            Footnote(event.place.label)
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(event.priceLabel, Modifier.weight(1f), fontWeight = FontWeight.Bold, style = MaterialTheme.typography.bodyMedium)
                when {
                    mine -> Footnote("${event.ticketsSold} of ${event.capacity} sold")
                    // Artists sell tickets rather than buy them; they can still pass a show's link along.
                    event.canBuy() && !TicketRules.canBuy(Session.role) -> event.webURL?.let { url ->
                        val context = LocalContext.current
                        OutlinedButton({ share(context, "Tickets for ${event.title}\n$url") }, contentPadding = PaddingValues(horizontal = 14.dp)) { Text("Share") }
                    }
                    // Bought right here, in Stripe's payment sheet.
                    event.canBuy() -> Button({ nav.push { BuyTickets(event) } }, contentPadding = PaddingValues(horizontal = 14.dp)) { Text("Tickets") }
                    else -> Footnote(if (event.status == EventStatus.PAUSED) "Not on sale yet" else "Sold out")
                }
            }
        }
    }
}

// MARK: Buying

/** Pick tickets and pay, without leaving the app. */
@Composable
fun BuyTickets(start: EventListing) {
    val nav = LocalNav.current
    val scope = rememberCoroutineScope()
    var event by remember { mutableStateOf(start) }
    var cart by remember { mutableStateOf(TicketCart()) }
    var name by remember { mutableStateOf("") }
    var bought by remember { mutableStateOf<BoughtOrder?>(null) }
    val busy = rememberBusy()
    // What's left changes live as other people buy.
    DisposableEffect(start.id) {
        val l = Tickets.listenEvent(start.id) { e -> if (e != null) { event = e; cart = cart.fit(e) } }
        onDispose { l.remove() }
    }
    bought?.let { o ->
        Screen("Tickets", navigation = { TextButton({ nav.pop() }) { Text("Done") } }) { pad -> Box(Modifier.padding(pad)) { BoughtOrderBody(o, justBought = true) } }
        return
    }
    val e = event
    val quote = cart.quote(e)
    Screen("Tickets", navigation = { TextButton({ nav.pop() }, enabled = !busy.working) { Text("Cancel") } }) { pad ->
        FormColumn(pad) {
            // A poster across the top (branding/redesign/board.png): the event's stage-light art with
            // the title over it, then the facts in two columns.
            FeatureCard(e.title, if (e.hostName.isNotEmpty()) "Hosted by ${e.hostName}" else "",
                tag = java.time.format.DateTimeFormatter.ofPattern("EEE MMM d").withZone(java.time.ZoneId.systemDefault()).format(e.startsAt).uppercase(),
                tagColor = Pink, height = 300.dp, titleSize = 30.sp)
            Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                Column(Modifier.weight(1f)) { Footnote("When"); Text(e.startsAt.fullDateTime(), fontWeight = FontWeight.SemiBold, style = MaterialTheme.typography.bodyMedium) }
                Column(Modifier.weight(1f)) { Footnote("Where"); Text(e.place.label, fontWeight = FontWeight.SemiBold, style = MaterialTheme.typography.bodyMedium) }
            }
            if (e.details.isNotBlank()) Text(e.details, style = MaterialTheme.typography.bodyMedium)
            if (!e.canBuy()) Footnote(when {
                e.isCancelled -> "This event was cancelled."
                e.isPast() -> "This event has already happened."
                e.status == EventStatus.PAUSED -> "Tickets aren't on sale right now."
                else -> "Sold out."
            }, MaterialTheme.colorScheme.error)
            SectionTitle("Tickets")
            e.tiers.forEach { t ->
                val left = e.left(t)
                val n = cart.count(t)
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text(t.name, fontWeight = FontWeight.Bold)
                        if (t.details.isNotEmpty()) Footnote(t.details)
                        Text("${PayMath.format(EventListing.allIn(t.price))} incl. fees", style = MaterialTheme.typography.bodyMedium)
                        if (left == 0) Text("Sold out", color = Color.Red, style = MaterialTheme.typography.labelMedium)
                        else if (left <= 10) Text("Only $left left", color = Color(0xFFE65100), style = MaterialTheme.typography.labelMedium)
                    }
                    if (left > 0 && e.canBuy()) {
                        IconButton({ cart = cart.set(t, n - 1, e) }, enabled = n > 0) { Icon(Icons.Default.Remove, "One less ${t.name}") }
                        Text("$n", fontWeight = FontWeight.Bold)
                        IconButton({ cart = cart.set(t, n + 1, e) }, enabled = n < cart.maximum(t, e)) { Icon(Icons.Default.Add, "One more ${t.name}") }
                    }
                }
            }
            Footnote("Prices include the service fee. Up to ${TicketRules.MAX_PER_ORDER} tickets an order.")
            SectionTitle("Name for the guest list")
            Field(name, { name = it }, "Your name", max = 80)
            Footnote("Leave it blank to use your profile name.")
            if (quote != null) {
                Card {
                    LabeledRow("Tickets (${cart.count})", PayMath.format(quote.amount))
                    LabeledRow("Service fee", PayMath.format(quote.fee))
                    LabeledRow("Total", PayMath.format(quote.total), bold = true)
                }
                Footnote("Pay with a card or Google Pay, right here through Stripe. The host gets the full ticket price; the service fee covers card processing and Artist Sphere. Your tickets show up in the app straight away.")
                PrimaryButton("Pay ${PayMath.format(quote.total)}", busy = busy.working, enabled = e.canBuy()) {
                    scope.launch {
                        busy.run {
                            when (val r = Tickets.buy(e.id, cart, name)) {
                                is Tickets.Purchase.Bought -> bought = r.order
                                Tickets.Purchase.Cancelled -> {}
                            }
                        }
                    }
                }
            }
        }
    }
    Notice(busy.error) { busy.error = null }
}

/** Every ticket you've bought in the app (Pay → Your tickets). */
@Composable
fun MyTicketsScreen() {
    val nav = LocalNav.current
    var orders by remember { mutableStateOf<List<BoughtOrder>?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(Unit) {
        try { orders = Tickets.mine() } catch (e: Exception) { error = e.friendly; orders = emptyList() }
    }
    val (upcoming, past) = BoughtOrder.sorted(orders.orEmpty())
    Screen("Your tickets", tabRoot = true) { pad ->
        LazyColumn(Modifier.padding(pad).fillMaxSize(), contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            if (orders == null) item { Loading() }
            else if (orders!!.isEmpty()) item {
                Empty("No tickets yet", Icons.Outlined.ConfirmationNumber, error ?: "Tickets you buy from an artist's or venue's Events tab show up here, ready to scan at the door.")
            }
            if (upcoming.isNotEmpty()) item { SectionTitle("Coming up") }
            items(upcoming, key = { it.id }) { o -> BoughtRow(o) { nav.push { BoughtOrderScreen(o) } } }
            if (past.isNotEmpty()) item { SectionTitle("Past, cancelled and refunded") }
            items(past, key = { "p" + it.id }) { o -> BoughtRow(o) { nav.push { BoughtOrderScreen(o) } } }
        }
    }
}

@Composable
private fun BoughtRow(o: BoughtOrder, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().clickable(onClick = onClick).padding(vertical = 6.dp), horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically) {
        o.event?.let { EventDateBadge(it.startsAt) }
        Column {
            Text(o.event?.title ?: "Event", fontWeight = FontWeight.Bold, maxLines = 2)
            Footnote(o.summary)
            o.note?.let { Text(it, color = Color.Red, style = MaterialTheme.typography.labelMedium) }
        }
    }
}

@Composable
private fun BoughtOrderScreen(o: BoughtOrder) {
    Screen("Tickets") { pad -> Box(Modifier.padding(pad)) { BoughtOrderBody(o, justBought = false) } }
}

/** One order: the event, and each ticket's QR code to show at the door. */
@Composable
private fun BoughtOrderBody(o: BoughtOrder, justBought: Boolean) {
    LazyColumn(contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
        if (justBought) item { Text("You're going! Find these anytime in Your tickets.", color = Color(0xFF2E7D32), fontWeight = FontWeight.Bold) }
        o.event?.let { e ->
            item {
                Column {
                    Text(e.title, style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
                    Text(e.startsAt.fullDateTime())
                    Footnote(listOf(e.placeName, e.placeAddress).filter { it.isNotEmpty() }.joinToString(", "))
                    if (e.hostName.isNotEmpty()) Footnote("Hosted by ${e.hostName}")
                }
            }
        }
        o.note?.let { note ->
            item {
                Text(if (o.status == OrderStatus.PAID) "$note. Contact the host about a refund." else "$note: these tickets won't scan at the door.", color = Color.Red)
            }
        }
        items(o.tickets, key = { it.id }) { t -> TicketCard(t, voided = o.status != OrderStatus.PAID) }
        item {
            Card {
                LabeledRow(o.summary, PayMath.format(o.subtotal))
                LabeledRow("Service fee", PayMath.format(o.fee))
                LabeledRow("Paid", PayMath.format(o.total), bold = true)
            }
        }
    }
}

/** One ticket: a big QR code for the door scanner. */
@Composable
private fun TicketCard(t: BoughtTicket, voided: Boolean) {
    val usable = !voided && t.status == TicketStatus.VALID
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(Color.White).border(1.dp, Pink.copy(alpha = 0.3f), RoundedCornerShape(16.dp)).padding(16.dp),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(Modifier.fillMaxWidth()) {
            Text(t.tierName, Modifier.weight(1f), color = Color.Black, fontWeight = FontWeight.Bold)
            if (t.of > 1) Text("${t.n} of ${t.of}", color = Color.DarkGray)
        }
        Box(Modifier.size(220.dp)) {
            QRCode(t.qr, Modifier.fillMaxSize().then(if (usable) Modifier else Modifier.background(Color.White.copy(alpha = 0.75f))))
            if (!usable) Box(Modifier.fillMaxSize().background(Color.White.copy(alpha = 0.75f)))
        }
        Text(t.short, color = Color.DarkGray, fontFamily = FontFamily.Monospace, style = MaterialTheme.typography.labelMedium)
        if (t.holderName.isNotEmpty()) Text(t.holderName, color = Color.Black)
        if (t.status == TicketStatus.USED) Text("Scanned in", color = Color.DarkGray, fontWeight = FontWeight.Bold)
        else if (!usable) Text("Not valid", color = Color.Red, fontWeight = FontWeight.Bold)
    }
}
