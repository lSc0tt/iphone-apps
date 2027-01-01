import AuthenticationServices
import CryptoKit
import FirebaseAppCheck
import FirebaseAuth
import FirebaseCore
import FirebaseFirestore
import FirebaseStorage
import Foundation
import UIKit

/// Firebase setup. The app needs GigBook/GoogleService-Info.plist (Firebase console → Project
/// settings → Your apps → iOS). Without it the gig tracker still builds, but sign-in shows an error.
enum Backend {
    static let isConfigured = Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist") != nil

    static func configure() {
        guard isConfigured, FirebaseApp.app() == nil else { return }
        // App Check proves requests come from the real Artist Sphere app on a real iPhone (App Attest),
        // so nobody can hit the Firebase project with a script. Must be set before configure().
        AppCheck.setAppCheckProviderFactory(ArtistSphereAppCheckFactory())
        FirebaseApp.configure()
    }

    static var db: Firestore { Firestore.firestore() }
}

/// App Attest on devices. The simulator can't attest, so it uses the debug provider (its token
/// is printed in the Xcode console and can be added under App Check → Manage debug tokens).
final class ArtistSphereAppCheckFactory: NSObject, AppCheckProviderFactory {
    func createProvider(with app: FirebaseApp) -> AppCheckProvider? {
        #if targetEnvironment(simulator)
        return AppCheckDebugProvider(app: app)
        #else
        return AppAttestProvider(app: app)
        #endif
    }
}

struct MarketError: LocalizedError {
    var message: String
    var errorDescription: String? { message }
    static let notConfigured = MarketError(message: "Artist Sphere's online features aren't set up in this build yet.")
}

/// Who's signed in, and as what.
@MainActor
final class Session: ObservableObject {
    enum State: Equatable {
        case loading
        case signedOut
        case ready(uid: String, role: Role)
    }

    @Published private(set) var state: State = .loading
    @Published private(set) var blocked: Set<String> = []
    /// A fan's own city (private, on users/{uid}), so Discover shows what's near them first. Artists
    /// and venues use the city on their public profile instead.
    @Published private(set) var city = ""
    /// Shown once, e.g. when someone signs in to an existing account of the other type.
    @Published var notice: String?
    /// The choice on the first screen, used when the account is new.
    @Published var chosenRole: Role? {
        didSet { UserDefaults.standard.set(chosenRole?.rawValue, forKey: "chosenRole") }
    }

    private var handle: AuthStateDidChangeListenerHandle?

    init() {
        chosenRole = UserDefaults.standard.string(forKey: "chosenRole").flatMap(Role.init(rawValue:))
        guard Backend.isConfigured else {
            state = .signedOut
            return
        }
        handle = Auth.auth().addStateDidChangeListener { [weak self] _, user in
            let uid = user?.uid
            Task { @MainActor in await self?.userChanged(uid) }
        }
    }

    var uid: String? {
        if case .ready(let uid, _) = state { return uid }
        return nil
    }

    var role: Role? {
        if case .ready(_, let role) = state { return role }
        return nil
    }

    var isAppleAccount: Bool {
        Auth.auth().currentUser?.providerData.contains { $0.providerID == "apple.com" } ?? false
    }

    private func userChanged(_ uid: String?) async {
        guard let uid else {
            state = .signedOut
            blocked = []
            city = ""
            return
        }
        state = .loading
        let ref = Backend.db.collection("users").document(uid)
        do {
            let snap = try await ref.getDocument()
            if let raw = snap.data()?["role"] as? String, let role = Role(rawValue: raw) {
                if let chosen = chosenRole, chosen != role {
                    notice = "This is a \(role.label.lowercased()) account, so Artist Sphere opened the \(role.label.lowercased()) side. Use a different Apple ID or email for a separate \(chosen.label.lowercased()) account."
                }
                blocked = Set(snap.data()?["blocked"] as? [String] ?? [])
                city = snap.data()?["city"] as? String ?? ""
                chosenRole = role
                state = .ready(uid: uid, role: role)
            } else if let role = chosenRole {
                try await ref.setData(["role": role.rawValue, "blocked": [String](), "createdAt": FieldValue.serverTimestamp()])
                state = .ready(uid: uid, role: role)
            } else {
                // Signed in without picking a side (shouldn't happen): go back and pick one.
                try? Auth.auth().signOut()
            }
        } catch {
            notice = "Couldn't load your account: \(error.localizedDescription)"
            try? Auth.auth().signOut()
        }
    }

