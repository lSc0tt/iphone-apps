import XCTest

final class PaymentsTests: XCTestCase {
    private let now = Date()

    private func payment(_ from: String, _ to: String, _ amount: Int, _ status: PaymentStatus = .succeeded,
                         booking: String = "", at: Date? = nil) -> Payment {
        Payment(id: UUID().uuidString, from: from, to: to, fromName: from.uppercased(), toName: to.uppercased(),
                fromRole: .venue, toRole: .artist, participants: [from, to], amount: amount,
                fee: PayMath.quote(amount).fee, total: PayMath.quote(amount).total,
                bookingId: booking, status: status, createdAt: at ?? now, updatedAt: at ?? now)
    }

    /// After Stripe takes 2.9% + 30¢ (rounded to the cent) of the total, the recipient's amount is left.
    private func stripeFee(_ total: Int) -> Int { Int((Double(total) * 0.029).rounded()) + 30 }

    func testRecipientGetsTheFullAmountAndArtistSphereKeepsItsCut() {
        // Same cases as firebase/functions/test/quote.test.js.
        XCTAssertEqual(PayMath.quote(20000), PayMath.Quote(amount: 20000, platform: 580, fee: 1226, total: 21226))
        XCTAssertEqual(PayMath.quote(100), PayMath.Quote(amount: 100, platform: 3, fee: 37, total: 137))
        for amount in [100, 101, 999, 2500, 12345, 30000, 99999, PayMath.maxCents] {
            let q = PayMath.quote(amount)
            XCTAssertEqual(q.total, q.amount + q.fee)
            XCTAssertEqual(q.platform, min(7500, Int((Double(amount) * 0.029).rounded())), "amount \(amount)")
            // Artist Sphere keeps its cut after Stripe's fee, give or take Stripe's rounding.
            XCTAssertGreaterThanOrEqual(q.fee - stripeFee(q.total), q.platform - 1, "amount \(amount)")
            // And not overcharging: one cent less wouldn't have covered it.
            XCTAssertLessThan(q.total - 1 - stripeFee(q.total - 1), amount + q.platform + 1, "amount \(amount)")
        }
    }

    func testPayCutStopsAt75Dollars() {
        XCTAssertEqual(PayMath.quote(PayMath.maxCents), PayMath.Quote(amount: 1_000_000, platform: 7500, fee: 37622, total: 1_037_622))
        XCTAssertEqual(PayMath.quote(500_000).platform, 7500)
        // Even the biggest payment covers Stripe's payout fee (0.25% + 25¢) and the $2 monthly account fee.
        XCTAssertGreaterThan(PayMath.quote(PayMath.maxCents).platform, PayMath.maxCents / 400 + 25 + 200)
    }

    func testBankPaymentsCostFarLess() {
        // Same cases as firebase/functions/test/quote.test.js.
        XCTAssertEqual(PayMath.bankQuote(20000), PayMath.Quote(amount: 20000, platform: 580, fee: 746, total: 20746))
        XCTAssertEqual(PayMath.bankQuote(1_000_000), PayMath.Quote(amount: 1_000_000, platform: 7500, fee: 8000, total: 1_008_000))
        XCTAssertEqual(PayMath.bankQuote(5_000_000), PayMath.Quote(amount: 5_000_000, platform: 25000, fee: 25500, total: 5_025_500))
        let achFee = { (total: Int) in Swift.min(Int((Double(total) * 0.008).rounded()), 500) }
        for amount in [100, 999, 5000, 20000, 61000, 62500, 100_000, 1_500_000, 5_000_000] {
            let q = PayMath.bankQuote(amount)
            XCTAssertEqual(q.total, q.amount + q.fee)
            XCTAssertGreaterThanOrEqual(q.fee - achFee(q.total), q.platform - 1, "amount \(amount)")
            XCTAssertLessThanOrEqual(q.total, PayMath.quote(amount).total, "amount \(amount)")
        }
        XCTAssertGreaterThan(PayMath.bankQuote(PayMath.bankMaxCents).platform, PayMath.bankMaxCents / 400 + 25 + 200)
    }

