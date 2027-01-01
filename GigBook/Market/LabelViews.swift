import SwiftUI

// Record labels: their page, its editor, an artist sending a demo, and the row in Discover.
// Labels book artists the same way venues do (BookingRequestForm, with the show's place picked).

// MARK: Editing

struct LabelProfileEditor: View {
    let uid: String
    @State var profile: LabelProfile
    var onSaved: (LabelProfile) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var saving = false
    @State private var error: String?
    @State private var newArtist = ""
    /// As in ArtistProfileEditor: the saved portfolio and this session's uploads, for clean-up.
    @State private var savedWork: [PortfolioItem]?
    @State private var uploaded: [PortfolioItem] = []
    @State private var uploading = false

    var body: some View {
        Form { Group {
            Section {
                PhotoRow(url: $profile.photoURL, name: profile.name, uid: uid)
                TextField("Label name", text: $profile.name)
                Picker("Type", selection: $profile.kind) {
                    ForEach(LabelKind.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                TextField("City", text: $profile.city)
                GenrePicker(genres: $profile.genres)
            }
            Section("About the label") {
                TextEditor(text: $profile.about).frame(minHeight: 80)
            }
            Section {
                ForEach(profile.roster, id: \.self) { Text($0) }
                    .onDelete { profile.roster.remove(atOffsets: $0) }
                    .onMove { profile.roster.move(fromOffsets: $0, toOffset: $1) }
                HStack {
                    TextField("Add an artist", text: $newArtist)
                        .submitLabel(.done)
                        .onSubmit(addArtist)
                    Button("Add", action: addArtist)
                        .disabled(newArtist.trimmed.isEmpty || profile.roster.count >= LabelProfile.maxRoster)
                }
            } header: {
                Text("Roster")
            } footer: {
                Text("Artists on the label, shown on your page. Swipe left to remove one.")
            }
            Section {
                Toggle("Accepting demos", isOn: $profile.acceptingDemos)
                if profile.acceptingDemos {
                    TextField("What to send (e.g. private SoundCloud links, up to 3 tracks)", text: $profile.demoNotes, axis: .vertical)
                        .lineLimit(2...6)
                }
            } header: {
                Text("Demos")
            } footer: {
                Text(profile.acceptingDemos
                     ? "Artists see a Send a demo button on your page. Demos arrive in Messages, so you can reply there."
                     : "The Send a demo button is hidden. Artists can still message you.")
            }
            if Market.photosEnabled {
                PortfolioEditorSection(items: $profile.work, busy: $uploading, uid: uid, role: .label) { uploaded.append($0) }
            }
            Section {
                TextField("Contact name (A&R, booking)", text: $profile.contactName)
                    .textContentType(.name)
                TextField("Phone", text: $profile.phone)
                    .keyboardType(.phonePad)
                    .textContentType(.telephoneNumber)
                TextField("Email", text: $profile.email)
                    .keyboardType(.emailAddress)
                    .textContentType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("Website", text: $profile.website)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("Instagram @handle", text: $profile.instagram)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("SoundCloud link", text: $profile.soundcloud)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("Spotify link", text: $profile.spotify)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text("Contact and links")
            } footer: {
                Text("Shown on your page on Artist Sphere.")
            }
            Section {
                Toggle("Show the label on Artist Sphere", isOn: $profile.published)
            }
            }
            .listRowBackground(Color.surface).listRowSeparatorTint(Color.border)
        }
        .navigationTitle("Your label")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { cancel() } }
            ToolbarItem(placement: .confirmationAction) {
                if saving { ProgressView() } else { Button("Save") { Task { await save() } }.disabled(uploading) }
            }
        }
        .interactiveDismissDisabled(uploading || !uploaded.isEmpty)
        .onAppear { if savedWork == nil { savedWork = profile.work } }
        .alert("Almost there", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private func addArtist() {
        let name = newArtist.trimmed
        guard !name.isEmpty, profile.roster.count < LabelProfile.maxRoster else { return }
        if !profile.roster.contains(where: { $0.searchKey == name.searchKey }) { profile.roster.append(String(name.prefix(80))) }
        newArtist = ""
    }

    private func save() async {
        addArtist()
        if !profile.problems.isEmpty {
            error = profile.problems.joined(separator: "\n")
            return
        }
        saving = true
        defer { saving = false }
        do {
            let saved = profile.prepared(uid: uid)
            try await Market.save(profile, uid: uid)
            let gone = Portfolio.removed(from: (savedWork ?? []) + uploaded, kept: saved.work)
            Task { await Market.deletePortfolioFiles(gone, uid: uid) }
            onSaved(saved)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func cancel() {
        let unsaved = uploaded, owner = uid
        if !unsaved.isEmpty { Task { await Market.deletePortfolioFiles(unsaved, uid: owner) } }
        dismiss()
    }
}

// MARK: The page

/// A label's page, laid out like the others: posts, events, reviews, tagged, and About with the
/// roster, demo policy and contact. Artists see Send a demo when the label takes them.
/// `onEdit` is set on your own page in the Profile tab.
struct LabelProfileView: View {
    let label: LabelProfile
    var onEdit: (() -> Void)?
    @EnvironmentObject private var session: Session
    @StateObject private var stats: ProfileSocial
    @State private var sendingDemo = false
    @State private var composing = false

    init(label: LabelProfile, onEdit: (() -> Void)? = nil) {
        self.label = label
        self.onEdit = onEdit
        _stats = StateObject(wrappedValue: ProfileSocial(uid: label.id))
    }

    private var isMine: Bool { session.uid == label.id }

    var body: some View {
        ProfilePage(identity: label.identity,
                    subtitle: [label.kind.label, label.city].filter { !$0.isEmpty }.joined(separator: " · "),
                    headline: label.roster.isEmpty ? "" : (label.roster.count == 1 ? "1 artist" : "\(label.roster.count) artists"),
                    bio: label.about, genres: label.genres, work: label.work, workTitle: "Releases and nights", stats: stats,
                    live: label.acceptingDemos && !label.isUnclaimed ? "Taking demos" : nil) {
            if isMine {
                if let onEdit {
                    OwnProfileButtons(editTitle: "Edit label", listed: label.published,
                                      listedText: ("Visible on Artist Sphere", "Hidden from Artist Sphere"),
                                      onEdit: onEdit, onCompose: { composing = true })
                }
            } else if label.isUnclaimed {
                UnclaimedVenueNote(who: "label", opens: "Messages and demos open")
            } else {
                FollowButtons(stats: stats, target: label.identity)
                if session.role == .artist && label.acceptingDemos {
                    Button {
                        sendingDemo = true
                    } label: {
                        Label("Send a demo", systemImage: "waveform.badge.plus").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.brand)
                    .foregroundStyle(Color.onBrand)
                }
            }
        } about: {
            about
        }
        .onNewPost { composing = true }
        .navigationTitle(label.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !isMine {
                SaveProfileButton(identity: label.identity)
                ReportBlockMenu(target: label.id, kind: "label", name: label.name)
            }
        }
        .task { if !stats.loaded { await stats.load(blocked: session.blocked) } }
        .refreshable { await stats.load(blocked: session.blocked) }
        .navigationDestination(item: $stats.showing) { mode in
            FollowList(uid: label.id, mode: mode)
        }
        .navigationDestination(isPresented: $stats.messaging) {
            ChatOpener(target: label.identity)
        }
        .sheet(isPresented: $sendingDemo) {
            NavigationStack { DemoForm(label: label) }
        }
        .sheet(isPresented: $composing) {
            NavigationStack {
                ComposeView { posted in
                    stats.added(posted)
                    stats.tab = .posts
                }
            }
        }
    }

    @ViewBuilder private var about: some View {
        AboutSection("Demos") {
            Label(label.acceptingDemos ? "Accepting demos" : "Not taking demos right now",
                  systemImage: label.acceptingDemos ? "checkmark.circle.fill" : "xmark.circle")
                .foregroundStyle(label.acceptingDemos ? Color.green : Color.textSecondary)
            if label.acceptingDemos && !label.demoNotes.isEmpty {
                Text(label.demoNotes).font(.ui(.subheadline))
            }
        }
        if !label.roster.isEmpty {
            AboutSection("Roster") {
                ForEach(label.roster, id: \.self) { Text($0) }
            }
        }
        let links = [Links.instagram(label.instagram), Links.url(label.soundcloud), Links.url(label.spotify), Links.url(label.website)]
        AboutSection("Contact") {
            if !label.contactName.isEmpty { LabeledContent("Contact", value: label.contactName) }
            LinkRow(title: label.phone, icon: "phone", url: GigPlan.phoneURL(label.phone))
            LinkRow(title: label.email, icon: "envelope", url: GigPlan.emailURL(label.email))
            LinkRow(title: "Instagram", icon: "camera", url: links[0])
            LinkRow(title: "SoundCloud", icon: "waveform", url: links[1])
            LinkRow(title: "Spotify", icon: "music.note", url: links[2])
            LinkRow(title: "Website", icon: "globe", url: links[3])
        }
    }
}

// MARK: Sending a demo

/// An artist sends a label a track: a link and a note, delivered as a message in the label's
/// Messages, so the conversation carries on there.
struct DemoForm: View {
    let label: LabelProfile
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var social: SocialModel
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var link = ""
    @State private var note = ""
    @State private var sending = false
    @State private var sent = false
    @State private var error: String?

    var body: some View {
        Form { Group {
            if !label.demoNotes.isEmpty {
                Section("What \(label.name) wants") {
                    Text(label.demoNotes).font(.ui(.subheadline))
                }
            }
            Section {
                TextField("Track title", text: $title)
                TextField("Link (SoundCloud, Dropbox, Google Drive...)", text: $link)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text("The track")
            } footer: {
                Text("Use a private or unlisted link if it isn't out yet.")
            }
            Section {
                TextEditor(text: $note).frame(minHeight: 100)
            } header: {
                Text("Message")
            } footer: {
                Text("Who you are and why it fits the label. It arrives in \(label.name)'s Messages with your profile, so they can reply there.")
            }
            }
            .listRowBackground(Color.surface).listRowSeparatorTint(Color.border)
        }
        .navigationTitle("Send a demo")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                if sending { ProgressView() } else { Button("Send") { Task { await send() } }.disabled(link.trimmed.isEmpty) }
            }
        }
        .alert("Couldn't send", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
        .alert("Demo sent", isPresented: $sent) {
            Button("OK") { dismiss() }
        } message: {
            Text("It's in your messages with \(label.name). Their reply shows up there.")
        }
    }

    private func send() async {
        guard let uid = session.uid else { return }
        if let p = Demo.problems(link: link).first {
            error = p
            return
        }
        sending = true
        defer { sending = false }
        do {
            if social.me == nil { await social.refresh() }
            guard let me = social.me else {
                error = "Set up your artist profile first (Profile tab), so \(label.name) can see who you are and hear more of your stuff."
                return
            }
            let chat = try await Connect.open(with: label.identity, me: me)
            try await Connect.send(Demo.message(title: title, link: link, note: note), chat: chat.id, from: uid)
            sent = true
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: In lists

struct LabelRow: View {
    let label: LabelProfile

    var body: some View {
        HStack(spacing: 12) {
            Thumb(url: label.photoURL, name: label.name)
            VStack(alignment: .leading, spacing: 2) {
                Text(label.name).font(.ui(.headline))
                Text([label.kind.label, label.city, label.isUnclaimed ? "Not on Artist Sphere yet" : ""].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.ui(.caption)).foregroundStyle(Color.textSecondary)
                if !label.genres.isEmpty {
                    Text(label.genres.prefix(3).joined(separator: ", ")).font(.ui(.caption)).foregroundStyle(Color.textSecondary)
                }
            }
            Spacer()
            if label.acceptingDemos && !label.isUnclaimed {
                Text("Demos open")
                    .font(.ui(.caption2).bold())
                    .foregroundStyle(Color.green)
            }
        }
    }
}
