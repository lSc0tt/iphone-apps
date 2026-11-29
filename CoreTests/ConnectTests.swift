import XCTest

final class ConnectTests: XCTestCase {
    private let now = Date()

    private func chat(_ a: String, _ b: String, lastFrom: String = "", lastAt: Date? = nil, read: [String: Date] = [:]) -> Chat {
        Chat(id: Chat.docId(a, b), members: Chat.members(a, b), names: [a: "A", b: "B"], photos: [:],
             roles: [a: .artist, b: .venue], lastText: lastFrom.isEmpty ? "" : "hi", lastFrom: lastFrom,
             lastAt: lastAt ?? now, read: read)
    }

    func testOneChatPerPairWhoeverStartsIt() {
        XCTAssertEqual(Chat.docId("b", "a"), "a_b")
        XCTAssertEqual(Chat.docId("a", "b"), "a_b")
        XCTAssertEqual(Chat.members("z", "m"), ["m", "z"])
        let c = chat("a", "b")
        XCTAssertEqual(c.other(of: "a"), "b")
        XCTAssertEqual(c.other(of: "b"), "a")
        XCTAssertEqual(c.otherName(of: "a"), "B")
        XCTAssertEqual(c.otherRole(of: "b"), .artist)
    }

    func testUnread() {
        let earlier = now.addingTimeInterval(-60)
        XCTAssertTrue(chat("a", "b", lastFrom: "b").isUnread(for: "a"))
        XCTAssertFalse(chat("a", "b", lastFrom: "b").isUnread(for: "b"), "My own message isn't unread")
        XCTAssertFalse(chat("a", "b", lastFrom: "b", lastAt: earlier, read: ["a": now]).isUnread(for: "a"))
        XCTAssertTrue(chat("a", "b", lastFrom: "b", lastAt: now, read: ["a": earlier]).isUnread(for: "a"))
        XCTAssertFalse(chat("a", "b").isUnread(for: "a"), "Nobody has written yet")
    }

    func testInboxHidesEmptyAndBlockedChatsAndCountsUnread() {
        let chats = [
            chat("me", "x", lastFrom: "x", lastAt: now.addingTimeInterval(-10)),
            chat("me", "y", lastFrom: "me", lastAt: now),
            chat("me", "z"),
            chat("me", "blocked", lastFrom: "blocked"),
        ]
        let shown = Inbox.visible(chats, me: "me", blocked: ["blocked"])
        XCTAssertEqual(shown.map { $0.other(of: "me") }, ["y", "x"])
        XCTAssertEqual(Inbox.unreadCount(chats, me: "me", blocked: ["blocked"]), 1)
    }

    func testActivityIDsMatchTheRules() {
        XCTAssertEqual(Activity.docId(.like, from: "u", to: "t", postId: "p"), "like_p_u")
        XCTAssertEqual(Activity.docId(.comment, from: "u", to: "t", postId: "p", ref: "c"), "comment_c")
        XCTAssertEqual(Activity.docId(.follow, from: "u", to: "t"), "follow_u_t")
        XCTAssertEqual(Activity.docId(.review, from: "u", to: "t", ref: "b"), "review_b_u")
        XCTAssertEqual(Activity.docId(.tag, from: "u", to: "t", postId: "p"), "tag_p_t")
    }

    func testActivitySummaries() {
        func a(_ kind: ActivityKind, text: String = "", stars: Int? = nil) -> Activity {
            Activity(to: "t", from: "f", fromRole: .venue, fromName: "Club", kind: kind, text: text, stars: stars)
        }
        XCTAssertEqual(a(.like).summary, "liked your post")
        XCTAssertEqual(a(.comment).summary, "commented on your post")
        XCTAssertEqual(a(.comment, text: "Fire set").summary, "commented: Fire set")
        XCTAssertEqual(a(.follow).summary, "started following you")
        XCTAssertEqual(a(.review, stars: 5).summary, "left you a 5-star review")
        XCTAssertEqual(a(.review, text: "Great night", stars: 4).summary, "left you a 4-star review: Great night")
        XCTAssertEqual(a(.review).summary, "left you a review")
        XCTAssertEqual(a(.tag).summary, "tagged you in a post")
        XCTAssertEqual(a(.tag, text: "Last night").summary, "tagged you in a post: Last night")
    }

    func testNewActivityCountSkipsSeenAndBlocked() {
        let seen = now.addingTimeInterval(-100)
        let list = [
            Activity(to: "me", from: "a", fromRole: .artist, fromName: "A", kind: .like, at: now),
            Activity(to: "me", from: "b", fromRole: .venue, fromName: "B", kind: .follow, at: now.addingTimeInterval(-200)),
            Activity(to: "me", from: "x", fromRole: .venue, fromName: "X", kind: .follow, at: now),
        ]
        XCTAssertEqual(ActivityFeed.newCount(list, seen: seen, blocked: ["x"]), 1)
        XCTAssertEqual(ActivityFeed.visible(list, blocked: ["x"]).map(\.from), ["a", "b"])
    }
}
