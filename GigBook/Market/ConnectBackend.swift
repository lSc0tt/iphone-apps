import FirebaseFirestore
import Foundation

/// Reads and writes for direct messages and the activity list. The layout is described in
/// GigBook/Logic/Connect.swift; firebase/firestore.rules checks every write.
enum Connect {
    private static var db: Firestore { Backend.db }
    private static var chatsRef: CollectionReference { db.collection("chats") }
    private static var activityRef: CollectionReference { db.collection("activity") }

    private static func decode<T: Decodable>(_ doc: DocumentSnapshot, as type: T.Type) -> T? {
        try? doc.data(as: T.self, with: .estimate)
    }

    // MARK: Chats

    /// The chat between me and `other`, started if there isn't one yet.
    static func open(with other: Identity, me: Identity) async throws -> Chat {
        guard other.uid != me.uid else { throw MarketError(message: "That's you.") }
        let id = Chat.docId(me.uid, other.uid)
        let ref = chatsRef.document(id)
        let snap = try await ref.getDocument()
        if snap.exists, let chat = decode(snap, as: Chat.self) { return chat }
        let members = Chat.members(me.uid, other.uid)
        try await ref.setData([
            "id": id,
            "members": members,
            "names": [me.uid: me.name, other.uid: String(other.name.prefix(80))],
            "photos": [me.uid: me.photoURL, other.uid: String(other.photoURL.prefix(300))],
            "roles": [me.uid: me.role.rawValue, other.uid: other.role.rawValue],
            "lastText": "",
            "lastFrom": "",
            "lastAt": FieldValue.serverTimestamp(),
            "read": [String: Any](),
        ])
        return Chat(id: id, members: members,
                    names: [me.uid: me.name, other.uid: other.name],
                    photos: [me.uid: me.photoURL, other.uid: other.photoURL],
                    roles: [me.uid: me.role, other.uid: other.role])
    }

    /// Live list of my chats, most recent first.
    static func listenChats(uid: String, onChange: @escaping @MainActor ([Chat]) -> Void) -> ListenerRegistration {
        chatsRef.whereField("members", arrayContains: uid)
            .order(by: "lastAt", descending: true)
            .limit(to: 100)
            .addSnapshotListener { snap, _ in
                let list = snap?.documents.compactMap { decode($0, as: Chat.self) } ?? []
                Task { @MainActor in onChange(list) }
            }
    }

    static func listenMessages(chat: String, onChange: @escaping @MainActor ([Message]) -> Void) -> ListenerRegistration {
        chatsRef.document(chat).collection("messages")
            .order(by: "at")
            .limit(toLast: 300)
            .addSnapshotListener { snap, _ in
                let list = snap?.documents.compactMap { decode($0, as: Message.self) } ?? []
                Task { @MainActor in onChange(list) }
            }
    }

    /// The message and the chat's preview change together.
    static func send(_ text: String, chat: String, from uid: String) async throws {
        let body = String(text.trimmed.prefix(Message.maxLength))
        guard !body.isEmpty else { return }
        let c = chatsRef.document(chat)
        let ref = c.collection("messages").document()
        let batch = db.batch()
        batch.setData(["id": ref.documentID, "from": uid, "text": body, "at": FieldValue.serverTimestamp()], forDocument: ref)
        batch.updateData([
            "lastText": String(body.prefix(Chat.previewLength)),
            "lastFrom": uid,
            "lastAt": FieldValue.serverTimestamp(),
            "read.\(uid)": FieldValue.serverTimestamp(),
        ], forDocument: c)
        try await batch.commit()
    }

    static func markRead(chat: String, uid: String) async {
        try? await chatsRef.document(chat).updateData(["read.\(uid)": FieldValue.serverTimestamp()])
    }

    // MARK: Fans' cards

    /// A fan's public card (fans/{uid}): the name and photo artists and venues see in messages.
    /// Fans have no profile page, so this is all of them anyone sees.
    static func fanCard(_ uid: String) async throws -> Identity? {
        let snap = try await db.collection("fans").document(uid).getDocument()
        guard let d = snap.data(), let name = d["name"] as? String, !name.trimmed.isEmpty else { return nil }
        return Identity(uid: uid, role: .fan, name: name, photoURL: d["photoURL"] as? String ?? "")
    }

