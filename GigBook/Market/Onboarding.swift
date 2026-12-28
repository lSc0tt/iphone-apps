import AuthenticationServices
import SwiftUI

extension Role {
    var icon: String {
        switch self {
        case .artist: return "guitars.fill"
        case .venue: return "building.2.fill"
        case .label: return "opticaldisc.fill"
        case .fan: return "ticket.fill"
        }
    }
}

/// First launch: artist, venue, label or fan, then sign in.
struct WelcomeView: View {
    @EnvironmentObject private var session: Session
    @State private var picked: Role?

    var body: some View {
        NavigationStack {
            ScrollView {
            VStack(spacing: 16) {
                Image("Logo") // the Artist Sphere logo, same art as the app icon
                    .resizable()
                    .scaledToFit()
                    // Small, so four account types fit; the page scrolls on the smallest iPhones.
                    .frame(width: 80, height: 80)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .accessibilityLabel("Artist Sphere logo")
                VStack(spacing: 8) {
                    Text("Artist Sphere").font(.display(34, .heavy, relativeTo: .largeTitle))
                    Text("The network for artists, venues, labels and the fans who go to their shows.")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Color.textSecondary)
                }
                Text("I'm...").font(.ui(.headline)).padding(.top, 4)
                RoleCard(role: .artist, title: "An artist",
                         detail: "DJ, band or solo act. Share your mixes, pitch venues, answer gig openings, and track every gig, payment and mile.") {
                    picked = .artist
                }
                RoleCard(role: .venue, title: "A venue",
                         detail: "Bar, club, restaurant or event space. Post gig openings, follow artists you like, and book them.") {
                    picked = .venue
                }
                RoleCard(role: .label, title: "A label",
                         detail: "Record label, imprint or collective. Show your roster, take demos, and book artists for your nights.") {
                    picked = .label
                }
                RoleCard(role: .fan, title: "A fan",
                         detail: "Find venues and artists near you, see what's on, and buy tickets to shows.") {
                    picked = .fan
                }
            }
            .padding()
            }
            .navigationDestination(item: $picked) { role in
                SignInView(role: role)
            }
        }
    }
}

private struct RoleCard: View {
    let role: Role
    let title: String
    let detail: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Image(systemName: role.icon)
                    .font(.ui(.title))
                    .frame(width: 44)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.display(19, .bold, relativeTo: .title3))
                    Text(detail).font(.ui(.subheadline)).foregroundStyle(Color.textSecondary).multilineTextAlignment(.leading)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }
            .padding()
            .background(Color.brand.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }
}

struct SignInView: View {
    let role: Role
    @EnvironmentObject private var session: Session
    @State private var email = ""
    @State private var password = ""
    @State private var creating = true
    @State private var busy = false
    @State private var error: String?
    @State private var nonce = ""
    @State private var showTerms = false

    var body: some View {
        Form { Group {
            Section {
                SignInWithAppleButton(.continue) { req in
                    nonce = Nonce.random()
                    req.requestedScopes = [.fullName, .email]
                    req.nonce = Nonce.sha256(nonce)
                } onCompletion: { result in
                    handleApple(result)
                }
                .signInWithAppleButtonStyle(.white) // White stands out on the app's black.
                .frame(height: 48)
                .listRowInsets(EdgeInsets())
                .disabled(busy)
            } header: {
                Text("\(role.label) account")
            } footer: {
                Text("Artist, venue, label and fan accounts are separate. To have more than one, use a different Apple ID or email for each.")
            }

            Section(creating ? "Or make an account with email" : "Or sign in with email") {
                TextField("Email", text: $email)
                    .keyboardType(.emailAddress)
                    .textContentType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("Password (8+ characters)", text: $password)
                    .textContentType(creating ? .newPassword : .password)
                Button {
                    Task { await emailSignIn() }
                } label: {
                    HStack {
                        Text(creating ? "Create account" : "Sign in")
                        if busy { Spacer(); ProgressView() }
                    }
                }
                .disabled(busy || !email.contains("@") || password.count < (creating ? 8 : 1))
                Button(creating ? "I already have an account" : "I'm new here") { creating.toggle() }
                    .font(.ui(.footnote))
                if !creating {
                    Button("Forgot password") {
                        Task {
                            do {
                                try await session.resetPassword(email: email)
                                error = "Check \(email.trimmed) for a link to reset your password."
                            } catch {
                                self.error = error.localizedDescription
                            }
                        }
                    }
                    .font(.ui(.footnote))
                    .disabled(!email.contains("@"))
                }
            }

            Section {
                Button("By continuing you agree to the Terms") { showTerms = true }
                    .font(.ui(.footnote))
            }
            }
            .listRowBackground(Color.surface).listRowSeparatorTint(Color.border)
        }
        .navigationTitle("\(role.label) sign-in")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { session.chosenRole = role }
        .sheet(isPresented: $showTerms) { TermsView() }
        .alert("Artist Sphere", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private func handleApple(_ result: Result<ASAuthorization, Error>) {
        switch result {
        case .success(let auth):
            guard let credential = auth.credential as? ASAuthorizationAppleIDCredential else { return }
            busy = true
            Task {
                defer { busy = false }
                do { try await session.signIn(apple: credential, nonce: nonce) } catch { self.error = error.localizedDescription }
            }
        case .failure(let e):
            if (e as? ASAuthorizationError)?.code != .canceled { error = e.localizedDescription }
        }
    }

    private func emailSignIn() async {
        busy = true
        defer { busy = false }
        do {
            try await session.signIn(email: email, password: password, create: creating)
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Artist Sphere's web pages (Firebase Hosting, `firebase/site/`). App Store Connect uses the same URLs.
enum Legal {
    static let privacy = URL(string: "https://artistsphere.app/privacy")!
    static let terms = URL(string: "https://artistsphere.app/terms")!
    static let support = URL(string: "https://artistsphere.app/support")!
}

/// The rules App Review expects for apps where people post profiles and message each other.
struct TermsView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Using Artist Sphere").font(.ui(.title2).bold())
                    Text("Artist Sphere connects artists and venues. By making an account you agree that:")
                    Label("You'll be honest about who you are, what you offer and what you pay.", systemImage: "checkmark.circle")
                    Label("No hateful, harassing, sexual, violent, illegal or spam content, in profiles, posts, comments, reviews, photos or messages. There's no tolerance for it.", systemImage: "checkmark.circle")
                    Label("Reviews are honest and about a gig that actually happened.", systemImage: "checkmark.circle")
                    Label("Bookings are agreements between the artist and the venue; Artist Sphere isn't a party to them. Payments in the Pay tab are processed by Stripe, and Artist Sphere never sees card or bank details.", systemImage: "checkmark.circle")
                    Label("You're at least 18.", systemImage: "checkmark.circle")
                    Label("Anyone can report or block a profile, post, comment, review or conversation. Reports are reviewed within 24 hours, and content or accounts that break these rules are removed.", systemImage: "checkmark.circle")
                    Label("Your profile, posts, comments, reviews and who you follow are public to other Artist Sphere users. Your gig tracker (gigs, money, miles) stays on your iPhone.", systemImage: "checkmark.circle")
                    Label("You can delete your account at any time in the Profile tab. Your profile, posts, comments, likes, follows and reviews are deleted with it.", systemImage: "checkmark.circle")
                    Divider()
                    Link("Full terms of use", destination: Legal.terms)
                    Link("Privacy policy", destination: Legal.privacy)
                    Link("Help and contact", destination: Legal.support)
                }
                .padding()
            }
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
