package com.loganscott.gigbook.ui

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
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.ui.draw.clip
import androidx.compose.ui.unit.dp
import com.loganscott.gigbook.MainActivity
import com.loganscott.gigbook.data.*
import com.loganscott.gigbook.logic.*
import java.time.LocalDate
import kotlinx.coroutines.launch

/**
 * The artists' Pay tab: one page you scroll, the gig tracker (with booking requests) first and
 * payments under it. Your venues and + are in the top bar; the waiting booking requests count is on
 * the tab. Venues get PayScreen on its own.
 */
@Composable
fun PayTabScreen() {
    val nav = LocalNav.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val busy = rememberBusy()
    LaunchedEffect(Session.me, MainActivity.returns.intValue) { runCatching { Pay.refreshPayouts() } }
    Screen("Gigs & Pay", back = false, tabRoot = true, navigation = {
        IconButton({ nav.push { YourVenues() } }) { Icon(Icons.Outlined.Map, "Your venues") }
    }, actions = {
        IconButton({ nav.push { GigEditor(Gig(date = Gig.nextShowTime().toEpochMilli()), isNew = true) } }) { Icon(Icons.Default.Add, "Add gig") }
    }) { pad ->
        // The v2 design boards' look (board 5): the afterglow behind, cards and ticket stubs on it.
        LazyColumn(Modifier.padding(pad).fillMaxSize().afterglow(), contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            gigSections(nav)
            item { Spacer(Modifier.height(12.dp)); PageHeading("Pay") }
            paySections(nav, context, scope, busy)
        }
    }
    Notice(busy.error) { busy.error = null }
}

/** The Pay tab: set up payouts (to get paid), pay someone you've booked or messaged, tickets, and every payment. */
@Composable
fun PayScreen(showsRequests: Boolean = false) {
    val nav = LocalNav.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val busy = rememberBusy()

    // Stripe may have finished checking someone's details since the last visit, or they've just
    // come back from Stripe's form (artistsphere://payouts/...).
    LaunchedEffect(Session.me, MainActivity.returns.intValue) { runCatching { Pay.refreshPayouts() } }

    Screen("Pay", back = false, tabRoot = true) { pad ->
        LazyColumn(Modifier.padding(pad).fillMaxSize().afterglow(), contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            // Venues: their booking requests, the way artists have them on Gigs & Pay.
            if (showsRequests) item {
                val waiting = BookingsModel.waitingCount(Session.me, Session.blocked)
                Card {
                    Row(Modifier.fillMaxWidth().clickable { nav.push { BookingsList() } }.padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Outlined.Inbox, null)
                        Text("  Booking requests", Modifier.weight(1f))
                        if (waiting > 0) Badge { Text("$waiting") }
                        Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null)
                    }
                }
            }
            paySections(nav, context, scope, busy)
        }
    }
    Notice(busy.error) { busy.error = null }
}

/** Payouts, paying someone, tickets and every payment: the Pay screen, or the bottom of Gigs & Pay. */
private fun LazyListScope.paySections(nav: Navigator, context: android.content.Context, scope: kotlinx.coroutines.CoroutineScope, busy: Busy) {
    val me = Session.me
    val list = PayModel.visible(Session.blocked)
    val year = LocalDate.now().year
    val (received, sent) = PaymentList.totals(PayModel.payments, me, year)
    item {
        SectionTitle("Getting paid")
        Card {
            when (PayModel.stage) {
                PayoutAccount.Stage.NONE -> TextButton({ scope.launch { busy.run { open(context, Pay.setupLink()) } } }, enabled = !busy.working) {
                    Icon(Icons.Outlined.AccountBalance, null); Text(" Set up payouts")
                }
                PayoutAccount.Stage.UNFINISHED -> TextButton({ scope.launch { busy.run { open(context, Pay.setupLink()) } } }, enabled = !busy.working) {
                    Icon(Icons.Outlined.ErrorOutline, null)
                    Text(if (PayModel.payout?.detailsSubmitted == true) " Stripe is checking your details" else " Finish setting up payouts")
                }
                PayoutAccount.Stage.READY -> {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Default.Verified, null, tint = PaidGreen)
                        Text("  You can get paid", color = PaidGreen)
                    }
                    TextButton({ scope.launch { busy.run { open(context, Pay.dashboardLink()) } } }, enabled = !busy.working) {
                        Icon(Icons.Outlined.OpenInNew, null); Text(" Balance, payouts and bank")
                    }
                }
            }
            if (busy.working) LinearProgressIndicator(Modifier.fillMaxWidth())
        }
        Footnote(when (PayModel.stage) {
            PayoutAccount.Stage.NONE -> "Payments go through Stripe. You'll give Stripe your name, the last four of your SSN (or your business's EIN) and a bank account, once. Artist Sphere never sees them."
            PayoutAccount.Stage.UNFINISHED -> if (PayModel.payout?.detailsSubmitted == true) "Stripe sometimes needs a day to check. Tap to see if it needs anything else."
                else "Stripe still needs a few details before people can pay you."
            PayoutAccount.Stage.READY -> "Money people send you lands in your bank, usually within 2 business days."
        })
    }
    // Venues pay the artists they book; artists are the ones getting paid (PayRules).
    if (PayRules.canPay(Session.role)) item {
        PrimaryButton("Pay an artist", icon = Icons.Default.Send) {
            val people = PayPeople.from(BookingsModel.all, ConnectModel.chats, me, Session.role ?: Role.VENUE, Session.blocked)
            nav.push { PayPersonPicker(people) { p -> nav.pop(); nav.push { PayForm(p) } } }
        }
        Footnote("Pay an artist you've booked or messaged, from your bank account (lowest fee) or by card or Google Pay. " + PayMath.feeRule)
    }
    item {
        SectionTitle("Tickets")
        // Artists sell tickets to their shows; they don't buy them in the app (TicketRules).
        val buys = TicketRules.canBuy(Session.role)
        Card {
            if (buys) LabeledRow("Your tickets", "") { nav.push { MyTicketsScreen() } }
            if (TicketRules.canSell(Session.role)) LabeledRow("Sell tickets", "") { nav.push { EventsScreen() } }
        }
        Footnote(if (buys) "Your tickets: shows you've bought tickets to, ready to scan at the door. Sell tickets: people buy right in the app with a card or Google Pay, and you scan them in at the door."
            else "Sell tickets to your shows: fans buy from your ticket link with a card or Google Pay, and you scan them in at the door.")
    }
    if (received > 0 || sent > 0) item {
        ListHeading("$year through Artist Sphere")
        Card {
            Row {
                Text("Received", Modifier.weight(1f))
                Text(PayMath.format(received), color = PaidGreen, fontFamily = FontFamily.Monospace, fontWeight = FontWeight.SemiBold)
            }
            Row {
                Text("Sent", Modifier.weight(1f))
                Text(PayMath.format(sent), fontFamily = FontFamily.Monospace, fontWeight = FontWeight.SemiBold)
            }
        }
    }
    item { ListHeading("Payments") }
    if (PayModel.loaded && list.isEmpty()) item { Footnote("No payments yet.") }
    items(list, key = { it.id }) { p -> PaymentRow(p, me) { nav.push { PaymentDetail(p) } } }
}

