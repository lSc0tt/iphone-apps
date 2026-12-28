import FirebaseFirestore
import SwiftUI

// MARK: Home's toolbar: activity and messages, with counts

/// An icon with a small red count, for the toolbar.
struct BadgedIcon: View {
    let systemImage: String
    let count: Int

    var body: some View {
        Image(systemName: systemImage)
            .overlay(alignment: .topTrailing) {
                if count > 0 {
                    Text(count > 99 ? "99+" : "\(count)")
                        .font(.ui(.caption2).bold())
                        .foregroundStyle(Color.onBrand)
                        .padding(.horizontal, 4)
                        .frame(minWidth: 16, minHeight: 16)
                        .background(Color.neonMagenta, in: Capsule())
                        .offset(x: 10, y: -8)
                }
            }
    }
}

// MARK: Messages

/// All my conversations, newest first, with a search and a + to start a new one.
struct InboxView: View {
    /// Opens the chat with someone picked from New message (the Messages tab pushes it).
    var onStart: (Identity) -> Void = { _ in }
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var connect: ConnectModel
    @State private var search = ""
    @State private var composing = false
    @State private var picked: Identity?

    var body: some View {
        let me = session.uid ?? ""
        let all = Inbox.visible(connect.chats, me: me, blocked: session.blocked)
        let key = search.searchKey
        let chats = key.isEmpty ? all : all.filter {
            ($0.otherName(of: me) + " " + $0.lastText).searchKey.contains(key)
        }
        // Opened by value, not a destination closure: this list redraws whenever a message comes
        // in, and a redraw while a chat opens could otherwise push a blank screen.
        List(chats) { c in
            NavigationLink(value: AppRoute.chat(c.id)) {
                ChatRow(chat: c, me: me)
            }
        }
        .listStyle(.plain)
        .searchable(text: $search, prompt: "Search messages")
        .overlay {
            if all.isEmpty {
                ContentUnavailableView {
                    Label("No messages yet", systemImage: "paperplane")
                } description: {
                    Text(emptyText)
                } actions: {
                    Button("New message") { composing = true }
                }
            } else if chats.isEmpty {
                ContentUnavailableView.search(text: search)
            }
        }
        .tabRootTitle("Messages")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { composing = true } label: { Image(systemName: "plus") }
                    .accessibilityLabel("New message")
            }
        }
        // The chat opens once the picker has gone, in this tab's stack.
        .sheet(isPresented: $composing, onDismiss: {
            if let p = picked { onStart(p) }
            picked = nil
        }) {
            NewMessageSheet { p in
                picked = p
                composing = false
            }
        }
    }

    private var emptyText: String {
        switch session.role {
        case .artist: return "Open any venue or artist and tap Message to say hi, ask about the room or plan a night together."
        case .venue: return "Open any artist and tap Message to ask about their sound, their dates or their price."
        case .label: return "Open any artist and tap Message to talk releases, dates or a booking. Demos artists send you land here too."
        default: return "Tap + to message any artist or venue to ask about a show."
        }
    }
}

/// Pick anyone to message: every listed artist, venue and label, searchable (fans have no profiles to
/// find, so they're reached by replying).
struct NewMessageSheet: View {
    let onPick: (Identity) -> Void
    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss
    @State private var people: [Identity] = []
    @State private var search = ""
    @State private var loading = true
    @State private var error: String?

