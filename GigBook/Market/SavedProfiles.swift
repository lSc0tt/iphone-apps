import FirebaseFirestore
import SwiftUI

// MARK: Saved profiles
//
// Any account can star a venue, artist or label page to find it again later: the star at the top
// of the page. Saved pages are listed in the Saved tab on your own profile (a fan's is on their
// Profile tab). Kept in users/{uid}/saved/{target} (firebase/firestore.rules), private to you, with
// the page's name, photo and city so the list shows without loading every profile. Venues from the
// map's saved list (ids starting "list:") can be saved too; ProfileScreen rebuilds their page.

struct SavedProfile: Identifiable, Equatable {
    /// The saved page's uid (or "list:<id>" for a place from the map's venue list).
    var id: String
    var role: Role
    var name: String
    var photoURL: String = ""
    var city: String = ""
    var savedAt: Date = Date()

    init(_ who: Identity) {
        id = who.uid
        role = who.role
        name = who.name
        photoURL = who.photoURL
        city = who.city
    }

    init?(id: String, data: [String: Any]) {
        guard let raw = data["role"] as? String, let role = Role(rawValue: raw), role.hasProfile else { return nil }
        self.id = id
        self.role = role
        name = data["name"] as? String ?? ""
        photoURL = data["photoURL"] as? String ?? ""
        city = data["city"] as? String ?? ""
        savedAt = (data["savedAt"] as? Timestamp)?.dateValue() ?? Date()
    }

    var identity: Identity { Identity(uid: id, role: role, name: name, photoURL: photoURL, city: city) }
}

/// Your saved pages, loaded once per sign-in and kept up to date as you star and unstar.
@MainActor
final class SavedModel: ObservableObject {
    @Published private(set) var items: [SavedProfile] = []
    @Published private(set) var loaded = false
    private var uid = ""

    /// Up to this many (plenty for a list you scroll).
    static let limit = 500

    func start(uid: String) {
        guard self.uid != uid else { return }
        stop()
        self.uid = uid
        Task { await refresh() }
    }

    func stop() {
        uid = ""
        items = []
        loaded = false
    }

    private func collection(_ uid: String) -> CollectionReference {
        Backend.db.collection("users").document(uid).collection("saved")
    }

    func refresh() async {
        guard !uid.isEmpty else { return }
        let me = uid
        if let snap = try? await collection(me).order(by: "savedAt", descending: true).limit(to: Self.limit).getDocuments(),
           me == uid {
            items = snap.documents.compactMap { SavedProfile(id: $0.documentID, data: $0.data()) }
        }
        loaded = true
    }

    func isSaved(_ id: String) -> Bool { items.contains { $0.id == id } }

    /// Stars or unstars a page. Shows the change at once and puts it back if the save fails.
    func toggle(_ who: Identity) async throws {
        guard !uid.isEmpty, who.uid != uid, who.role.hasProfile else { return }
        let ref = collection(uid).document(who.uid)
        if let i = items.firstIndex(where: { $0.id == who.uid }) {
            let old = items.remove(at: i)
            do { try await ref.delete() } catch { items.insert(old, at: min(i, items.count)); throw error }
        } else {
            guard items.count < Self.limit else { throw MarketError(message: "You've saved \(Self.limit) pages. Remove some to save more.") }
            let s = SavedProfile(who)
            items.insert(s, at: 0)
            do {
                try await ref.setData([
                    "role": s.role.rawValue,
                    "name": String(s.name.prefix(120)),
                    "photoURL": s.photoURL.count <= 500 ? s.photoURL : "",
                    "city": String(s.city.prefix(80)),
                    "savedAt": FieldValue.serverTimestamp(),
                ])
            } catch {
                items.removeAll { $0.id == s.id }
                throw error
            }
        }
    }

    /// Deleting the account: every saved page goes with it.
    static func forgetAll(uid: String) async {
        let list = try? await Backend.db.collection("users/\(uid)/saved").getDocuments()
        for d in list?.documents ?? [] { try? await d.reference.delete() }
    }
}

