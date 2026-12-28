import AuthenticationServices
import SwiftUI

/// The Pay tab: set up payouts (to get paid), pay someone you've booked or messaged, and every
/// payment in and out.
struct PayView: View {
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var pay: PayModel
    @EnvironmentObject private var bookings: BookingsModel
    @EnvironmentObject private var connect: ConnectModel
    @Environment(\.webAuthenticationSession) private var webAuth
    @Environment(\.openURL) private var openURL
    @State private var paying: PayPerson?
    @State private var picked: PayPerson?
    @State private var choosing = false
    @State private var working = false
    @State private var error: String?
    @State private var refreshedFor: String?

    private var me: String { session.uid ?? "" }

    /// Inside the artists' Pay tab (MoneyTab), which has the navigation stack and the app's routes.
    var embedded = false

    /// Just the sections, for the artists' Gigs & Pay page (MoneyTab), under the gig sections.
    var sectionsOnly = false

    /// Booking requests at the top (venues' Pay tab), the way artists have them on Gigs & Pay.
    var showsRequests = false

    var body: some View {
        if sectionsOnly {
            paySections
        } else if embedded {
            payList
        } else {
            NavigationStack { payList.appRoutes() }
        }
    }

    @ViewBuilder private var paySections: some View {
        let list = pay.visible(blocked: session.blocked)
        let year = Calendar.current.component(.year, from: Date())
        let t = PaymentList.totals(pay.payments, me: me, year: year)
                if showsRequests {
                    Section {
                        NavigationLink(value: AppRoute.bookings) {
                            Label("Booking requests", systemImage: "tray")
                        }
                        .badge(bookings.waitingCount(me: me, blocked: session.blocked))
                    } header: {
                        Text("Bookings").font(.ui(.headline)).foregroundStyle(.white).textCase(nil)
                    }
                }
                payoutsSection
                    // Stripe may have finished checking someone's details since the last visit. Once
                    // per account, not every time you come back from a screen (pull down to check again).
                    .task(id: me) {
                        guard refreshedFor != me else { return }
                        refreshedFor = me
                        await refresh()
                    }
                    .alert("Artist Sphere", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                        Button("OK", role: .cancel) {}
                    } message: {
                        Text(error ?? "")
                    }
                // Venues pay the artists they book; artists are the ones getting paid (PayRules).
                if PayRules.canPay(session.role) {
                    Section {
                        Button {
                            choosing = true
                        } label: {
                            Label("Pay an artist", systemImage: "paperplane.fill").font(.ui(.headline))
                        }
                    } footer: {
                        Text("Pay an artist you've booked or messaged, from your bank account (lowest fee) or by card or Apple Pay. " + PayMath.feeRule)
                    }
                }
                Section {
                    // Artists sell tickets to their shows; they don't buy them in the app (TicketRules).
                    if TicketRules.canBuy(session.role) {
                        NavigationLink(value: AppRoute.myTickets) {
                            Label("Your tickets", systemImage: "qrcode")
                        }
                    }
                    if TicketRules.canSell(session.role) {
                        NavigationLink(value: AppRoute.events) {
                            Label("Sell tickets", systemImage: "ticket").font(.ui(.headline))
                        }
                    }
                } header: {
                    Text("Tickets")
                } footer: {
                    Text(TicketRules.canBuy(session.role)
                         ? "Your tickets: shows you've bought tickets to, ready to scan at the door. Sell tickets: people buy right in the app with a card or Apple Pay, and you scan them in at the door."
                         : "Sell tickets to your shows: fans buy from your ticket link with a card or Apple Pay, and you scan them in at the door.")
                }
                if t.received > 0 || t.sent > 0 {
                    Section {
                        HStack {
                            Text("Received").font(.ui(.subheadline))
                            Spacer()
                            Text(PayMath.format(t.received)).font(.mono(15, .semibold, relativeTo: .subheadline)).foregroundStyle(Color.paidGreen)
                        }
                        HStack {
                            Text("Sent").font(.ui(.subheadline))
                            Spacer()
                            Text(PayMath.format(t.sent)).font(.mono(15, .semibold, relativeTo: .subheadline))
                        }
                    } header: {
                        Text("\(String(year)) through Artist Sphere").font(.ui(.headline)).foregroundStyle(.white).textCase(nil)
                    }
                }
                Section {
                    if pay.loaded && list.isEmpty {
                        Text("No payments yet.").foregroundStyle(Color.textSecondary)
                    }
                    ForEach(list) { p in
                        NavigationLink(value: AppRoute.payment(p.id)) { PaymentRow(payment: p, me: me) }
                    }
                } header: {
                    Text("Payments").font(.ui(.headline)).foregroundStyle(.white).textCase(nil)
                }
    }