/**
 * One payment: who, a note or the date, and the amount in mono (green for money in that's landed; v2
 * design boards, board 5), with a wristband tag while it's still on its way. PaymentRow in PayViews.swift.
 */
@Composable
fun PaymentRow(p: Payment, me: String, onClick: () -> Unit) {
    val sent = p.sentBy(me)
    val landed = p.status == PaymentStatus.SUCCEEDED
    Row(Modifier.fillMaxWidth().clickable(onClick = onClick).padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Box(Modifier.size(40.dp).clip(CircleShape).background(RowSurface)
            .border(1.dp, if (sent) Pink.copy(alpha = 0.5f) else PaidGreen.copy(alpha = 0.5f), CircleShape), contentAlignment = Alignment.Center) {
            Icon(if (sent) Icons.Default.NorthEast else Icons.Default.SouthWest, null, Modifier.size(18.dp), tint = if (sent) PinkSecondary else PaidGreen)
        }
        Column(Modifier.weight(1f)) {
            Text(if (sent) "To ${p.otherName(me)}" else "From ${p.otherName(me)}", fontWeight = FontWeight.Bold)
            Footnote(p.note.ifEmpty { p.createdAt.dateTime() })
        }
        Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text((if (sent) "−" else "+") + PayMath.format(p.amount), color = if (!sent && landed) PaidGreen else Color.White,
                fontFamily = FontFamily.Monospace, fontWeight = FontWeight.SemiBold)
            if (!landed) StatusTag(p.status.label, when (p.status) {
                PaymentStatus.PROCESSING -> LaserCyan
                PaymentStatus.PENDING -> TextSecondary
                else -> OwedAmber
            })
        }
    }
}

@Composable
fun PaymentDetail(p: Payment) {
    val me = Session.me
    val sent = p.sentBy(me)
    val other = p.otherName(me)
    val help = when (p.status) {
        PaymentStatus.PENDING -> "This payment wasn't finished, so no money moved."
        PaymentStatus.PROCESSING -> if (sent) "Sent from your bank account. It usually takes about 4 business days to clear. If your account is short, the bank sends it back and you'll see it here."
            else "$other sent this from their bank account. It usually clears in about 4 business days, then goes to your bank on Stripe's payout schedule."
        PaymentStatus.FAILED -> if (p.method == PayMethod.BANK) {
            if (sent) "Your bank didn't send this payment (often because the account was short), so no money moved. Try again, or pay by card."
            else "Their bank didn't send this payment, so no money moved. Ask them to try again."
        } else "The card was declined, so no money moved. Try again with another card."
        PaymentStatus.REFUNDED -> "This payment was refunded."
        PaymentStatus.DISPUTED -> "The card holder disputed this payment with their bank. Stripe emails the recipient about what happens next."
        PaymentStatus.CANCELED -> "Canceled. No money moved."
        PaymentStatus.SUCCEEDED -> if (sent) "Paid. To ask for a refund, message $other; they can refund it from their Stripe dashboard."
            else "Paid. It goes to your bank on Stripe's payout schedule (Pay → Balance, payouts and bank)."
    }
    Screen(if (sent) "Sent" else "Received") { pad ->
        FormColumn(pad) {
            Card {
                LabeledRow(if (sent) "To" else "From", other)
                LabeledRow("Amount", PayMath.format(p.amount))
                if (sent) {
                    LabeledRow("Service fee", PayMath.format(p.fee))
                    LabeledRow("You were charged", PayMath.format(p.total))
                }
                LabeledRow("Paid with", (p.method ?: PayMethod.CARD).label)
                LabeledRow("Status", p.status.label)
                LabeledRow("Date", p.createdAt.dateTime())
                if (p.note.isNotEmpty()) LabeledRow("Note", p.note)
            }
            Footnote(help)
        }
    }
}

