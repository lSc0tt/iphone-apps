package com.loganscott.gigbook.ui

import android.content.Intent
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.FileProvider
import com.loganscott.gigbook.data.*
import com.loganscott.gigbook.logic.*
import java.io.File
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import kotlinx.coroutines.launch

private fun Gig.year() = start.atZone(ZoneId.systemDefault()).year

/** A big heading that starts each part of the artists' Gigs & Pay page, in Unbounded. */
@Composable
fun PageHeading(text: String) {
    Text(text, fontFamily = ArchivoExpanded, fontWeight = FontWeight.ExtraBold, fontSize = 22.sp, color = Color.White,
        modifier = Modifier.padding(top = 8.dp))
}

/** A list section's title, white, not shouting in capitals (v2 design boards). */
@Composable
fun ListHeading(text: String) {
    Text(text, Modifier.padding(top = 10.dp), color = Color.White, fontWeight = FontWeight.Bold, style = MaterialTheme.typography.titleMedium)
}

/**
 * The artists' gig tracker, as the first part of the Gigs & Pay page (PayTabScreen): tonight's show,
 * booking requests, this year's money, then every gig.
 */
fun LazyListScope.gigSections(nav: Navigator) {
    val gigs = GigStore.gigs.sortedByDescending { it.date }
    val now = Instant.now()
    val today = LocalDate.now().atStartOfDay(ZoneId.systemDefault()).toInstant()
    val upcoming = gigs.filter { it.start >= today }.reversed()
    val past = gigs.filter { it.start < today }
    val owed = past.filter { !it.paid && it.status.counts }.sumOf { it.pay }
    val year = LocalDate.now().year
    val t = GigMath.totals(gigs.filter { it.year() == year }.map { it.figures })
    val showDay = gigs.lastOrNull { GigPlan.isShowDay(it.start, it.loadInAt, it.setMinutes, it.status, now) }

    item { PageHeading("Gigs") }
    // Tonight's show, big and glanceable, above everything else.
    if (showDay != null) item(key = "showday") { ShowDayCard(showDay) }
    // Booking requests live here for artists (the tab bar is full).
    item {
        val waiting = BookingsModel.waitingCount(Session.me, Session.blocked)
        Card {
            Row(Modifier.fillMaxWidth().clickable { nav.push { BookingsList() } }, verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Outlined.Inbox, null)
                Text("  Booking requests", Modifier.weight(1f))
                if (waiting > 0) Badge { Text("$waiting") }
                Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null)
            }
        }
    }
    // This year at a glance, in a rimmed card (v2 design boards, board 5): what you earned in big
    // Unbounded numbers, a green tag when you're paid up or an amber one for what's owed, and the miles.
    // Tap for the full Money screen (totals, tax export, settings).
    item {
        Column(Modifier.fillMaxWidth().clickable { nav.push { MoneyScreen() } }, verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Column(Modifier.fillMaxWidth().rimCard().padding(16.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("Earned in $year", Modifier.weight(1f), color = TextSecondary, style = MaterialTheme.typography.bodyMedium)
                    Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, tint = TextSecondary)
                }
                Text(money(t.income), color = Color.White, fontFamily = ArchivoExpanded, fontWeight = FontWeight.ExtraBold, fontSize = 32.sp, maxLines = 1)
                if (t.owed > 0) StatusTag("Owed ${money(t.owed)}", OwedAmber)
                else if (t.income > 0) StatusTag("Paid up", PaidGreen)
            }
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                MoneyStat("OWED TO YOU", money(t.owed), OwedAmber, Modifier.weight(1f))
                MoneyStat("MILES", "%.0f".format(t.miles), LaserCyan, Modifier.weight(1f))
            }
        }
    }
    if (gigs.isEmpty()) item { Empty("No gigs yet", Icons.Outlined.MusicNote, "Tap + to add your next show: the venue, the pay, the setlist and how far you drove.") }
    if (upcoming.isNotEmpty()) item { ListHeading("Coming up") }
    items(upcoming, key = { it.uid }) { GigRow(it) }
    if (past.isNotEmpty()) item { ListHeading("Past") }
    items(past, key = { it.uid }) { GigRow(it) }
    if (owed > 0) item { Footnote("${money(owed)} still owed to you.", OwedAmber) }
}