    // MARK: Signing in

    func signIn(email: String, password: String, create: Bool) async throws {
        guard Backend.isConfigured else { throw MarketError.notConfigured }
        let e = email.trimmed
        if create {
            _ = try await Auth.auth().createUser(withEmail: e, password: password)
        } else {
            _ = try await Auth.auth().signIn(withEmail: e, password: password)
        }
    }

    func resetPassword(email: String) async throws {
        guard Backend.isConfigured else { throw MarketError.notConfigured }
        try await Auth.auth().sendPasswordReset(withEmail: email.trimmed)
    }

    /// Finishes Sign in with Apple. `nonce` is the raw nonce whose hash went into the request.
    func signIn(apple credential: ASAuthorizationAppleIDCredential, nonce: String) async throws {
        guard Backend.isConfigured else { throw MarketError.notConfigured }
        _ = try await Auth.auth().signIn(with: Self.firebaseCredential(apple: credential, nonce: nonce))
    }

    private static func firebaseCredential(apple c: ASAuthorizationAppleIDCredential, nonce: String) throws -> AuthCredential {
        guard let data = c.identityToken, let token = String(data: data, encoding: .utf8) else {
            throw MarketError(message: "Apple didn't return a sign-in token. Try again.")
        }
        return OAuthProvider.appleCredential(withIDToken: token, rawNonce: nonce, fullName: c.fullName)
    }

    func signOut() {
        Task {
            // Remove this phone from the account's push list first, while the rules still allow it.
            await Push.stop()
            try? Auth.auth().signOut()
        }
    }

    // MARK: Deleting the account (App Review requires this in the app)

    /// Email accounts confirm with their password; Apple accounts with a fresh Sign in with Apple,
    /// whose authorization code is used to revoke the app's Apple token, as Apple requires.
    func deleteAccount(password: String? = nil, apple: (ASAuthorizationAppleIDCredential, String)? = nil) async throws {
        guard let user = Auth.auth().currentUser, case .ready(let uid, let role) = state else { return }
        if let apple {
            let (credential, nonce) = apple
            _ = try await user.reauthenticate(with: Self.firebaseCredential(apple: credential, nonce: nonce))
            if let code = credential.authorizationCode.flatMap({ String(data: $0, encoding: .utf8) }) {
                // Needs the Apple provider's Services ID and key in the Firebase console; until then
                // this fails, and deleting the account should still go ahead.
                try? await Auth.auth().revokeToken(withAuthorizationCode: code)
            }
        } else if let password, let email = user.email {
            _ = try await user.reauthenticate(with: EmailAuthProvider.credential(withEmail: email, password: password))
        }
        if Market.photosEnabled {
            try? await Storage.storage().reference().child(Market.photoPath(uid)).delete()
            await Market.deleteAllPortfolioFiles(uid: uid)
        }
        // Posts, comments, likes, follows and reviews go too.
        await Social.deleteEverything(of: uid)
        // Messages I sent, my chats, and activity to or from me.
        await Connect.deleteEverything(of: uid)
        // Events: unsold ones go; ones with sales are cancelled (buyers' orders are kept for refunds).
        await Tickets.deleteAll()
        if let profiles = role.profileCollection {
            try await Backend.db.collection(profiles).document(uid).delete()
        } else {
            try? await Backend.db.collection("fans").document(uid).delete()
        }
        // Firestore doesn't delete subcollections with their document, so the push list goes first.
        await Push.forgetAll(uid: uid)
        await SavedModel.forgetAll(uid: uid)
        try await Backend.db.collection("users").document(uid).delete()
        try await user.delete()
        chosenRole = nil
    }

    /// A fan's city, for Discover. Up to 80 characters (firebase/firestore.rules).
    func setCity(_ value: String) async throws {
        guard let uid else { return }
        let v = String(value.trimmed.prefix(80))
        guard v != city else { return }
        try await Backend.db.collection("users").document(uid).updateData(["city": v])
        city = v
    }

    // MARK: Blocking