/// The star at the top of someone else's page: tap to save it to your Saved tab, tap again to remove.
struct SaveProfileButton: View {
    let identity: Identity
    @EnvironmentObject private var saved: SavedModel
    @State private var error: String?

    var body: some View {
        let on = saved.isSaved(identity.uid)
        Button {
            Task {
                do { try await saved.toggle(identity) } catch { self.error = error.localizedDescription }
            }
        } label: {
            Image(systemName: on ? "star.fill" : "star")
                .foregroundStyle(on ? Color.yellow : Color.primary)
        }
        .accessibilityLabel(on ? "Remove from Saved" : "Save")
        .sensoryFeedback(.selection, trigger: on)
        .alert("Couldn't save", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }
}

/// Your saved venues, artists and labels, grouped by kind. Tap one to open it; swipe to remove.
/// `embedded`: inside the profile page's Saved tab (a plain stack, the page scrolls), else a list screen.
struct SavedProfilesList: View {
    var embedded = false
    @EnvironmentObject private var saved: SavedModel
    @State private var error: String?

    private static let order: [(Role, String)] = [(.venue, "Venues"), (.artist, "Artists"), (.label, "Labels")]

    var body: some View {
        Group {
            if saved.items.isEmpty {
                empty
            } else if embedded {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Self.order, id: \.0) { kind in
                        let group = saved.items.filter { $0.role == kind.0 }
                        if !group.isEmpty {
                            Text(kind.1).font(.ui(.title3).bold()).padding([.horizontal, .top])
                            ForEach(group) { s in
                                HStack {
                                    NavigationLink(value: AppRoute.profile(uid: s.id, role: s.role)) { row(s) }
                                        .buttonStyle(.plain)
                                    unsaveButton(s)
                                }
                                .padding(.horizontal)
                                .padding(.vertical, 8)
                                Divider().padding(.leading, 76)
                            }
                        }
                    }
                }
                .padding(.bottom)
            } else {
                List {
                    ForEach(Self.order, id: \.0) { kind in
                        let group = saved.items.filter { $0.role == kind.0 }
                        if !group.isEmpty {
                            Section(kind.1) {
                                ForEach(group) { s in
                                    NavigationLink(value: AppRoute.profile(uid: s.id, role: s.role)) { row(s) }
                                        .swipeActions { Button("Remove", role: .destructive) { remove(s) } }
                                }
                            }
                            .listRowBackground(Color.surface).listRowSeparatorTint(Color.border)
                        }
                    }
                }
                .navigationTitle("Saved")
            }
        }
        .task { if !saved.loaded { await saved.refresh() } }
        .alert("Couldn't remove it", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private var empty: some View {
        VStack(spacing: 10) {
            Image(systemName: "star").font(.system(size: 30)).foregroundStyle(Color.yellow)
            Text(saved.loaded ? "Nothing saved yet" : "Loading…").font(.ui(.headline))
            Text("Tap the star at the top of a venue, artist or label page to save it here. Only you can see what you save.")
                .font(.ui(.subheadline))
                .foregroundStyle(Color.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
        .padding(.top, 36)
    }

    private func row(_ s: SavedProfile) -> some View {
        HStack(spacing: 12) {
            Avatar(url: s.photoURL, name: s.name, size: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(s.name).font(.ui(.headline)).foregroundStyle(.primary).lineLimit(1)
                Text([s.role.label, s.city].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.ui(.caption)).foregroundStyle(Color.textSecondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }

    private func unsaveButton(_ s: SavedProfile) -> some View {
        Button { remove(s) } label: {
            Image(systemName: "star.fill").foregroundStyle(Color.yellow).padding(8)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Remove \(s.name) from Saved")
    }

    private func remove(_ s: SavedProfile) {
        Task {
            do { try await saved.toggle(s.identity) } catch { self.error = error.localizedDescription }
        }
    }
}