@Composable
private fun MoneyStat(label: String, value: String, color: Color, modifier: Modifier) {
    Column(modifier.plainCard().padding(14.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(label, color = color, fontFamily = FontFamily.Monospace, fontWeight = FontWeight.SemiBold, fontSize = 11.sp, letterSpacing = 1.sp)
        Text(value, color = Color.White, fontFamily = ArchivoExpanded, fontWeight = FontWeight.ExtraBold, fontSize = 20.sp, maxLines = 1)
    }
}

/**
 * Show day at a glance: where, when, who to call and whether it's paid, readable mid-load-in.
 * Shows from 6 hours before load-in until an hour after the set (GigPlan.isShowDay).
 */
@Composable
private fun ShowDayCard(g: Gig) {
    val context = LocalContext.current
    var now by remember { mutableStateOf(Instant.now()) }
    LaunchedEffect(g.uid) {
        while (true) {
            kotlinx.coroutines.delay(30_000)
            now = Instant.now()
        }
    }
    SectionTitle("Show day")
    Card {
        Text(GigPlan.countdown(g.start, g.loadInAt, g.setMinutes, now), style = MaterialTheme.typography.headlineMedium,
            fontWeight = FontWeight.Bold, color = Pink)
        Text(g.title, style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
        Row(Modifier.fillMaxWidth().padding(vertical = 6.dp), horizontalArrangement = Arrangement.spacedBy(20.dp)) {
            g.loadInAt?.let { Stat("Load-in", it.time(), Modifier) }
            Stat("Set", g.start.time(), Modifier)
            if (g.setMinutes > 0) Stat("Length", GigPlan.setLength(g.setMinutes), Modifier)
            if (g.pay > 0) Stat(if (g.paid) "Paid" else "Pay", money(g.pay), Modifier, if (g.paid) Color(0xFF2E7D32) else null)
        }
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            GigPlan.directionsURL(g.venueAddress, g.latitude, g.longitude)?.let { u ->
                OutlinedButton({ open(context, u) }) { Icon(Icons.Default.DirectionsCar, null); Text(" Directions") }
            }
            GigPlan.phoneURL(g.contactPhone)?.let { u -> OutlinedButton({ open(context, u) }) { Icon(Icons.Default.Phone, null); Text(" Call") } }
            GigPlan.phoneURL(g.contactPhone, "sms")?.let { u -> OutlinedButton({ open(context, u) }) { Icon(Icons.Default.Sms, null); Text(" Text") } }
        }
        if (g.contactName.isNotBlank()) Footnote("Ask for ${g.contactName.trim()}")
        if (g.pay > 0 && !g.paid && g.start < now) {
            PrimaryButton("Mark as paid", icon = Icons.Default.CheckCircle) { GigStore.upsert(g.copy(paid = true)) }
        }
    }
}

@Composable
private fun Stat(label: String, value: String, modifier: Modifier, color: Color? = null) {
    Column(modifier) {
        Footnote(label)
        Text(value, fontWeight = FontWeight.Bold, color = color ?: MaterialTheme.colorScheme.onSurface, maxLines = 1)
    }
}

@Composable
private fun GigRow(g: Gig) {
    val nav = LocalNav.current
    var menu by remember { mutableStateOf(false) }
    // A ticket stub (v2 design boards, board 2): the date big on the stub (lit pink while it's coming up),
    // the times and pay in mono, and wristband tags for paid, owed, on hold or cancelled.
    val now = Instant.now()
    val today = LocalDate.now().atStartOfDay(ZoneId.systemDefault()).toInstant()
    Box(Modifier.padding(vertical = 2.dp)) {
        TicketStub(g.start, lit = g.start >= today && g.status != GigStatus.CANCELLED,
            Modifier.alpha(if (g.status == GigStatus.CANCELLED) 0.55f else 1f).clickable { nav.push { GigEditor(g, isNew = false) } }) {
            Row(verticalAlignment = Alignment.Top) {
                Text(g.title, Modifier.weight(1f), color = Color.White, fontFamily = ArchivoExpanded, fontWeight = FontWeight.ExtraBold,
                    fontSize = 15.sp, maxLines = 2, textDecoration = if (g.status == GigStatus.CANCELLED) TextDecoration.LineThrough else null)
                Icon(Icons.Default.MoreVert, "More", Modifier.size(22.dp).clickable { menu = true }, tint = TextSecondary)
            }
            val time = g.start.time()
            val whenText = g.loadInAt?.let { if (g.start >= now) "Load-in ${it.time()} · $time" else time } ?: time
            Text(if (g.pay > 0) "$whenText · ${money(g.pay)}" else whenText, color = TextSecondary,
                fontFamily = FontFamily.Monospace, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                if (g.status == GigStatus.HOLD) StatusTag(g.status.label, PinkSecondary)
                if (g.status == GigStatus.CANCELLED) StatusTag(g.status.label, TextSecondary)
                if (g.pay > 0 && g.start < now && g.status.counts) {
                    if (g.paid) StatusTag("Paid", PaidGreen) else StatusTag("Owed", OwedAmber)
                }
            }
        }
        DropdownMenu(menu, { menu = false }) {
            DropdownMenuItem({ Text(if (g.paid) "Mark unpaid" else "Mark paid") }, { menu = false; GigStore.upsert(g.copy(paid = !g.paid)) })
            DropdownMenuItem({ Text("Delete", color = MaterialTheme.colorScheme.error) }, { menu = false; GigStore.delete(g) })
        }
    }
}

@Composable
fun GigEditor(start: Gig, isNew: Boolean) {
    val nav = LocalNav.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var g by remember { mutableStateOf(start) }
    var roundTrip by remember { mutableStateOf(true) }
    var working by remember { mutableStateOf(false) }
    var milesError by remember { mutableStateOf<String?>(null) }
    val home = GigStore.home

    // Saved gigs save as you go, like the iPhone app; new ones on Save.
    LaunchedEffect(g) { if (!isNew) GigStore.upsert(g) }

    fun workOutMiles() {
        val h = home ?: return
        val lat = g.latitude ?: return
        val lon = g.longitude ?: return
        scope.launch {
            working = true
            try {
                val one = Places.drivingMiles(h.first, h.second, lat, lon)
                g = g.copy(miles = Math.round(one * (if (roundTrip) 2 else 1) * 10) / 10.0)
                milesError = null
            } catch (e: Exception) {
                milesError = "Couldn't get a driving route: ${e.friendly}"
            }
            working = false
        }
    }

    fun setDate(new: Instant) {
        // Moving the gig moves its load-in with it.
        val shift = new.toEpochMilli() - g.date
        g = g.copy(date = new.toEpochMilli(), loadIn = g.loadIn?.plus(shift))
    }

    val body: @Composable ColumnScope.() -> Unit = {
        SectionTitle("When and where")
        Segmented(GigStatus.entries, g.status, { it.label }) { g = g.copy(statusRaw = it.name) }
        DateTimeRow("Set time", g.start, ::setDate)
        LabeledRow(g.venueName.ifEmpty { "Choose venue" }, g.venueAddress) {
            nav.push {
                PlacePicker("Find the venue") { p ->
                    g = g.copy(venueName = p.name, venueAddress = p.address, latitude = p.latitude, longitude = p.longitude)
                    milesError = null
                    if (home != null && g.miles == 0.0) workOutMiles()
                }
            }
        }
        Field(g.venueName, { g = g.copy(venueName = it) }, "Or type a venue name")
        SectionTitle("Times")
        ToggleRow("Load-in time", g.loadIn != null, { g = g.copy(loadIn = if (it) g.date - 3_600_000 else null) })
        g.loadInAt?.let { l -> DateTimeRow("Load-in", l, { g = g.copy(loadIn = it.toEpochMilli()) }) }
        MinutesStepper("Set length", g.setMinutes, 600) { g = g.copy(setMinutes = it) }
        if (Reminders.enabled && g.status == GigStatus.CONFIRMED) Footnote("You get a reminder 2 hours before ${if (g.loadIn == null) "the set" else "load-in"}.")
        SectionTitle("Booker or contact")
        Field(g.contactName, { g = g.copy(contactName = it) }, "Name")
        Field(g.contactPhone, { g = g.copy(contactPhone = it) }, "Phone", keyboard = androidx.compose.ui.text.input.KeyboardType.Phone)
        Field(g.contactEmail, { g = g.copy(contactEmail = it) }, "Email", keyboard = androidx.compose.ui.text.input.KeyboardType.Email)
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            GigPlan.phoneURL(g.contactPhone)?.let { u -> TextButton({ open(context, u) }) { Icon(Icons.Outlined.Phone, null); Text(" Call") } }
            GigPlan.phoneURL(g.contactPhone, "sms")?.let { u -> TextButton({ open(context, u) }) { Icon(Icons.Outlined.Sms, null); Text(" Text") } }
            GigPlan.emailURL(g.contactEmail)?.let { u -> TextButton({ open(context, u) }) { Icon(Icons.Outlined.Email, null); Text(" Email") } }
        }
        SectionTitle("Money")
        NumberField(g.pay, { g = g.copy(pay = it) }, "Pay")
        ToggleRow("Paid", g.paid, { g = g.copy(paid = it) })
        Field(g.paymentMethod, { g = g.copy(paymentMethod = it) }, "Paid how? (cash, Venmo, check...)")
        NumberField(g.expenses, { g = g.copy(expenses = it) }, "Expenses")
        SectionTitle("Driving")
        NumberField(g.miles, { g = g.copy(miles = it) }, "Miles", prefix = null)
        ToggleRow("Round trip", roundTrip, { roundTrip = it })
        TextButton(::workOutMiles, enabled = !working && g.hasPlace && home != null) {
            Text("Work out the drive from home")
            if (working) CircularProgressIndicator(Modifier.padding(start = 8.dp).size(16.dp), strokeWidth = 2.dp)
        }
        Footnote(when {
            home == null -> "Set your home address in Gigs → Money → Settings to work out miles."
            !g.hasPlace -> "Choose the venue from Google Maps to work out miles."
            milesError != null -> milesError!!
            else -> {
                val rate = MileageRate.rate(g.start, null)
                "Deduction at ${"$%.3f".format(rate)}/mile (IRS rate on this date): ${money(g.miles * rate)}."
            }
        })
        SectionTitle("Setlist")
        Field(g.setlist, { g = g.copy(setlist = it) }, "Setlist", singleLine = false, minLines = 4)
        SectionTitle("Notes")
        Field(g.notes, { g = g.copy(notes = it) }, "Notes", singleLine = false, minLines = 2)
        if (!isNew) {
            SecondaryButton("Share day sheet", icon = Icons.Default.Share) { share(context, GigPlan.daySheet(g.details)) }
            Footnote("Where, when, the contact, setlist and notes, for your bandmates. Pay isn't included.")
            TextButton({ GigStore.delete(g); nav.pop() }) { Text("Delete gig", color = MaterialTheme.colorScheme.error) }
        }
    }
    if (isNew) FormScreen("New gig", "Save", onConfirm = { GigStore.upsert(g); nav.pop() }, content = body)
    else Screen(g.title) { pad -> FormColumn(pad, body) }
}

