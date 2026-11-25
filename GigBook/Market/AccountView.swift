import AuthenticationServices
import FirebaseAuth
import SwiftUI

/// The Profile tab: your public profile, and the account (sign out, delete, blocked).
struct AccountView: View {
    @EnvironmentObject private var session: Session
    @State private var artist: ArtistProfile?
    @State private var venue: VenueProfile?
    @State private var loaded = false
    @State private var editing = false
    @State private var confirmDelete = false
    @State private var appleDelete = false
    @State private var passwordDelete = false
    @State private var password = ""
    @State private var nonce = ""
    @State private var showTerms = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                profileSection
                Section("Account") {
                    LabeledContent("Account type", value: session.role?.label ?? "")
                    if let email = Auth.auth().currentUser?.email { LabeledContent("Signed in as", value: email) }
                    NavigationLink("Blocked accounts") { BlockedView() }
                    Button("Terms") { showTerms = true }
                    Button("Sign out") { session.signOut() }
                    Button("Delete account", role: .destructive) { confirmDelete = true }
                }
            }
            .navigationTitle("Profile")
            .task(id: session.uid) { await load() }
            .refreshable { await load() }
            .sheet(isPresented: $editing) {
                if let uid = session.uid {
                    NavigationStack {
                        if session.role == .artist {
                            ArtistProfileEditor(uid: uid, profile: artist ?? ArtistProfile()) { artist = $0 }
                        } else {
                            VenueProfileEditor(uid: uid, profile: venue ?? VenueProfile()) { venue = $0 }
                        }
                    }
                }
            }
            .sheet(isPresented: $showTerms) { TermsView() }
            .confirmationDialog("Delete your account?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete account and profile", role: .destructive) {
                    if session.isAppleAccount { appleDelete = true } else { passwordDelete = true }
                }
            } message: {
                Text("Your profile and photo are removed for good. Your gigs on this iPhone stay.")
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
                    Text("Confirm with Apple").font(.title2.bold())
                    Text("Sign in once more to delete your Gig Book account.").foregroundStyle(.secondary)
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
            .alert("Gig Book", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(error ?? "")
            }
        }
    }

    @ViewBuilder private var profileSection: some View {
        if !loaded {
            Section { ProgressView() }
        } else if let artist {
            Section {
                HStack(spacing: 14) {
                    Avatar(url: artist.photoURL, name: artist.name, size: 64)
                    VStack(alignment: .leading) {
                        Text(artist.name).font(.title3.bold())
                        Text(artist.published ? "Listed for venues" : "Hidden from venues")
                            .font(.caption).foregroundStyle(artist.published ? Color.green : Color.orange)
                    }
                }
                NavigationLink("See it as venues do") { ArtistProfileView(artist: artist) }
                Button("Edit profile, services and prices") { editing = true }
            }
        } else if let venue {
            Section {
                HStack(spacing: 14) {
                    Avatar(url: venue.photoURL, name: venue.name, size: 64)
                    VStack(alignment: .leading) {
                        Text(venue.name).font(.title3.bold())
                        Text(venue.published ? "Visible to artists" : "Hidden from artists")
                            .font(.caption).foregroundStyle(venue.published ? Color.green : Color.orange)
                    }
                }
                NavigationLink("See it as artists do") { VenueProfileView(venue: venue) }
                Button("Edit venue details") { editing = true }
            }
        } else {
            Section {
                Button {
                    editing = true
                } label: {
                    Label(session.role == .artist ? "Set up your artist profile" : "Set up your venue profile",
                          systemImage: "person.crop.circle.badge.plus")
                        .font(.headline)
                }
            } footer: {
                Text(session.role == .artist
                     ? "Your services and prices are what venues see when they search."
                     : "Artists see this when you send a booking request.")
            }
        }
    }

    private func load() async {
        guard let uid = session.uid else { return }
        do {
            if session.role == .artist { artist = try await Market.artist(uid) } else { venue = try await Market.venue(uid) }
        } catch {
            self.error = error.localizedDescription
        }
        loaded = true
        // First time in: go straight to setting up the profile.
        if artist == nil && venue == nil && !UserDefaults.standard.bool(forKey: "askedForProfile.\(uid)") {
            UserDefaults.standard.set(true, forKey: "askedForProfile.\(uid)")
            editing = true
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
        List {
            if session.blocked.isEmpty {
                Text("You haven't blocked anyone.").foregroundStyle(.secondary)
            }
            ForEach(session.blocked.sorted(), id: \.self) { id in
                HStack {
                    Text(names[id] ?? "Gig Book user")
                    Spacer()
                    Button("Unblock") { Task { try? await session.unblock(id) } }
                        .buttonStyle(.borderless)
                }
            }
        }
        .navigationTitle("Blocked")
        .task {
            for id in session.blocked {
                // Artists block venues and venues block artists.
                if session.role == .artist {
                    names[id] = (try? await Market.venue(id))?.name
                } else {
                    names[id] = (try? await Market.artist(id))?.name
                }
            }
        }
    }
}