    var body: some View {
        let key = search.searchKey
        let hidden = session.blocked.union([session.uid ?? ""])
        let shown = people.filter { !hidden.contains($0.uid) && (key.isEmpty || ($0.name + " " + $0.city).searchKey.contains(key)) }
        NavigationStack {
            List(shown, id: \.uid) { p in
                Button { onPick(p) } label: {
                    HStack(spacing: 12) {
                        Avatar(url: p.photoURL, name: p.name, size: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.name).font(.ui(.headline)).foregroundStyle(.primary)
                            Text([p.role.label, p.city].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.ui(.caption)).foregroundStyle(Color.textSecondary)
                        }
                    }
                }
            }
            .listStyle(.plain)
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search artists, venues and labels")
            .overlay {
                if loading { ProgressView() }
                else if shown.isEmpty {
                    if search.isEmpty {
                        ContentUnavailableView("Nobody to show", systemImage: "person.2", description: Text(error ?? "Artists, venues and labels show up here once they publish a profile."))
                    } else {
                        ContentUnavailableView.search(text: search)
                    }
                }
            }
            .navigationTitle("New message")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .task { await load() }
        }
    }

    private func load() async {
        defer { loading = false }
        do {
            async let artists = Market.artists(genre: nil)
            async let venues = Social.venues()
            let a = try await artists
            let v = try await venues
            // Labels came later: if they can't load, everyone else still shows.
            let l = (try? await Social.labels()) ?? []
            let list: [Identity] = a.map(\.identity) + v.map(\.identity) + l.map(\.identity)
            people = list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct ChatRow: View {
    let chat: Chat
    let me: String

    var body: some View {
        let unread = chat.isUnread(for: me)
        HStack(spacing: 12) {
            Avatar(url: chat.otherPhoto(of: me), name: chat.otherName(of: me), size: 48)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(chat.otherName(of: me)).font(.ui(.headline))
                    Spacer()
                    Text(chat.lastAt.formatted(.relative(presentation: .named)))
                        .font(.ui(.caption)).foregroundStyle(Color.textSecondary)
                }
                Text((chat.lastFrom == me ? "You: " : "") + chat.lastText)
                    .font(.ui(.subheadline))
                    .foregroundStyle(unread ? Color.primary : Color.textSecondary)
                    .fontWeight(unread ? .semibold : .regular)
                    .lineLimit(2)
            }
            if unread {
                Circle().fill(Color.laserCyan).frame(width: 10, height: 10)
            }
        }
        .padding(.vertical, 4)
    }
}

/// One conversation.
struct ChatView: View {
    let chat: Chat
    @EnvironmentObject private var session: Session
    @State private var messages: [Message] = []
    @State private var listener: ListenerRegistration?
    @State private var draft = ""
    @State private var sending = false
    @State private var error: String?

    private var me: String { session.uid ?? "" }
    private var other: String { chat.other(of: me) }
    private var blocked: Bool { session.blocked.contains(other) }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 8) {
                    // Fans have no profile page, so their name is just a header.
                    if chat.otherRole(of: me).hasProfile {
                        NavigationLink(value: AppRoute.profile(uid: other, role: chat.otherRole(of: me))) {
                            chatHeader(link: true)
                        }
                        .buttonStyle(.plain)
                    } else {
                        chatHeader(link: false)
                    }
                    if messages.isEmpty {
                        Text("Say hi. Keep it about gigs and music: messages can be reported.")
                            .font(.ui(.footnote)).foregroundStyle(Color.textSecondary).multilineTextAlignment(.center)
                    }
                    ForEach(messages) { m in
                        MessageBubble(message: m, mine: m.from == me).id(m.id)
                    }
                }
                .padding(.horizontal)
            }
            // Opens at the newest message and stays there as the keyboard comes up.
            .defaultScrollAnchor(.bottom)
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: messages) { old, list in
                // The first load jumps (animating down a long, lazily drawn chat could stop short);
                // new messages after that slide in.
                if let last = list.last {
                    if old.isEmpty { proxy.scrollTo(last.id, anchor: .bottom) }
                    else { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
                }
                if list.last.map({ $0.from != me }) == true { Task { await Connect.markRead(chat: chat.id, uid: me) } }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if blocked {
                Text("You blocked \(chat.otherName(of: me)). Unblock in Profile → Blocked to message again.")
                    .font(.ui(.footnote)).foregroundStyle(Color.textSecondary).padding().frame(maxWidth: .infinity).background(.bar)
            } else {
                HStack(alignment: .bottom) {
                    TextField("Message", text: $draft, axis: .vertical)
                        .lineLimit(1...5)
                        .textFieldStyle(.roundedBorder)
                    Button {
                        Task { await send() }
                    } label: {
                        Image(systemName: "arrow.up.circle.fill").font(.ui(.title2))
                    }
                    .disabled(draft.trimmed.isEmpty || sending)
                }
                .padding()
                .background(.bar)
            }
        }
        .navigationTitle(chat.otherName(of: me))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ReportBlockMenu(target: other, kind: "chat:\(chat.id)", name: chat.otherName(of: me))
        }
        .onAppear {
            listener = Connect.listenMessages(chat: chat.id) { messages = $0 }
            Task { await Connect.markRead(chat: chat.id, uid: me) }
        }
        .onDisappear {
            listener?.remove()
            listener = nil
        }
        .alert("Couldn't send", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private func chatHeader(link: Bool) -> some View {
        VStack(spacing: 6) {
            Avatar(url: chat.otherPhoto(of: me), name: chat.otherName(of: me), size: 64)
            Text(chat.otherName(of: me)).font(.ui(.headline)).foregroundStyle(.primary)
            Text(link ? "View profile" : chat.otherRole(of: me).label)
                .font(.ui(.caption)).foregroundStyle(link ? Color.brand : Color.textSecondary)
        }
        .padding(.vertical)
    }

    private func send() async {
        let text = draft
        draft = ""
        sending = true
        defer { sending = false }
        do {
            try await Connect.send(text, chat: chat.id, from: me)
        } catch {
            draft = text
            self.error = error.localizedDescription
        }
    }
}