    func testCardsStopAt10KButBanksGoTo50K() {
        XCTAssertNil(PayMath.problem(1_000_000, method: .card))
        XCTAssertTrue(PayMath.problem(2_000_000, method: .card)?.contains("bank account") == true)
        XCTAssertNil(PayMath.problem(2_000_000, method: .bank))
        XCTAssertNil(PayMath.problem(5_000_000, method: .bank))
        XCTAssertNotNil(PayMath.problem(5_000_001, method: .bank))
    }

    func testRecipientsSeeBankPaymentsOnTheirWay() {
        var p = payment("v", "a", 20000, .processing)
        p.method = .bank
        XCTAssertEqual(PaymentList.visible([p], me: "a", blocked: [], now: now).count, 1)
        p.status = .failed
        XCTAssertEqual(PaymentList.visible([p], me: "a", blocked: [], now: now).count, 1, "they saw it coming, so they see it fail")
        XCTAssertEqual(PaymentList.paidCents([p], booking: "", to: "a"), 0)
        var card = payment("v", "a", 20000, .failed)
        card.method = .card
        XCTAssertEqual(PaymentList.visible([card], me: "a", blocked: [], now: now), [])
    }

    func testTicketFeeIsFivePercentPlus99CentsATicket() {
        // Same cases as firebase/functions/test/quote.test.js.
        XCTAssertEqual(PayMath.ticketQuote(2000, count: 1), PayMath.Quote(amount: 2000, platform: 199, fee: 296, total: 2296))
        XCTAssertEqual(PayMath.ticketQuote(4000, count: 2), PayMath.Quote(amount: 4000, platform: 398, fee: 561, total: 4561))
        for (subtotal, count) in [(100, 1), (1500, 4), (100_000, 10), (5000, 1)] {
            let q = PayMath.ticketQuote(subtotal, count: count)
            XCTAssertEqual(q.platform, Int((Double(subtotal) * 0.05).rounded()) + 99 * count)
            XCTAssertGreaterThanOrEqual(q.fee - stripeFee(q.total), q.platform - 1, "\(subtotal)/\(count)")
        }
    }

    func testCentsAndLimits() {
        XCTAssertEqual(PayMath.cents(300), 30000)
        XCTAssertEqual(PayMath.cents(19.99), 1999)
        XCTAssertEqual(PayMath.cents(.nan), 0)
        XCTAssertNotNil(PayMath.problem(99))
        XCTAssertNil(PayMath.problem(100))
        XCTAssertNil(PayMath.problem(PayMath.maxCents))
        XCTAssertNotNil(PayMath.problem(PayMath.maxCents + 1))
    }

    func testRecipientsOnlySeeMoneyThatMoved() {
        let list = [
            payment("v", "a", 100, .pending),
            payment("v", "a", 200, .failed),
            payment("v", "a", 300, .canceled),
            payment("v", "a", 400, .succeeded),
            payment("v", "a", 500, .refunded),
        ]
        XCTAssertEqual(PaymentList.visible(list, me: "a", blocked: [], now: now).map(\.amount).sorted(), [400, 500])
        XCTAssertEqual(PaymentList.visible(list, me: "v", blocked: [], now: now).map(\.amount).sorted(), [100, 200, 400, 500])
        XCTAssertEqual(PaymentList.visible(list, me: "someone else", blocked: [], now: now), [])
        XCTAssertEqual(PaymentList.visible(list, me: "a", blocked: ["v"], now: now), [])
    }

    func testUnfinishedPaymentsGoAwayAfterAnHour() {
        let old = payment("v", "a", 100, .pending, at: now.addingTimeInterval(-2 * 3600))
        XCTAssertEqual(PaymentList.visible([old], me: "v", blocked: [], now: now), [])
    }

