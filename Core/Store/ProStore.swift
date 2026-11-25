import StoreKit
import SwiftUI

/// One "Pro" in-app purchase (a non-consumable), with StoreKit 2. Make the product in App Store
/// Connect → the app → Monetization → In-App Purchases, with the same product ID.
@MainActor
final class ProStore: ObservableObject {
    let productID: String
    @Published private(set) var isPro: Bool
    @Published private(set) var product: Product?
    @Published private(set) var busy = false
    @Published var message: String?

    private var updates: Task<Void, Never>?
    private var cacheKey: String { "pro." + productID }

    init(productID: String) {
        self.productID = productID
        isPro = UserDefaults.standard.bool(forKey: "pro." + productID)
        updates = Task { [weak self] in
            for await result in StoreKit.Transaction.updates {
                await self?.handle(result)
            }
        }
        Task { await refresh() }
    }

    deinit { updates?.cancel() }

    var price: String { product?.displayPrice ?? "" }

    func refresh() async {
        if product == nil {
            product = try? await Product.products(for: [productID]).first
        }
        var owned = false
        for await result in StoreKit.Transaction.currentEntitlements {
            if case .verified(let t) = result, t.productID == productID, t.revocationDate == nil { owned = true }
        }
        setPro(owned)
    }

    func buy() async {
        if product == nil { await refresh() }
        guard let product else {
            message = "The App Store isn't reachable right now. Try again in a moment."
            return
        }
        busy = true
        defer { busy = false }
        do {
            switch try await product.purchase() {
            case .success(let result): await handle(result)
            case .pending: message = "Your purchase is waiting for approval."
            case .userCancelled: break
            @unknown default: break
            }
        } catch {
            message = error.localizedDescription
        }
    }

    func restore() async {
        busy = true
        defer { busy = false }
        do { try await AppStore.sync() } catch { message = error.localizedDescription }
        await refresh()
        if !isPro && message == nil { message = "No earlier purchase was found for this Apple ID." }
    }

    private func handle(_ result: VerificationResult<StoreKit.Transaction>) async {
        guard case .verified(let t) = result else { return }
        if t.productID == productID { setPro(t.revocationDate == nil) }
        await t.finish()
    }

    private func setPro(_ on: Bool) {
        isPro = on
        UserDefaults.standard.set(on, forKey: cacheKey)
    }
}

/// The upgrade screen: what Pro adds, the price, Buy and Restore (App Review asks for Restore).
struct ProSheet: View {
    @ObservedObject var store: ProStore
    let appName: String
    let features: [String]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 20) {
                Text("\(appName) Pro").font(.largeTitle.bold())
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(features, id: \.self) { f in
                        Label(f, systemImage: "checkmark.circle.fill")
                            .symbolRenderingMode(.hierarchical)
                    }
                }
                Text("One purchase, yours for good. No subscription.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Spacer()
                if store.isPro {
                    Label("You have Pro. Thank you!", systemImage: "star.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                } else {
                    Button {
                        Task { await store.buy() }
                    } label: {
                        Text(store.price.isEmpty ? "Unlock Pro" : "Unlock Pro for \(store.price)")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(store.busy)
                    Button("Restore purchase") { Task { await store.restore() } }
                        .frame(maxWidth: .infinity)
                        .disabled(store.busy)
                }
            }
            .padding()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
            .alert("App Store", isPresented: Binding(get: { store.message != nil }, set: { if !$0 { store.message = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(store.message ?? "")
            }
            .onChange(of: store.isPro) { _, pro in
                if pro { dismiss() }
            }
        }
    }
}