/// Opens (or starts) the chat with someone, then shows it.
struct ChatOpener: View {
    let target: Identity
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var social: SocialModel
    @State private var chat: Chat?
    @State private var error: String?

    var body: some View {
        Group {
            if let chat {
                ChatView(chat: chat)
            } else if let error {
                ContentUnavailableView("Can't message yet", systemImage: "paperplane", description: Text(error))
            } else {
                ProgressView()
            }
        }
        .task {
            guard chat == nil else { return }
            do {
                if social.me == nil { await social.refresh() }
                guard let me = social.me else {
                    error = session.role == .fan
                        ? "Add your name in the Profile tab first, so \(target.name) knows who's writing."
                        : "Set up your profile first (Profile tab), so \(target.name) knows who's writing."
                    return
                }
                chat = try await Connect.open(with: target, me: me)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// The Message button on a profile. The profile page shows the chat (`ProfileSocial.messaging`),
/// since a link inside a List row would take over the whole row.
struct MessageButton: View {
    @ObservedObject var stats: ProfileSocial

    var body: some View {
        Button {
            stats.messaging = true
        } label: {
            Label("Message", systemImage: "paperplane").frame(maxWidth: .infinity)
        }
        // Same height and shape as Follow beside it.
        .buttonStyle(.brandOutline)
    }
}

// MARK: Activity

struct ActivityView: View {
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var connect: ConnectModel
    /// What counted as new when the list was opened, so those stay highlighted.
    @State private var seenBefore: Date?

    var body: some View {
        let list = ActivityFeed.visible(connect.activity, blocked: session.blocked)
        List(list) { a in
            NavigationLink {
                destination(a)
            } label: {
                ActivityRow(activity: a, isNew: a.at > (seenBefore ?? connect.seen))
            }
        }
        .listStyle(.plain)
        .overlay {
            if list.isEmpty {
                ContentUnavailableView {
                    Label("Nothing yet", systemImage: "bell")
                } description: {
                    Text("Likes, comments, tags, new followers and reviews show up here. Post a clip or a gig to get things going.")
                }
            }
        }
        .navigationTitle("Activity")
        .onAppear {
            if seenBefore == nil { seenBefore = connect.seen }
            connect.markActivitySeen()
        }
    }

    @ViewBuilder private func destination(_ a: Activity) -> some View {
        switch a.kind {
        case .like, .comment, .tag: PostLoader(id: a.postId)
        case .follow, .review: ProfileScreen(uid: a.from, role: a.fromRole)
        }
    }
}

struct ActivityRow: View {
    let activity: Activity
    let isNew: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Avatar(url: activity.fromPhotoURL, name: activity.fromName, size: 44)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: activity.icon)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 20, height: 20)
                        .background(color, in: Circle())
                        .offset(x: 4, y: 4)
                }
            VStack(alignment: .leading, spacing: 2) {
                Text("\(Text(activity.fromName).bold()) \(activity.summary)")
                    .font(.ui(.subheadline))
                    .lineLimit(3)
                Text(activity.at.formatted(.relative(presentation: .named)))
                    .font(.ui(.caption)).foregroundStyle(Color.textSecondary)
            }
            Spacer(minLength: 0)
            if isNew { Circle().fill(Color.laserCyan).frame(width: 8, height: 8).padding(.top, 6) }
        }
        .padding(.vertical, 4)
    }

    private var color: Color {
        switch activity.kind {
        case .like: return Color.neonMagenta
        case .comment: return .blue
        case .follow: return Color.brand
        case .review: return .orange
        case .tag: return .green
        }
    }
}

/// Loads a post by ID, for links from the activity list.
struct PostLoader: View {
    let id: String
    @State private var post: Post?
    @State private var loaded = false

    var body: some View {
        Group {
            if let post {
                PostDetail(post: post)
            } else if loaded {
                ContentUnavailableView("Post not available", systemImage: "text.bubble", description: Text("It may have been deleted."))
            } else {
                ProgressView()
            }
        }
        .task {
            post = try? await Social.post(id)
            loaded = true
        }
    }
}