    static func saveFanCard(uid: String, name: String, photoURL: String) async throws {
        try await db.collection("fans").document(uid).setData([
            "id": uid,
            "name": String(name.trimmed.prefix(60)),
            "photoURL": String(photoURL.prefix(300)),
            "updatedAt": FieldValue.serverTimestamp(),
        ])
    }

    // MARK: Activity

    /// Tells `to` about a like, comment, follow or review. Best effort: the like etc. has already
    /// been saved, and a missed notice shouldn't undo it. Fans' likes don't send one (activity is
    /// between artists and venues, whose profiles people can open).
    static func notify(_ kind: ActivityKind, to: String, from me: Identity?, postId: String = "", ref: String = "",
                       text: String = "", stars: Int? = nil) async {
        guard let me, me.role.hasProfile, !to.isEmpty, to != me.uid else { return }
        let id = Activity.docId(kind, from: me.uid, to: to, postId: postId, ref: ref)
        var data: [String: Any] = [
            "id": id,
            "to": to,
            "from": me.uid,
            "fromRole": me.role.rawValue,
            "fromName": me.name,
            "fromPhotoURL": me.photoURL,
            "kind": kind.rawValue,
            "postId": postId,
            "ref": ref,
            "text": text.clipped(Activity.maxText),
            "at": FieldValue.serverTimestamp(),
        ]
        if let stars { data["stars"] = stars }
        try? await activityRef.document(id).setData(data)
    }

    /// Takes back a notice, e.g. after an unlike or unfollow.
    static func unnotify(_ id: String) async {
        try? await activityRef.document(id).delete()
    }

    static func listenActivity(uid: String, onChange: @escaping @MainActor ([Activity]) -> Void) -> ListenerRegistration {
        activityRef.whereField("to", isEqualTo: uid)
            .order(by: "at", descending: true)
            .limit(to: 100)
            .addSnapshotListener { snap, _ in
                let list = snap?.documents.compactMap { decode($0, as: Activity.self) } ?? []
                Task { @MainActor in onChange(list) }
            }
    }

    // MARK: Deleting an account

    /// Removes my chats (and what I wrote in them) and activity to or from me. Best effort.
    static func deleteEverything(of uid: String) async {
        if let snap = try? await chatsRef.whereField("members", arrayContains: uid).getDocuments() {
            for chat in snap.documents {
                if let mine = try? await chat.reference.collection("messages").whereField("from", isEqualTo: uid).getDocuments() {
                    for m in mine.documents { try? await m.reference.delete() }
                }
                try? await chat.reference.delete()
            }
        }
        for field in ["to", "from"] {
            if let snap = try? await activityRef.whereField(field, isEqualTo: uid).getDocuments() {
                for d in snap.documents { try? await d.reference.delete() }
            }
        }
    }
}

/// The signed-in user's chats and activity, kept live for the badges on Home.
@MainActor
final class ConnectModel: ObservableObject {
    @Published private(set) var chats: [Chat] = []
    @Published private(set) var activity: [Activity] = []
    /// When the activity list was last opened.
    @Published private(set) var seen: Date = .distantPast
    private var chatListener: ListenerRegistration?
    private var activityListener: ListenerRegistration?
    private var uid = ""

    private var seenKey: String { "activitySeen.\(uid)" }

    func start(uid: String) {
        guard self.uid != uid else { return }
        stop()
        self.uid = uid
        seen = UserDefaults.standard.object(forKey: seenKey) as? Date ?? .distantPast
        // Published only when something changed (Home and Pay redraw on each publish).
        chatListener = Connect.listenChats(uid: uid) { [weak self] list in
            guard let self, chats != list else { return }
            chats = list
        }
        activityListener = Connect.listenActivity(uid: uid) { [weak self] list in
            guard let self, activity != list else { return }
            activity = list
        }
    }

    func stop() {
        chatListener?.remove()
        activityListener?.remove()
        chatListener = nil
        activityListener = nil
        uid = ""
        chats = []
        activity = []
        seen = .distantPast
    }

    func unreadChats(blocked: Set<String>) -> Int { Inbox.unreadCount(chats, me: uid, blocked: blocked) }
    func newActivity(blocked: Set<String>) -> Int { ActivityFeed.newCount(activity, seen: seen, blocked: blocked) }

    func markActivitySeen() {
        seen = Date()
        UserDefaults.standard.set(seen, forKey: seenKey)
    }

    /// The latest copy of a chat, for the open conversation.
    func chat(_ id: String) -> Chat? { chats.first { $0.id == id } }
}
