import FirebaseFirestore
import FirebaseFunctions
import Foundation
import StripeCore
import StripePaymentSheet
import UIKit

/// Payments through Stripe Connect. The logic and the Firestore layout are in
/// GigBook/Logic/Payments.swift; the Stripe calls happen in firebase/functions/payments.js, which
/// holds the secret key. The app only ever sees a payment's one-time client secret and Stripe's
/// publishable key, both handed out by the Cloud Function.
enum Pay {
    private static var db: Firestore { Backend.db }
    private static var functions: Functions { Functions.functions(region: "us-central1") }

    /// Apple Pay in the payment sheet. The merchant ID must match the Apple Pay entitlement in
    /// project.yml and have Stripe's payment processing certificate (README → Payments).
    static let applePayMerchantId: String? = "merchant.com.loganscott.gigbook"

    private static func call(_ name: String, _ data: [String: Any] = [:]) async throws -> [String: Any] {
        guard Backend.isConfigured else { throw MarketError.notConfigured }
        do {
            return try await functions.httpsCallable(name).call(data).data as? [String: Any] ?? [:]
        } catch let e as NSError where e.domain == FunctionsErrorDomain {
            // The functions' messages are written for people ("Ask them to set up payouts").
            if e.code == FunctionsErrorCode.unavailable.rawValue || e.code == FunctionsErrorCode.internal.rawValue {
                throw MarketError(message: "Payments aren't reachable right now. Check your connection and try again.")
            }
            throw MarketError(message: e.localizedDescription)
        }
    }

    private static func decode<T: Decodable>(_ doc: DocumentSnapshot, as type: T.Type) -> T? {
        try? doc.data(as: T.self, with: .estimate)
    }

    // MARK: Getting paid

    /// Stripe's sign-up page for this user's payout account (made the first time).
    static func setupLink() async throws -> URL {
        guard let s = try await call("payoutsSetup")["url"] as? String, let url = URL(string: s) else {
            throw MarketError(message: "Stripe didn't return a sign-up link. Try again.")
        }
        return url
    }

    /// Asks Stripe where the account stands and saves it to payouts/{uid}.
    @discardableResult
    static func refreshPayouts() async throws -> PayoutAccount {
        let d = try await call("payoutsStatus")
        return PayoutAccount(accountId: d["accountId"] as? String ?? "",
                             ready: d["ready"] as? Bool ?? false,
                             detailsSubmitted: d["detailsSubmitted"] as? Bool ?? false)
    }

    /// A one-time link into the user's Stripe dashboard (balance, payouts, bank, tax forms).
    static func dashboardLink() async throws -> URL {
        guard let s = try await call("payoutsDashboard")["url"] as? String, let url = URL(string: s) else {
            throw MarketError(message: "Couldn't open your payouts. Try again.")
        }
        return url
    }

    static func listenPayout(uid: String, onChange: @escaping @MainActor (PayoutAccount?) -> Void) -> ListenerRegistration {
        db.collection("payouts").document(uid).addSnapshotListener { snap, _ in
            let p = snap.flatMap { $0.exists ? decode($0, as: PayoutAccount.self) : nil }
            Task { @MainActor in onChange(p) }
        }
    }

    /// Whether `uid` has finished setting up payouts. A hint for the screen; the server checks again.
    static func canBePaid(_ uid: String) async -> Bool {
        let snap = try? await db.collection("payouts").document(uid).getDocument()
        return snap?.data()?["ready"] as? Bool ?? false
    }

    // MARK: Paying

