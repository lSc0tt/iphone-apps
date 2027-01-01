import AuthenticationServices
import FirebaseAuth
import SwiftUI

/// The Profile tab: your own profile, laid out like Instagram (posts grid, tagged, reviews,
/// about), with Edit profile and New post. The gear opens the account settings.
struct AccountView: View {
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var social: SocialModel
    @State private var artist: ArtistProfile?
    @State private var venue: VenueProfile?
    @State private var label: LabelProfile?
    @State private var loaded = false
    @State private var loadedFor: String?
    @State private var editing = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Group {
                if !loaded {
                    ProgressView()
                } else if let artist {
                    ArtistProfileView(artist: artist) { editing = true }
                } else if let venue {
                    VenueProfileView(venue: venue) { editing = true }
                } else if let label {
                    LabelProfileView(label: label) { editing = true }
                } else {
                    setUp
                }
            }
            .appRoutes()
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    NavigationLink {
                        AccountSettingsView()
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("Account settings")
                }
            }
            // Once per account, not again each time you come back from a screen (edits update it directly).
            .task(id: session.uid) { if loadedFor != session.uid { await load() } }
            .sheet(isPresented: $editing) {
                if let uid = session.uid {
                    NavigationStack {
                        // After saving, new posts and comments carry the new name and photo.
                        if session.role == .artist {
                            ArtistProfileEditor(uid: uid, profile: artist ?? ArtistProfile()) { a in
                                artist = a
                                Task { await social.refresh() }
                            }
                        } else if session.role == .label {
                            LabelProfileEditor(uid: uid, profile: label ?? LabelProfile()) { l in
                                label = l
                                Task { await social.refresh() }
                            }
                        } else {
                            VenueProfileEditor(uid: uid, profile: venue ?? VenueProfile()) { v in
                                venue = v
                                Task { await social.refresh() }
                            }
                        }
                    }
                }
            }
            .alert("Artist Sphere", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(error ?? "")
            }
        }
    }

    private var setUp: some View {
        ContentUnavailableView {
            Label(session.role == .artist ? "Set up your artist profile"
                  : session.role == .label ? "Set up your label's page" : "Set up your venue profile",
                  systemImage: "person.crop.circle.badge.plus")
        } description: {
            Text(session.role == .artist
                 ? "Your services and prices are what venues see when they search. Your posts and the posts you're tagged in show here."
                 : session.role == .label
                 ? "Your roster, your sound and whether you take demos. Artists see it in Discover and when you book them."
                 : "Artists see this when you send a booking request. Your posts and the posts you're tagged in show here.")
        } actions: {
            Button("Set up") { editing = true }
                .buttonStyle(.brand)
                .foregroundStyle(Color.onBrand)
        }
        .navigationTitle("Profile")
    }

    private func load() async {
        guard let uid = session.uid else { return }
        do {
            switch session.role {
            case .artist: artist = try await Market.artist(uid)
            case .label: label = try await Market.label(uid)
            default: venue = try await Market.venue(uid)
            }
            loadedFor = uid
        } catch {
            self.error = error.localizedDescription
        }
        loaded = true
        // First time in: go straight to setting up the profile.
        if artist == nil && venue == nil && label == nil && !UserDefaults.standard.bool(forKey: "askedForProfile.\(uid)") {
            UserDefaults.standard.set(true, forKey: "askedForProfile.\(uid)")
            editing = true
        }
    }
}

/// A fan's Profile tab: no public profile, just their city (for Discover) and the account settings.
struct FanAccountView: View {
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var saved: SavedModel

    var body: some View {
        List { Group {
            Section {
                Label("Fan account", systemImage: Role.fan.icon).font(.ui(.headline))
                if let email = Auth.auth().currentUser?.email { LabeledContent("Signed in as", value: email) }
            } footer: {
                Text("Find venues and artists with the magnifying glass on Home, and buy tickets from their Events tab. Your tickets are in the Tickets tab.")
            }
            Section {
                NavigationLink {
                    SavedProfilesList()
                } label: {
                    LabeledContent {
                        Text(saved.items.isEmpty ? "" : "\(saved.items.count)")
                    } label: {
                        Label("Saved", systemImage: "star")
                    }
                }
            } footer: {
                Text("Venues, artists and labels you starred. Tap the star at the top of any page to save it.")
            }
            FanCardSection()
            Section {
                CityField()
            } header: {
                Text("Your city")
            } footer: {
                Text("Discover shows venues and artists here first. Only you can see this.")
            }
            Section {
                NavigationLink("Settings") { AccountSettingsView() }
            }
            }
            .listRowBackground(Color.surface).listRowSeparatorTint(Color.border)
        }
        .navigationTitle("Profile")
    }
}

/// How a fan appears in messages: a name (needed to message anyone) and an optional photo, saved
/// to their fan card (fans/{uid}).
struct FanCardSection: View {
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var social: SocialModel
    @State private var name = ""
    @State private var photoURL = ""
    @State private var loaded = false
    @State private var saving = false
    @State private var error: String?

    private var changed: Bool {
        name.trimmed != (social.me?.name ?? "") || photoURL != (social.me?.photoURL ?? "")
    }