    @ViewBuilder private var payList: some View {
            List { Group { paySections }
                .listRowBackground(Color.raised.opacity(0.85)).listRowSeparatorTint(Color.border)
            }
            .scrollContentBackground(.hidden)
            .background(Afterglow())
            .tabRootTitle("Pay", hidden: !embedded)
            .refreshable { await refresh() }
            // The form opens once the picker has gone (two sheets can't overlap).
            .sheet(isPresented: $choosing, onDismiss: {
                paying = picked
                picked = nil
            }) {
                NavigationStack {
                    PayPersonPicker(people: PayPeople.from(bookings: bookings.all, chats: connect.chats, me: me,
                                                           myRole: session.role ?? .artist, blocked: session.blocked)) { p in
                        picked = p
                        choosing = false
                    }
                }
            }
            .sheet(item: $paying) { p in
                NavigationStack { PayForm(person: p) }
            }
    }

    @ViewBuilder private var payoutsSection: some View {
        Section {
            switch pay.stage {
            case .none:
                Button { Task { await setUp() } } label: {
                    Label("Set up payouts", systemImage: "building.columns")
                }
                .disabled(working)
            case .unfinished:
                Button { Task { await setUp() } } label: {
                    Label(pay.payout?.detailsSubmitted == true ? "Stripe is checking your details" : "Finish setting up payouts",
                          systemImage: "exclamationmark.circle")
                }
                .disabled(working)
            case .ready:
                Label("You can get paid", systemImage: "checkmark.seal.fill").foregroundStyle(Color.paidGreen)
                Button { Task { await openDashboard() } } label: {
                    Label("Balance, payouts and bank", systemImage: "arrow.up.right.square")
                }
                .disabled(working)
            }
            if working { ProgressView().frame(maxWidth: .infinity) }
        } header: {
            if sectionsOnly {
                // The start of the Pay part of the Gigs & Pay page.
                VStack(alignment: .leading, spacing: 6) {
                    Text("Pay").font(.display(22, .heavy, relativeTo: .title2)).foregroundStyle(.white).textCase(nil)
                    Text("Getting paid")
                }
                .padding(.top, 12)
            } else {
                Text("Getting paid")
            }
        } footer: {
            switch pay.stage {
            case .none:
                Text("Payments go through Stripe. You'll give Stripe your name, the last four of your SSN (or your business's EIN) and a bank account, once. Artist Sphere never sees them.")
            case .unfinished:
                Text(pay.payout?.detailsSubmitted == true
                     ? "Stripe sometimes needs a day to check. Tap to see if it needs anything else."
                     : "Stripe still needs a few details before people can pay you.")
            case .ready:
                Text("Money people send you lands in your bank, usually within 2 business days.")
            }
        }
    }

