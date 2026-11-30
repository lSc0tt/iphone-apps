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

    func testRecipientGetsTheFullAmount() {
        XCTAssertEqual(PayMath.quote(30000), PayMath.Quote(amount: 30000, fee: 927, total: 30927))
        XCTAssertEqual(PayMath.quote(100), PayMath.Quote(amount: 100, fee: 34, total: 134))
        for amount in [100, 101, 999, 2500, 12345, 30000, 99999, PayMath.maxCents] {
            let q = PayMath.quote(amount)
            XCTAssertEqual(q.total, q.amount + q.fee)
            // Never short by more than the one cent Stripe's own rounding can cost.
            XCTAssertGreaterThanOrEqual(q.total - stripeFee(q.total), amount - 1, "amount \(amount)")
            // And not overcharging: one cent less wouldn't have covered it.
            XCTAssertLessThan(q.total - 1 - stripeFee(q.total - 1), amount + 1, "amount \(amount)")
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
    }

    func testPayoutStage() {
        XCTAssertEqual(PayoutAccount().stage, .none)
        XCTAssertEqual(PayoutAccount(accountId: "acct_1").stage, .unfinished)
        XCTAssertEqual(PayoutAccount(accountId: "acct_1", ready: true, detailsSubmitted: true).stage, .ready)
    }
}