    /// Starts a payment and shows Stripe's payment sheet. True if the payment went through (for a
    /// bank payment: was sent; it clears in up to 4 business days).
    @MainActor
    static func pay(to: String, cents: Int, note: String, bookingId: String, method: PayMethod) async throws -> Bool {
        if let problem = PayMath.problem(cents, method: method) { throw MarketError(message: problem) }
        let d = try await call("paymentsCreate", [
            "to": to,
            "amount": cents,
            "note": String(note.trimmed.prefix(Payment.noteLength)),
            "bookingId": bookingId,
            "method": method.rawValue,
        ])
        guard let id = d["id"] as? String, let secret = d["clientSecret"] as? String,
              let key = d["publishableKey"] as? String, !key.isEmpty else {
            throw MarketError(message: "Payments aren't set up on the server yet.")
        }

        var config = PaymentSheet.Configuration()
        config.merchantDisplayName = "Artist Sphere"
        config.apiClient = STPAPIClient(publishableKey: key)
        config.returnURL = "artistsphere://stripe-redirect"
        // Bank payments (ACH) confirm days later; the server only allows the method the payer picked.
        config.allowsDelayedPaymentMethods = method == .bank
        if let merchant = applePayMerchantId {
            config.applePay = .init(merchantId: merchant, merchantCountryCode: "US")
        }
        let sheet = PaymentSheet(paymentIntentClientSecret: secret, configuration: config)

        guard let presenter = UIApplication.shared.topViewController else {
            throw MarketError(message: "Couldn't open the payment screen.")
        }
        let result: PaymentSheetResult = await withCheckedContinuation { done in
            sheet.present(from: presenter) { done.resume(returning: $0) }
        }
        // Update the list now rather than waiting for Stripe's webhook. Best effort: the webhook
        // records it either way.
        _ = try? await call("paymentsConfirm", ["id": id])
        switch result {
        case .completed: return true
        case .canceled: return false
        case .failed(let error): throw MarketError(message: error.localizedDescription)
        }
    }

    static func listenPayments(uid: String, onChange: @escaping @MainActor ([Payment]) -> Void) -> ListenerRegistration {
        db.collection("payments")
            .whereField("participants", arrayContains: uid)
            .order(by: "createdAt", descending: true)
            .limit(to: 300)
            .addSnapshotListener { snap, _ in
                let list = snap?.documents.compactMap { decode($0, as: Payment.self) } ?? []
                Task { @MainActor in onChange(list) }
            }
    }

    /// Links back from Stripe: artistsphere://payouts/done, artistsphere://payouts/refresh, artistsphere://stripe-redirect.
    static func handle(_ url: URL) -> Bool {
        StripeAPI.handleURLCallback(with: url)
    }
}

/// The signed-in user's payments and payout account, kept live.
@MainActor
final class PayModel: ObservableObject {
    @Published private(set) var payments: [Payment] = []
    @Published private(set) var payout: PayoutAccount?
    @Published private(set) var loaded = false
    private var paymentsListener: ListenerRegistration?
    private var payoutListener: ListenerRegistration?
    private var uid = ""

    func start(uid: String) {
        guard self.uid != uid else { return }
        stop()
        self.uid = uid
        // Published only when something changed: every publish redraws the tab bar and the Pay
        // screen, and a redraw while a screen is opening can leave a blank screen pushed.
        paymentsListener = Pay.listenPayments(uid: uid) { [weak self] list in
            guard let self else { return }
            if payments != list { payments = list }
            if !loaded { loaded = true }
        }
        payoutListener = Pay.listenPayout(uid: uid) { [weak self] p in
            guard let self, payout != p else { return }
            payout = p
        }
    }

    func stop() {
        paymentsListener?.remove()
        payoutListener?.remove()
        paymentsListener = nil
        payoutListener = nil
        uid = ""
        payments = []
        payout = nil
        loaded = false
    }

    var stage: PayoutAccount.Stage { payout?.stage ?? .none }

    func visible(blocked: Set<String>) -> [Payment] { PaymentList.visible(payments, me: uid, blocked: blocked) }

    func forBooking(_ id: String) -> [Payment] {
        PaymentList.visible(payments, me: uid, blocked: []).filter { $0.bookingId == id }
    }
}

extension UIApplication {
    /// The view controller on top, to present Stripe's sheet over whatever is showing.
    var topViewController: UIViewController? {
        let window = connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first { $0.isKeyWindow }
        var top = window?.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }
}