    private func setUp() async {
        working = true
        defer { working = false }
        do {
            let url = try await Pay.setupLink()
            // Stripe's form opens in a browser sheet and comes back on artistsphere://payouts/...
            let back = try? await webAuth.authenticate(using: url, callbackURLScheme: "artistsphere")
            let account = try await Pay.refreshPayouts()
            if back?.lastPathComponent == "refresh", !account.ready {
                // The link expired before they finished: open a fresh one.
                if let again = try? await Pay.setupLink() {
                    _ = try? await webAuth.authenticate(using: again, callbackURLScheme: "artistsphere")
                    try await Pay.refreshPayouts()
                }
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func openDashboard() async {
        working = true
        defer { working = false }
        do { openURL(try await Pay.dashboardLink()) } catch { self.error = error.localizedDescription }
    }

    private func refresh() async {
        _ = try? await Pay.refreshPayouts()
    }
}

/// One payment: who, a note or the date, and the amount in mono (green for money in, the
/// colour for money that's landed; v2 design boards, board 5), with a wristband tag while it's
/// still on its way.
struct PaymentRow: View {
    let payment: Payment
    let me: String

    var body: some View {
        let sent = payment.sent(by: me)
        let landed = payment.status == .succeeded
        HStack(spacing: 12) {
            Image(systemName: sent ? "arrow.up.right" : "arrow.down.left")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(sent ? Color.brandSecondary : Color.paidGreen)
                .frame(width: 40, height: 40)
                .background(Color.surface, in: Circle())
                .overlay(Circle().strokeBorder(sent ? Color.brand.opacity(0.5) : Color.paidGreen.opacity(0.5), lineWidth: 1))
            VStack(alignment: .leading, spacing: 2) {
                Text(sent ? "To \(payment.otherName(of: me))" : "From \(payment.otherName(of: me))").font(.ui(.headline))
                Text(payment.note.isEmpty ? payment.createdAt.formatted(date: .abbreviated, time: .shortened) : payment.note)
                    .font(.ui(.caption)).foregroundStyle(Color.textSecondary).lineLimit(1)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                Text((sent ? "−" : "+") + PayMath.format(payment.amount))
                    .font(.mono(15, .semibold, relativeTo: .subheadline))
                    .foregroundStyle(!sent && landed ? Color.paidGreen : .white)
                if !landed {
                    StatusTag(text: payment.status.label,
                              color: payment.status == .processing ? .laserCyan : payment.status == .pending ? .textSecondary : .owedAmber)
                }
            }
        }
    }
}

struct PaymentDetail: View {
    let payment: Payment
    @EnvironmentObject private var session: Session

    var body: some View {
        let me = session.uid ?? ""
        let sent = payment.sent(by: me)
        List { Group {
            Section {
                LabeledContent(sent ? "To" : "From", value: payment.otherName(of: me))
                LabeledContent("Amount", value: PayMath.format(payment.amount))
                if sent {
                    LabeledContent("Service fee", value: PayMath.format(payment.fee))
                    LabeledContent("You were charged", value: PayMath.format(payment.total))
                }
                LabeledContent("Paid with", value: (payment.method ?? .card).label)
                LabeledContent("Status", value: payment.status.label)
                LabeledContent("Date", value: payment.createdAt.formatted(date: .abbreviated, time: .shortened))
                if !payment.note.isEmpty { LabeledContent("Note", value: payment.note) }
            }
            Section {
                Text(help(sent: sent)).font(.ui(.footnote)).foregroundStyle(Color.textSecondary)
            }
            }
            .listRowBackground(Color.surface).listRowSeparatorTint(Color.border)
        }
        .navigationTitle(sent ? "Sent" : "Received")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func help(sent: Bool) -> String {
        switch payment.status {
        case .pending: return "This payment wasn't finished, so no money moved."
        case .processing:
            return sent
                ? "Sent from your bank account. It usually takes about 4 business days to clear. If your account is short, the bank sends it back and you'll see it here."
                : "\(payment.otherName(of: session.uid ?? "")) sent this from their bank account. It usually clears in about 4 business days, then goes to your bank on Stripe's payout schedule."
        case .failed:
            return payment.method == .bank
                ? (sent ? "Your bank didn't send this payment (often because the account was short), so no money moved. Try again, or pay by card."
                        : "Their bank didn't send this payment, so no money moved. Ask them to try again.")
                : "The card was declined, so no money moved. Try again with another card."
        case .refunded: return "This payment was refunded."
        case .disputed: return "The card holder disputed this payment with their bank. Stripe emails the recipient about what happens next."
        case .canceled: return "Canceled. No money moved."
        case .succeeded:
            return sent
                ? "Paid. To ask for a refund, message \(payment.otherName(of: session.uid ?? "")); they can refund it from their Stripe dashboard."
                : "Paid. It goes to your bank on Stripe's payout schedule (Pay → Balance, payouts and bank)."
        }
    }
}

/// Who to pay: the people you've booked or messaged.
struct PayPersonPicker: View {
    let people: [PayPerson]
    let pick: (PayPerson) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List { Group {
            if people.isEmpty {
                ContentUnavailableView("Nobody to pay yet", systemImage: "person.2",
                                       description: Text("You can pay anyone you've had a booking with or messaged on Artist Sphere."))
            }
            ForEach(people) { p in
                Button {
                    pick(p)
                } label: {
                    HStack(spacing: 12) {
                        Avatar(url: p.photoURL, name: p.name, size: 40)
                        VStack(alignment: .leading) {
                            Text(p.name).font(.ui(.headline)).foregroundStyle(.primary)
                            Text(p.role.label).font(.ui(.caption)).foregroundStyle(Color.textSecondary)
                        }
                    }
                }
            }
            }
            .listRowBackground(Color.surface).listRowSeparatorTint(Color.border)
        }
        .navigationTitle("Pay who?")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
    }
}

/// How much, and a note; then Stripe's payment sheet.
struct PayForm: View {
    let person: PayPerson
    var bookingId: String = ""
    @Environment(\.dismiss) private var dismiss
    @State private var dollars: Double
    @State private var note: String
    @State private var payable: Bool?
    /// Bank first: it's far cheaper for the payer.
    @State private var method: PayMethod = .bank
    @State private var working = false
    @State private var done = false
    @State private var error: String?

    init(person: PayPerson, amount: Double = 0, bookingId: String = "", note: String = "") {
        self.person = person
        self.bookingId = bookingId
        _dollars = State(initialValue: amount)
        _note = State(initialValue: note)
    }

    var body: some View {
        let cents = PayMath.cents(dollars)
        let q = PayMath.quote(cents, method: method)
        let problem = cents > 0 ? PayMath.problem(cents, method: method) : nil
        Form { Group {
            Section {
                LabeledContent("Amount") {
                    TextField("0", value: $dollars, format: .currency(code: "USD"))
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                }
                TextField("What's it for? (optional)", text: $note)
                    .onChange(of: note) { _, v in if v.count > Payment.noteLength { note = String(v.prefix(Payment.noteLength)) } }
            } header: {
                Text("Pay \(person.name)")
            } footer: {
                if let problem { Text(problem).foregroundStyle(.red) }
            }
            Section {
                ForEach(PayMethod.allCases, id: \.self) { m in
                    Button {
                        method = m
                    } label: {
                        HStack {
                            Image(systemName: m == .bank ? "building.columns" : "creditcard")
                                .frame(width: 26)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(m.label).foregroundStyle(.primary)
                                Text(m == .bank ? "Lowest fee · arrives in about 4 business days" : "Instant · higher fee")
                                    .font(.ui(.caption)).foregroundStyle(Color.textSecondary)
                            }
                            Spacer()
                            if cents >= PayMath.minCents {
                                Text("+" + PayMath.format(PayMath.quote(cents, method: m).fee))
                                    .font(.ui(.subheadline)).monospacedDigit().foregroundStyle(Color.textSecondary)
                            }
                            Image(systemName: method == m ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(method == m ? Color.brand : Color.textSecondary)
                        }
                    }
                    .accessibilityAddTraits(method == m ? .isSelected : [])
                }
            } header: {
                Text("Pay with")
            }
            if cents >= PayMath.minCents && problem == nil {
                Section {
                    LabeledContent("\(person.name) gets", value: PayMath.format(q.amount))
                    LabeledContent("Service fee", value: PayMath.format(q.fee))
                    LabeledContent("You pay", value: PayMath.format(q.total)).bold()
                } footer: {
                    Text(method == .bank
                         ? "You'll log in to your bank in Stripe's secure window. Artist Sphere never sees your bank details. The money leaves your account now and reaches \(person.name) in about 4 business days."
                         : PayMath.feeRule)
                }
            }
            if payable == false {
                Section {
                    Label("\(person.name) hasn't set up payouts yet. Ask them to open the Pay tab and tap Set up payouts.",
                          systemImage: "exclamationmark.triangle")
                        .font(.ui(.footnote))
                }
            }
            Section {
                Button {
                    Task { await send(cents) }
                } label: {
                    HStack {
                        Spacer()
                        if working { ProgressView() } else { Text(cents > 0 ? "Pay \(PayMath.format(q.total))" : "Pay").bold() }
                        Spacer()
                    }
                }
                .disabled(working || payable == false || cents < PayMath.minCents || problem != nil)
            }
            }
            .listRowBackground(Color.surface).listRowSeparatorTint(Color.border)
        }
        .navigationTitle("Pay")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        .task { payable = await Pay.canBePaid(person.uid) }
        .alert(method == .bank ? "Payment sent" : "Paid", isPresented: $done) {
            Button("Done") { dismiss() }
        } message: {
            Text(method == .bank
                 ? "\(PayMath.format(cents)) is on its way to \(person.name). Bank payments usually clear in about 4 business days; you'll both see it in Pay."
                 : "\(person.name) got \(PayMath.format(cents)).")
        }
        .alert("Couldn't pay", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private func send(_ cents: Int) async {
        working = true
        defer { working = false }
        do {
            done = try await Pay.pay(to: person.uid, cents: cents, note: note, bookingId: bookingId, method: method)
        } catch {
            self.error = error.localizedDescription
        }
    }
}