    func testBookingPaidAndYearTotals() {
        let lastYear = Calendar.current.date(byAdding: .year, value: -1, to: now)!
        let list = [
            payment("v", "a", 10000, booking: "b1"),
            payment("v", "a", 20000, booking: "b1"),
            payment("v", "a", 5000, .failed, booking: "b1"),
            payment("a", "v", 1500, booking: "b1"),
            payment("v", "a", 7000, booking: "b2", at: lastYear),
        ]
        XCTAssertEqual(PaymentList.paidCents(list, booking: "b1", to: "a"), 30000)
        XCTAssertEqual(PaymentList.paidCents(list, booking: "", to: "a"), 0)
        let year = Calendar.current.component(.year, from: now)
        let t = PaymentList.totals(list, me: "a", year: year)
        XCTAssertEqual(t.received, 30000)
        XCTAssertEqual(t.sent, 1500)
    }

    func testPeopleToPayComeFromBookingsAndChats() {
        let b = Booking(id: "b1", venueId: "me", artistId: "dj", venueName: "Me", artistName: "DJ Kay",
                        date: now, lastBy: "me", updatedAt: now.addingTimeInterval(-100))
        let c1 = Chat(id: Chat.docId("me", "dj"), members: Chat.members("me", "dj"), names: ["me": "Me", "dj": "DJ Kay"],
                      photos: ["dj": "https://photo"], roles: ["me": .venue, "dj": .artist], lastText: "hi", lastFrom: "dj", lastAt: now)
        let c2 = Chat(id: Chat.docId("me", "band"), members: Chat.members("me", "band"), names: ["me": "Me", "band": "The Band"],
                      roles: ["me": .venue, "band": .artist], lastText: "yo", lastFrom: "band", lastAt: now.addingTimeInterval(-50))
        let empty = Chat(id: Chat.docId("me", "ghost"), members: Chat.members("me", "ghost"), names: ["ghost": "Ghost"])
        let blocked = Chat(id: Chat.docId("me", "bad"), members: Chat.members("me", "bad"), names: ["bad": "Bad"],
                           lastText: "x", lastFrom: "bad", lastAt: now)
        let people = PayPeople.from(bookings: [b], chats: [c1, c2, empty, blocked], me: "me", myRole: .venue, blocked: ["bad"])
        XCTAssertEqual(people.map(\.uid), ["dj", "band"], "One entry each, most recent first, no empty or blocked chats")
        XCTAssertEqual(people.first?.photoURL, "https://photo")
        XCTAssertEqual(people.first?.role, .artist)

        // Only venues pay, and only artists: an artist (or fan) has nobody to pay, and a venue
        // doesn't get other venues it chatted with.
        let otherVenue = Chat(id: Chat.docId("me", "club"), members: Chat.members("me", "club"), names: ["club": "The Club"],
                              roles: ["me": .venue, "club": .venue], lastText: "hey", lastFrom: "club", lastAt: now)
        XCTAssertFalse(PayPeople.from(bookings: [b], chats: [otherVenue], me: "me", myRole: .venue, blocked: []).contains { $0.uid == "club" })
        XCTAssertEqual(PayPeople.from(bookings: [b], chats: [c1], me: "dj", myRole: .artist, blocked: []), [])
        XCTAssertEqual(PayPeople.from(bookings: [], chats: [], me: "f", myRole: .fan, blocked: []), [])
        XCTAssertTrue(PayRules.canPay(.venue))
        XCTAssertFalse(PayRules.canPay(.artist))
        XCTAssertFalse(PayRules.canPay(.fan))
    }

    func testPayoutStage() {
        XCTAssertEqual(PayoutAccount().stage, .none)
        XCTAssertEqual(PayoutAccount(accountId: "acct_1").stage, .unfinished)
        XCTAssertEqual(PayoutAccount(accountId: "acct_1", ready: true, detailsSubmitted: true).stage, .ready)
    }
}