/** The year's money, the tax export, and settings. */
@Composable
private fun MoneyScreen() {
    val nav = LocalNav.current
    val context = LocalContext.current
    val now = LocalDate.now().year
    val years = (GigStore.gigs.map { it.year() } + now).toSet().sortedDescending()
    var year by remember { mutableIntStateOf(now) }
    var homeName by remember { mutableStateOf(GigStore.homeName) }
    var rate by remember { mutableDoubleStateOf(GigStore.rateOverride) }
    var reminders by remember { mutableStateOf(Reminders.enabled) }
    val yearGigs = GigStore.gigs.filter { it.year() == year }.map { it.figures }
    val override = rate.takeIf { it > 0 }
    val t = GigMath.totals(yearGigs, override)
    Screen("Money") { pad ->
        FormColumn(pad) {
            Picker("Year", years, year, { "$it" }) { year = it }
            Card {
                LabeledRow("Gigs", "${t.count}")
                LabeledRow("Income", money(t.income))
                LabeledRow("Received", money(t.received))
                LabeledRow("Still owed", money(t.owed))
                LabeledRow("Expenses", money(t.expenses))
                LabeledRow("Miles driven", "%.1f".format(t.miles))
                LabeledRow("Mileage deduction", money(t.mileageDeduction))
                LabeledRow("Net after deductions", money(t.net), bold = true)
            }
            Footnote("Mileage uses the IRS business rate for each gig's date (${"%.1f".format(MileageRate.irs(Instant.now()) * 100)}¢ a mile now) unless you set your own below. Not tax advice: check with your tax preparer.")
            SecondaryButton("Export $year as a spreadsheet", icon = Icons.Outlined.TableChart, enabled = yearGigs.isNotEmpty()) {
                val dir = File(context.cacheDir, "exports").apply { mkdirs() }
                val f = File(dir, "Gigs $year.csv").apply { writeText(GigMath.csv(yearGigs, override)) }
                val uri = FileProvider.getUriForFile(context, "${context.packageName}.files", f)
                context.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("text/csv")
                    .putExtra(Intent.EXTRA_STREAM, uri).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION), null))
            }
            Footnote("A CSV file that opens in Excel, Google Sheets or Numbers, ready for Schedule C.")
            SectionTitle("Settings")
            LabeledRow("Home", homeName.ifEmpty { "Not set" }) {
                nav.push {
                    PlacePicker("Your home address") { p ->
                        homeName = p.address.ifEmpty { p.name }
                        GigStore.homeName = homeName
                        GigStore.home = p.latitude to p.longitude
                    }
                }
            }
            ToggleRow("Gig and payment reminders", reminders, { reminders = it; Reminders.enabled = it })
            NumberField(rate, { rate = it; GigStore.rateOverride = it }, "Own mileage rate (blank: IRS)")
        }
    }
}

/** Every venue you've played or will play, each opening in Google Maps (the iPhone app shows a map). */
@Composable
fun YourVenues() {
    val context = LocalContext.current
    val placed = GigStore.gigs.filter { it.hasPlace }.sortedByDescending { it.date }
    Screen("Your venues") { pad ->
        LazyColumn(Modifier.padding(pad).fillMaxSize(), contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            if (placed.isEmpty()) item { Empty("No venues yet", Icons.Outlined.Map, "Pick a venue from Google Maps on a gig and it shows up here.") }
            items(placed, key = { it.uid }) { g ->
                Row(Modifier.fillMaxWidth().clickable {
                    open(context, PostPlace(g.title, g.venueAddress, "", g.latitude!!, g.longitude!!).mapsURL)
                }.padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Default.Place, null, tint = if (g.start > Instant.now()) Pink else Color.Gray)
                    Column(Modifier.weight(1f).padding(start = 10.dp)) {
                        Text(g.title, fontWeight = FontWeight.Bold)
                        Footnote("${g.start.date()} · ${g.venueAddress}")
                    }
                }
            }
        }
    }
}