    func block(_ other: String) async throws {
        guard let uid else { return }
        try await Backend.db.collection("users").document(uid).updateData(["blocked": FieldValue.arrayUnion([other])])
        blocked.insert(other)
    }

    func unblock(_ other: String) async throws {
        guard let uid else { return }
        try await Backend.db.collection("users").document(uid).updateData(["blocked": FieldValue.arrayRemove([other])])
        blocked.remove(other)
    }
}

/// Sign in with Apple's nonce: a random string whose SHA-256 goes in the request.
enum Nonce {
    static func random(length: Int = 32) -> String {
        let chars = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._")
        var bytes = [UInt8](repeating: 0, count: length)
        _ = SecRandomCopyBytes(kSecRandomDefault, length, &bytes)
        return String(bytes.map { chars[Int($0) % chars.count] })
    }

    static func sha256(_ s: String) -> String {
        SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

/// Reads and writes for profiles, bookings, messages and reports.
enum Market {
    private static var db: Firestore { Backend.db }

    /// Photo and video uploads use Cloud Storage (Blaze plan, firebase/storage.rules deployed).
    static let photosEnabled = true

    static func photoPath(_ uid: String) -> String { "profiles/\(uid)/photo.jpg" }

    /// Encodes for Firestore, with `updatedAt` stamped by the server (the rules check it).
    private static func encode<T: Encodable>(_ value: T) throws -> [String: Any] {
        var data = try Firestore.Encoder().encode(value)
        data["updatedAt"] = FieldValue.serverTimestamp()
        return data
    }

    private static func decode<T: Decodable>(_ doc: DocumentSnapshot, as type: T.Type) -> T? {
        // .estimate: a write that hasn't reached the server yet still has a date.
        try? doc.data(as: T.self, with: .estimate)
    }

    // MARK: Profiles

    static func artist(_ uid: String) async throws -> ArtistProfile? {
        let snap = try await db.collection("artists").document(uid).getDocument()
        return snap.exists ? decode(snap, as: ArtistProfile.self) : nil
    }

    static func venue(_ uid: String) async throws -> VenueProfile? {
        let snap = try await db.collection("venues").document(uid).getDocument()
        return snap.exists ? decode(snap, as: VenueProfile.self) : nil
    }

    static func label(_ uid: String) async throws -> LabelProfile? {
        let snap = try await db.collection("labels").document(uid).getDocument()
        return snap.exists ? decode(snap, as: LabelProfile.self) : nil
    }

    static func save(_ l: LabelProfile, uid: String) async throws {
        try await db.collection("labels").document(uid).setData(encode(l.prepared(uid: uid)))
    }

    static func save(_ a: ArtistProfile, uid: String) async throws {
        try await db.collection("artists").document(uid).setData(encode(a.prepared(uid: uid)))
    }

    static func save(_ v: VenueProfile, uid: String) async throws {
        try await db.collection("venues").document(uid).setData(encode(v.prepared(uid: uid)))
    }

    /// Shrinks the profile photo to 1024 px and uploads it; returns its download URL.
    static func uploadPhoto(_ data: Data, uid: String) async throws -> String {
        try await uploadJPEG(data, path: photoPath(uid))
    }

    /// Storage rules turn away photos of 2 MB or more (firebase/storage.rules), with a "permission" error.
    static let maxPhotoBytes = 2 * 1024 * 1024 - 1024

    /// Shrinks a photo to `maxSide` px, uploads it as a JPEG to `path`, and returns its download URL.
    static func uploadJPEG(_ data: Data, path: String, maxSide: CGFloat = 1024) async throws -> String {
        guard let image = UIImage(data: data) else { throw MarketError(message: "That file isn't a photo Artist Sphere can read.") }
        let jpeg = try shrinkJPEG(image, maxSide: maxSide)
        let ref = Storage.storage().reference().child(path)
        let meta = StorageMetadata()
        meta.contentType = "image/jpeg"
        _ = try await ref.putDataAsync(jpeg, metadata: meta)
        return try await ref.downloadURL().absoluteString
    }

    /// `maxSide` in real pixels, then a JPEG under `maxPhotoBytes`. The renderer's scale is pinned to
    /// 1: by default it draws at the screen's scale (3x), which made "1600 px" photos 4800 px and
    /// often over 2 MB, so Storage refused them.
    static func shrinkJPEG(_ image: UIImage, maxSide: CGFloat) throws -> Data {
        let w = image.size.width * image.scale, h = image.size.height * image.scale
        let scale = min(1, maxSide / max(w, h))
        let size = CGSize(width: max(1, (w * scale).rounded()), height: max(1, (h * scale).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let small = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        for quality in [0.8, 0.65, 0.5] as [CGFloat] {
            if let jpeg = small.jpegData(compressionQuality: quality), jpeg.count < maxPhotoBytes { return jpeg }
        }
        throw MarketError(message: "That photo is too big to upload.")
    }

    /// Published artists, newest first, optionally of one genre. Further filtering is `ArtistSearch`.
    static func artists(genre: String?) async throws -> [ArtistProfile] {
        var q: Query = db.collection("artists").whereField("published", isEqualTo: true)
        if let genre { q = q.whereField("genres", arrayContainsAny: Genres.matching(genre)) }
        let snap = try await q.order(by: "updatedAt", descending: true).limit(to: 200).getDocuments()
        return snap.documents.compactMap { decode($0, as: ArtistProfile.self) }
    }

    // MARK: Bookings

    /// Live list of this user's bookings, most recently changed first.
    static func listenBookings(uid: String, role: Role, onChange: @escaping @MainActor ([Booking]) -> Void) -> ListenerRegistration {
        db.collection("bookings")
            .whereField(role == .artist ? "artistId" : "venueId", isEqualTo: uid)
            .order(by: "updatedAt", descending: true)
            .limit(to: 300)
            .addSnapshotListener { snap, _ in
                let list = snap?.documents.compactMap { decode($0, as: Booking.self) } ?? []
                Task { @MainActor in onChange(list) }
            }
    }

    static func request(_ booking: Booking, message: String) async throws {
        let ref = db.collection("bookings").document()
        var b = booking
        b.id = ref.documentID
        var data = try encode(b)
        data["createdAt"] = FieldValue.serverTimestamp()
        try await ref.setData(data)
        // A venue's request or an artist's pitch: the message is from whoever asked.
        if !message.trimmed.isEmpty { try await send(message, booking: b.id, from: b.lastBy) }
    }

    /// Accept, decline or cancel.
    static func answer(_ b: Booking, _ action: BookingAction, by uid: String) async throws {
        try await db.collection("bookings").document(b.id).updateData([
            "status": BookingRules.status(after: action).rawValue,
            "lastBy": uid,
            "updatedAt": FieldValue.serverTimestamp(),
        ])
    }

    static func counter(_ b: Booking, date: Date, loadIn: Date?, setMinutes: Int, offer: Double, by uid: String) async throws {
        try await db.collection("bookings").document(b.id).updateData([
            "status": BookingStatus.countered.rawValue,
            "lastBy": uid,
            "date": Timestamp(date: date),
            "loadIn": loadIn.map { Timestamp(date: $0) as Any } ?? FieldValue.delete(),
            "setMinutes": setMinutes,
            "offer": offer,
            "updatedAt": FieldValue.serverTimestamp(),
        ])
    }

    // MARK: Messages

    static func listenMessages(booking: String, onChange: @escaping @MainActor ([Message]) -> Void) -> ListenerRegistration {
        db.collection("bookings").document(booking).collection("messages")
            .order(by: "at")
            .limit(toLast: 500)
            .addSnapshotListener { snap, _ in
                let list = snap?.documents.compactMap { decode($0, as: Message.self) } ?? []
                Task { @MainActor in onChange(list) }
            }
    }

    static func send(_ text: String, booking: String, from uid: String) async throws {
        let ref = db.collection("bookings").document(booking).collection("messages").document()
        try await ref.setData([
            "id": ref.documentID,
            "from": uid,
            "text": String(text.trimmed.prefix(Message.maxLength)),
            "at": FieldValue.serverTimestamp(),
        ])
    }

    // MARK: Reports (App Review requires a way to report people; read them in the Firebase console)

    static func report(_ target: String, kind: String, reason: String, by uid: String) async throws {
        try await db.collection("reports").addDocument(data: [
            "reporter": uid,
            "target": target,
            "kind": kind,
            "reason": String(reason.trimmed.prefix(1000)),
            "at": FieldValue.serverTimestamp(),
        ])
    }
}