/** Who to pay: the people you've booked or messaged. */
@Composable
private fun PayPersonPicker(people: List<PayPerson>, pick: (PayPerson) -> Unit) {
    Screen("Pay who?") { pad ->
        LazyColumn(Modifier.padding(pad)) {
            if (people.isEmpty()) item { Empty("Nobody to pay yet", Icons.Outlined.Group, "You can pay anyone you've had a booking with or messaged on Artist Sphere.") }
            items(people, key = { it.uid }) { p -> PersonRow(p.photoURL, p.name, p.role.label) { pick(p) } }
        }
    }
}

/** How much, and a note; then Stripe's payment sheet. */
@Composable
fun PayForm(person: PayPerson, amount: Double = 0.0, bookingId: String = "", startNote: String = "") {
    val nav = LocalNav.current
    val scope = rememberCoroutineScope()
    var dollars by remember { mutableDoubleStateOf(amount) }
    var note by remember { mutableStateOf(startNote) }
    var payable by remember { mutableStateOf<Boolean?>(null) }
    // Bank first: it's far cheaper for the payer.
    var method by remember { mutableStateOf(PayMethod.BANK) }
    var done by remember { mutableStateOf(false) }
    val busy = rememberBusy()
    LaunchedEffect(person.uid) { payable = Pay.canBePaid(person.uid) }
    val cents = PayMath.cents(dollars)
    val q = PayMath.quote(cents, method)
    val problem = if (cents > 0) PayMath.problem(cents, method) else null

    Screen("Pay", navigation = { TextButton({ nav.pop() }) { Text("Cancel") } }) { pad ->
        FormColumn(pad) {
            SectionTitle("Pay ${person.name}")
            NumberField(dollars, { dollars = it }, "Amount")
            Field(note, { note = it }, "What's it for? (optional)", max = Payment.NOTE_LENGTH)
            if (problem != null) Footnote(problem, MaterialTheme.colorScheme.error)
            SectionTitle("Pay with")
            PayMethod.entries.forEach { m ->
                Row(Modifier.fillMaxWidth().clickable { method = m }.padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    Icon(if (m == PayMethod.BANK) Icons.Outlined.AccountBalance else Icons.Outlined.CreditCard, null)
                    Column(Modifier.weight(1f)) {
                        Text(m.label)
                        Footnote(if (m == PayMethod.BANK) "Lowest fee · arrives in about 4 business days" else "Instant · higher fee")
                    }
                    if (cents >= PayMath.MIN_CENTS) Footnote("+" + PayMath.format(PayMath.quote(cents, m).fee))
                    RadioButton(method == m, { method = m })
                }
            }
            if (cents >= PayMath.MIN_CENTS && problem == null) {
                Card {
                    LabeledRow("${person.name} gets", PayMath.format(q.amount))
                    LabeledRow("Service fee", PayMath.format(q.fee))
                    LabeledRow("You pay", PayMath.format(q.total), bold = true)
                }
                Footnote(if (method == PayMethod.BANK) "You'll log in to your bank in Stripe's secure window. Artist Sphere never sees your bank details. The money leaves your account now and reaches ${person.name} in about 4 business days."
                    else PayMath.feeRule)
            }
            if (payable == false) Footnote("${person.name} hasn't set up payouts yet. Ask them to open the Pay tab and tap Set up payouts.", Color(0xFFE65100))
            PrimaryButton(if (cents > 0) "Pay ${PayMath.format(q.total)}" else "Pay", busy = busy.working,
                enabled = payable != false && cents >= PayMath.MIN_CENTS && problem == null) {
                scope.launch { busy.run { done = Pay.pay(person.uid, cents, note, bookingId, method) } }
            }
        }
    }
    if (done) AlertDialog({ done = false; nav.pop() }, confirmButton = { TextButton({ done = false; nav.pop() }) { Text("Done") } },
        title = { Text(if (method == PayMethod.BANK) "Payment sent" else "Paid") },
        text = { Text(if (method == PayMethod.BANK) "${PayMath.format(cents)} is on its way to ${person.name}. Bank payments usually clear in about 4 business days; you'll both see it in Pay."
            else "${person.name} got ${PayMath.format(cents)}.") })
    Notice(busy.error, "Couldn't pay") { busy.error = null }
}