    var body: some View {
        Section {
            if let uid = session.uid {
                PhotoRow(url: $photoURL, name: name, uid: uid)
            }
            TextField("Your name", text: $name)
                .textContentType(.name)
                .onChange(of: name) { _, v in if v.count > 60 { name = String(v.prefix(60)) } }
            Button(saving ? "Saving..." : "Save") { Task { await save() } }
                .disabled(saving || name.trimmed.isEmpty || !changed)
        } header: {
            Text("How you appear in messages")
        } footer: {
            Text("Artists and venues see this name and photo when you message them. Add a name to start a conversation.")
        }
        .task {
            guard !loaded else { return }
            if social.me == nil { await social.refresh() }
            name = social.me?.name ?? ""
            photoURL = social.me?.photoURL ?? ""
            loaded = true
        }
        .alert("Couldn't save", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private func save() async {
        guard let uid = session.uid else { return }
        saving = true
        defer { saving = false }
        do {
            try await Connect.saveFanCard(uid: uid, name: name, photoURL: photoURL)
            await social.refresh()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// A fan's city, picked from a city search and saved straight away. Used on their Profile tab and at
/// the top of Discover. Only the city's name is kept, never an address.
struct CityField: View {
    @EnvironmentObject private var session: Session
    @State private var error: String?

    var body: some View {
        CityRow(label: "City", city: session.city) { save($0) }
            .alert("Couldn't save your city", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(error ?? "")
            }
    }

    private func save(_ value: String) {
        Task {
            do { try await session.setCity(value) } catch { self.error = error.localizedDescription }
        }
    }
}

/// The account: type, email, blocked accounts, terms, sign out and delete (App Review requires
/// deleting in the app).
struct AccountSettingsView: View {
    @EnvironmentObject private var session: Session
    @State private var confirmDelete = false
    @State private var appleDelete = false
    @State private var passwordDelete = false
    @State private var password = ""
    @State private var nonce = ""
    @State private var showTerms = false
    @State private var error: String?

    var body: some View {
        List { Group {
            Section("Account") {
                LabeledContent("Account type", value: session.role?.label ?? "")
                if let email = Auth.auth().currentUser?.email { LabeledContent("Signed in as", value: email) }
                NavigationLink("Blocked accounts") { BlockedView() }
                Button("Terms") { showTerms = true }
                Link("Privacy policy", destination: Legal.privacy)
                Link("Help and contact", destination: Legal.support)
                Button("Sign out") { session.signOut() }
            }
            Section {
                Button("Delete account", role: .destructive) { confirmDelete = true }
            }
            }
            .listRowBackground(Color.surface).listRowSeparatorTint(Color.border)
        }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showTerms) { TermsView() }
        .confirmationDialog("Delete your account?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(session.role == .fan ? "Delete account" : "Delete account and profile", role: .destructive) {
                if session.isAppleAccount { appleDelete = true } else { passwordDelete = true }
            }
        } message: {
            Text(session.role == .fan
                 ? "Your account and likes are removed for good. Tickets you've bought still work at the door, but they won't be in the app anymore, so screenshot any you still need first."
                 : "Your profile, posts and photos are removed for good, and your tags come off other people's posts. Your gigs on this iPhone stay.")
        }
        .alert("Enter your password to delete the account", isPresented: $passwordDelete) {
            SecureField("Password", text: $password)
            Button("Delete", role: .destructive) {
                let pw = password
                password = ""
                Task { await delete(password: pw) }
            }
            Button("Cancel", role: .cancel) { password = "" }
        }
        .sheet(isPresented: $appleDelete) {
            VStack(spacing: 20) {
                Text("Confirm with Apple").font(.ui(.title2).bold())
                Text("Sign in once more to delete your Artist Sphere account.").foregroundStyle(Color.textSecondary)
                SignInWithAppleButton(.continue) { req in
                    nonce = Nonce.random()
                    req.nonce = Nonce.sha256(nonce)
                } onCompletion: { result in
                    appleDelete = false
                    if case .success(let auth) = result, let c = auth.credential as? ASAuthorizationAppleIDCredential {
                        let n = nonce
                        Task { await delete(apple: (c, n)) }
                    }
                }
                .frame(height: 48)
                Button("Cancel") { appleDelete = false }
            }
            .padding()
            .presentationDetents([.medium])
        }
        .alert("Artist Sphere", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private func delete(password: String? = nil, apple: (ASAuthorizationAppleIDCredential, String)? = nil) async {
        do {
            try await session.deleteAccount(password: password, apple: apple)
        } catch {
            self.error = "Couldn't delete the account: \(error.localizedDescription)"
        }
    }
}

/// People you've blocked, with Unblock.
struct BlockedView: View {
    @EnvironmentObject private var session: Session
    @State private var names: [String: String] = [:]

    var body: some View {
        List { Group {
            if session.blocked.isEmpty {
                Text("You haven't blocked anyone.").foregroundStyle(Color.textSecondary)
            }
            ForEach(session.blocked.sorted(), id: \.self) { id in
                HStack {
                    Text(names[id] ?? "Artist Sphere user")
                    Spacer()
                    Button("Unblock") { Task { try? await session.unblock(id) } }
                        .buttonStyle(.borderless)
                }
            }
            }
            .listRowBackground(Color.surface).listRowSeparatorTint(Color.border)
        }
        .navigationTitle("Blocked")
        .task {
            for id in session.blocked {
                // Anyone can block anyone (from posts, comments and messages), so try each kind.
                if let a = try? await Market.artist(id) {
                    names[id] = a.name
                } else if let v = try? await Market.venue(id) {
                    names[id] = v.name
                } else if let l = try? await Market.label(id) {
                    names[id] = l.name
                } else {
                    names[id] = (try? await Connect.fanCard(id))?.name
                }
            }
        }
    }
}
