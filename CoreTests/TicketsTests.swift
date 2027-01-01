import XCTest

/// The app side of tickets. firebase/functions/test/tickets.test.js checks the server's copy of
/// the same rules.
final class TicketsTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_796_644_800) // Dec 2026

    private func event(sold: [String: Int] = [:], held: [String: Int] = [:]) -> EventListing {
        var e = EventListing()
        e.id = "ev1"
        e.title = "Friday Night Live"
        e.startsAt = now.addingTimeInterval(10 * 86400)
        e.place = PostPlace(name: "Flash", address: "645 Florida Ave NW", city: "Washington", latitude: 38.9, longitude: -77.02)
        e.tiers = [
            TicketTier(id: "ga", name: "General admission", price: 2000, capacity: 100),
            TicketTier(id: "vip", name: "VIP", price: 5000, capacity: 10),
        ]
        e.sold = sold
        e.held = held
        return e
    }

    // MARK: Buying in the app

    func testTheCartPricesLikeTheServer() {
        let e = event()
        var cart = TicketCart()
        XCTAssertNil(cart.quote(e))
        cart.set(e.tiers[0], 2, in: e)
        cart.set(e.tiers[1], 1, in: e)
        XCTAssertEqual(cart.count, 3)
        XCTAssertEqual(cart.subtotal(e), 9000)
        XCTAssertEqual(cart.quote(e), PayMath.ticketQuote(9000, count: 3))
        XCTAssertEqual(cart.items.map { $0["tierId"] as? String }, ["ga", "vip"])
        XCTAssertEqual(cart.items.map { $0["qty"] as? Int }, [2, 1])
    }

    func testTheCartKeepsToWhatsLeftAndTheOrderLimit() {
        let e = event(sold: ["vip": 8], held: ["vip": 1])
        var cart = TicketCart()
        cart.set(e.tiers[1], 5, in: e)
        XCTAssertEqual(cart.count(e.tiers[1]), 1, "only one VIP is left")
        cart.set(e.tiers[0], 50, in: e)
        XCTAssertEqual(cart.count, TicketRules.maxPerOrder)
        cart.set(e.tiers[0], 0, in: e)
        XCTAssertNil(cart.qty["ga"])
    }

    func testTheCartShrinksWhenOthersBuyFirst() {
        var cart = TicketCart(qty: ["ga": 3, "vip": 2, "gone": 1])
        cart.fit(event(sold: ["vip": 10]))
        XCTAssertEqual(cart.qty, ["ga": 3])
    }

    func testBoughtOrdersReadTheServersReply() {
        let reply: [String: Any] = [
            "id": "abc", "status": "paid", "name": "Sam", "count": 2, "subtotal": 4000, "fee": 592, "total": 4592,
            "lines": [["tierId": "ga", "name": "General admission", "qty": 2, "price": 2000]],
            "event": ["id": "ev1", "hostId": "h1", "title": "Friday Night Live", "startsAt": "2026-12-17T01:00:00.000Z",
                      "status": "onSale", "place": ["name": "Flash", "address": "645 Florida Ave NW"]],
            "tickets": [["id": String(repeating: "a", count: 32), "tierName": "General admission", "n": 1, "of": 2,
                         "status": "valid", "qr": "ASTIX1:ev1:" + String(repeating: "a", count: 32)]],
        ]
        let o = BoughtOrder(reply)
        XCTAssertEqual(o?.status, .paid)
        XCTAssertEqual(o?.summary, "2 × General admission")
        XCTAssertEqual(o?.event?.startsAt, Date(timeIntervalSince1970: 1_797_469_200))
        XCTAssertEqual(o?.tickets.first?.short, "AAAAAAAA")
        XCTAssertNotNil(o.flatMap { TicketCode.parse($0.tickets[0].qr) }, "the app's QR code is one the door scanner reads")
        XCTAssertEqual(o?.isUpcoming(now: now), true)
        XCTAssertEqual(o?.isUpcoming(now: now.addingTimeInterval(30 * 86400)), false)
    }

    func testAGoodEventHasNoProblems() {
        XCTAssertEqual(event().problems(now: now), [])
    }

    func testProblemsMatchTheServer() {
        var e = event()
        e.title = "  "
        e.place = PostPlace()
        e.tiers = [TicketTier(id: "a", name: "", price: 99, capacity: 0)]
        let p = e.problems(now: now)
        XCTAssertTrue(p.contains("Give the event a name."))
        XCTAssertTrue(p.contains("Pick where it is on Apple Maps."))
        XCTAssertTrue(p.contains { $0.contains("needs a name") })
        XCTAssertTrue(p.contains { $0.contains("$1.00") })
        XCTAssertTrue(p.contains { $0.contains("how many") })

        var none = event()
        none.tiers = []
        XCTAssertTrue(none.problems(now: now).contains("Add at least one kind of ticket."))
    }

    func testNewEventsCantBeInThePastButSavedOnesCanKeepTheirDate() {
        var e = event()
        e.startsAt = now.addingTimeInterval(-3600)
        XCTAssertFalse(e.problems(now: now).contains("The event has to be in the future."))
        e.id = ""
        XCTAssertTrue(e.problems(now: now).contains("The event has to be in the future."))
        e.startsAt = now.addingTimeInterval(800 * 86400)
        XCTAssertTrue(e.problems(now: now).contains("Events can be up to two years ahead."))
    }

    func testSoldTiersKeepTheirTickets() {
        var e = event(sold: ["vip": 6], held: ["vip": 2])
        XCTAssertFalse(e.canRemove(e.tiers[1]))
        XCTAssertTrue(e.canRemove(e.tiers[0]))
        e.tiers[1].capacity = 7
        XCTAssertTrue(e.problems(now: now).contains { $0.contains("8 have already gone") })
        e.tiers[1].capacity = 8
        XCTAssertEqual(e.problems(now: now), [])
    }

    func testCounts() {
        let e = event(sold: ["ga": 90, "vip": 10], held: ["ga": 7])
        XCTAssertEqual(e.left(e.tiers[0]), 3)
        XCTAssertEqual(e.left(e.tiers[1]), 0)
        XCTAssertEqual(e.ticketsSold, 100)
        XCTAssertEqual(e.capacity, 110)
        XCTAssertTrue(e.canBuy(now: now))
        XCTAssertFalse(event(sold: ["ga": 100, "vip": 10]).canBuy(now: now))
        XCTAssertFalse(e.canBuy(now: e.startsAt.addingTimeInterval(60)))
        var paused = e
        paused.status = .paused
        XCTAssertFalse(paused.canBuy(now: now))
    }

    func testPriceLabelAndLink() {
        // Shown with every fee included: $20 + 5% + 99¢ + Stripe's fee.
        XCTAssertEqual(event().priceLabel, "From $22.96 incl. fees")
        var one = event()
        one.tiers = [one.tiers[1]]
        XCTAssertEqual(one.priceLabel, "$55.40 incl. fees")
        XCTAssertEqual(event().webURL?.absoluteString, "https://artistsphere.app/e/ev1")
        XCTAssertNil(EventListing().webURL)
    }

    func testPayloadIsWhatTheServerReads() {
        let d = event().payload
        XCTAssertEqual(d["id"] as? String, "ev1")
        XCTAssertEqual(d["status"] as? String, "onSale")
        XCTAssertEqual(d["startsAt"] as? Int, Int(event().startsAt.timeIntervalSince1970 * 1000))
        let tiers = d["tiers"] as? [[String: Any]]
        XCTAssertEqual(tiers?.first?["price"] as? Int, 2000)
        XCTAssertNil(EventListing().payload["id"], "New events let the server pick the ID")
    }

    func testTierIdsAreWhatTheServerAllows() {
        let id = TicketTier.newId()
        XCTAssertLessThanOrEqual(id.count, 40)
        XCTAssertTrue(id.allSatisfy { $0.isLetter || $0.isNumber })
        XCTAssertNotEqual(id, TicketTier.newId())
    }

    func testQRCodes() {
        let code = "0123456789abcdef0123456789abcdef"
        let text = TicketCode.make(eventId: "ev1", code: code)
        XCTAssertEqual(text, "ASTIX1:ev1:\(code)")
        XCTAssertEqual(TicketCode.parse(text)?.eventId, "ev1")
        XCTAssertEqual(TicketCode.parse(text)?.code, code)
        XCTAssertNil(TicketCode.parse("https://example.com"))
        XCTAssertNil(TicketCode.parse("ASTIX1:ev1:short"))
        XCTAssertNil(TicketCode.parse("ASTIX1:ev/1:\(code)"))
        XCTAssertNil(TicketCode.parse("ASTIX1:ev1:\(code.uppercased())"))
        XCTAssertNil(TicketCode.parse("ASTIX2:ev1:\(code)"))
    }

    func testScanReplies() {
        XCTAssertEqual(ScanResult(reply: ["result": "ok", "tierName": "VIP", "holderName": "Jo", "n": 2, "of": 3]),
                       .admit(tier: "VIP", name: "Jo", n: 2, of: 3))
        XCTAssertEqual(ScanResult(reply: ["result": "ok", "tierName": "VIP", "holderName": "Jo", "n": 2, "of": 3]).detail, "VIP · Jo (2 of 3)")
        XCTAssertEqual(ScanResult(reply: ["result": "void", "tierName": "GA", "holderName": ""]), .void(tier: "GA", name: ""))
        if case .alreadyUsed(let at, _, _) = ScanResult(reply: ["result": "used", "usedAt": 1_796_644_800_000]) {
            XCTAssertEqual(at, now)
        } else {
            XCTFail("Expected alreadyUsed")
        }
        XCTAssertEqual(ScanResult(reply: [:]), .unknown)
        XCTAssertTrue(ScanResult.admit(tier: "", name: "", n: 1, of: 1).isGood)
        XCTAssertFalse(ScanResult.unknown.isGood)
    }

    func testSalesAndGuestList() {
        let orders = [
            TicketOrder(id: "1", name: "zoe", lines: [OrderLine(tierId: "ga", name: "GA", price: 2000, qty: 2)], count: 2, subtotal: 4000, status: .paid),
            TicketOrder(id: "2", name: "Al", lines: [OrderLine(tierId: "vip", name: "VIP", price: 5000, qty: 1)], count: 1, subtotal: 5000, status: .paid),
            TicketOrder(id: "3", name: "Bo", count: 4, subtotal: 8000, status: .pending),
            TicketOrder(id: "4", name: "Cy", count: 1, subtotal: 2000, status: .refunded),
        ]
        let s = TicketMath.sales(orders)
        XCTAssertEqual(s.tickets, 3)
        XCTAssertEqual(s.cents, 9000)
        XCTAssertEqual(TicketMath.guests(orders).map(\.name), ["Al", "zoe"])
        XCTAssertEqual(orders[0].summary, "2 × GA")

        let tickets = [
            Ticket(id: "a", orderId: "1", status: .used),
            Ticket(id: "b", orderId: "1", status: .valid),
            Ticket(id: "c", orderId: "2", status: .used),
            Ticket(id: "d", orderId: "4", status: .void),
        ]
        XCTAssertEqual(TicketMath.checkedIn(tickets), 2)
        XCTAssertEqual(TicketMath.scanned(orders[0], tickets: tickets), 1)
    }

    func testProfilesShowUpcomingEventsSoonestFirst() {
        var later = event()
        later.id = "later"
        later.startsAt = now.addingTimeInterval(20 * 86400)
        var past = event()
        past.id = "past"
        past.startsAt = now.addingTimeInterval(-86400)
        var cancelled = event()
        cancelled.id = "cancelled"
        cancelled.status = .cancelled
        let soon = event()
        XCTAssertEqual(TicketMath.upcoming([later, past, cancelled, soon], now: now).map(\.id), ["ev1", "later"])
    }

    func testProfilesHaveAnEventsTab() {
        XCTAssertEqual(ProfileTab.shown(hasServices: false), [.about, .posts, .events, .reviews, .tagged])
        XCTAssertEqual(ProfileTab.shown(hasServices: true), [.about, .posts, .events, .reviews, .tagged])
        XCTAssertEqual(ProfileTab.shown(hasServices: false, isMine: true), [.about, .posts, .events, .reviews, .tagged, .saved])
    }
}
