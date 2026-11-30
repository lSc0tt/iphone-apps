import Foundation

// Direct messages and the activity list (likes, comments, follows, reviews). Plain Foundation so
// the tests can run it on macOS; the Firebase code is in GigBook/Market/ConnectBackend.swift.
//
// Firestore layout (firebase/firestore.rules enforces the same limits):
//   chats/{uidA}_{uidB}           Chat      the two members only; IDs sorted so each pair has one chat
//   chats/{id}/messages/{id}      Message   (same shape as booking messages)
//   activity/{id}                 Activity  read by `to`; written by `from` right after the like etc.

/// A one-to-one conversation between any two people on Artist Sphere.
struct Chat: Codable, Equatable, Identifiable {
    var id: String = ""
    /// The two user IDs, sorted.
    var members: [String] = []
    var names: [String: String] = [:]
    var photos: [String: String] = [:]
    var roles: [String: Role] = [:]
    var lastText: String = ""
    var lastFrom: String = ""
    var lastAt: Date = Date()
    /// When each member last opened the chat.
    var read: [String: Date] = [:]

    static let previewLength = 200

    /// One chat per pair, whoever starts it.
    static func docId(_ a: String, _ b: String) -> String { members(a, b).joined(separator: "_") }
    static func members(_ a: String, _ b: String) -> [String] { [a, b].sorted() }

    func other(of me: String) -> String { members.first { $0 != me } ?? "" }
    func otherName(of me: String) -> String { names[other(of: me)] ?? "" }
    func otherPhoto(of me: String) -> String { photos[other(of: me)] ?? "" }
    func otherRole(of me: String) -> Role { roles[other(of: me)] ?? .artist }

    /// The other person wrote last, after I last looked.
    func isUnread(for me: String) -> Bool {
        !lastFrom.isEmpty && lastFrom != me && (read[me] ?? .distantPast) < lastAt
    }

    /// Opened, but nobody has written yet.
    var isEmpty: Bool { lastFrom.isEmpty }
}

enum Inbox {
    /// Chats to list: someone has written, not with someone blocked, newest first.
    static func visible(_ chats: [Chat], me: String, blocked: Set<String>) -> [Chat] {
        chats.filter { !$0.isEmpty && !blocked.contains($0.other(of: me)) }.sorted { $0.lastAt > $1.lastAt }
    }

    static func unreadCount(_ chats: [Chat], me: String, blocked: Set<String>) -> Int {
        visible(chats, me: me, blocked: blocked).filter { $0.isUnread(for: me) }.count
    }
}

enum ActivityKind: String, Codable, CaseIterable {
    case like, comment, follow, review, tag
}

/// Something someone did for you: liked or commented on your post, followed you, reviewed you,
/// tagged you in a post.
struct Activity: Codable, Equatable, Identifiable {
    var id: String = ""
    var to: String
    var from: String
    var fromRole: Role
    var fromName: String
    var fromPhotoURL: String = ""
    var kind: ActivityKind
    /// The post liked, commented on or tagged in; empty for follows and reviews.
    var postId: String = ""
    /// The comment's ID, or the booking's for a review.
    var ref: String = ""
    /// The start of the comment or review.
    var text: String = ""
    var stars: Int?
    var at: Date = Date()

    static let maxText = 140

    /// Fixed IDs, so liking twice makes one entry and unliking can remove it. The database rules
    /// check the same IDs.
    static func docId(_ kind: ActivityKind, from: String, to: String, postId: String = "", ref: String = "") -> String {
        switch kind {
        case .like: return "like_\(postId)_\(from)"
        case .comment: return "comment_\(ref)"
        case .follow: return "follow_\(from)_\(to)"
        case .review: return "review_\(ref)_\(from)"
        case .tag: return "tag_\(postId)_\(to)"
        }
    }

    /// What they did, after their name: "liked your post".
    var summary: String {
        switch kind {
        case .like: return "liked your post"
        case .comment: return text.isEmpty ? "commented on your post" : "commented: \(text)"
        case .follow: return "started following you"
        case .review:
            let what = stars.map { "a \($0)-star review" } ?? "a review"
            return "left you \(what)" + (text.isEmpty ? "" : ": \(text)")
        case .tag: return text.isEmpty ? "tagged you in a post" : "tagged you in a post: \(text)"
        }
    }

    var icon: String {
        switch kind {
        case .like: return "heart.fill"
        case .comment: return "bubble.right.fill"
        case .follow: return "person.badge.plus"
        case .review: return "star.fill"
        case .tag: return "person.crop.square.fill"
        }
    }
}

enum ActivityFeed {
    /// Leaves out blocked people, newest first.
    static func visible(_ list: [Activity], blocked: Set<String>) -> [Activity] {
        list.filter { !blocked.contains($0.from) }.sorted { $0.at > $1.at }
    }

    /// How many arrived since the list was last opened.
    static func newCount(_ list: [Activity], seen: Date, blocked: Set<String>) -> Int {
        visible(list, blocked: blocked).filter { $0.at > seen }.count
    }
}
