import Foundation
import StoreKit

enum PlanTier: Int, Comparable {
    case free = 0, plus = 1, pro = 2
    static func < (a: PlanTier, b: PlanTier) -> Bool { a.rawValue < b.rawValue }
}

@MainActor
final class SubscriptionService: ObservableObject {
    static let plusMonthly = "com.sultan509.scanova.plus.monthly"
    static let plusYearly = "com.sultan509.scanova.plus.yearly"
    static let proMonthly = "com.sultan509.scanova.pro.monthly"
    static let proYearly = "com.sultan509.scanova.pro.yearly"
    static let allIDs = [plusMonthly, plusYearly, proMonthly, proYearly]

    @Published var products: [Product] = []
    @Published var tier: PlanTier = .free
    @Published var lastError: String?

    private var updatesTask: Task<Void, Never>?

    init() {
        updatesTask = Task { [weak self] in
            for await update in Transaction.updates {
                if case .verified(let transaction) = update {
                    await transaction.finish()
                    await self?.refreshEntitlements()
                }
            }
        }
        Task { await load(); await refreshEntitlements() }
    }

    func load() async {
        do { products = try await Product.products(for: Self.allIDs)
                .sorted { $0.price < $1.price } }
        catch { lastError = error.localizedDescription }
    }

    func product(_ id: String) -> Product? { products.first { $0.id == id } }

    func purchase(_ product: Product) async -> Bool {
        do {
            let result = try await product.purchase()
            switch result {
            case .success(let verification):
                if case .verified(let transaction) = verification {
                    await transaction.finish()
                    await refreshEntitlements()
                    return true
                }
                return false
            case .userCancelled, .pending:
                return false
            @unknown default:
                return false
            }
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    func restore() async {
        try? await AppStore.sync()
        await refreshEntitlements()
    }

    func refreshEntitlements() async {
        var best: PlanTier = .free
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result else { continue }
            if transaction.revocationDate != nil { continue }
            if let expiry = transaction.expirationDate, expiry < Date() { continue }
            switch transaction.productID {
            case Self.proMonthly, Self.proYearly: best = max(best, .pro)
            case Self.plusMonthly, Self.plusYearly: best = max(best, .plus)
            default: break
            }
        }
        tier = best
    }

    // Free-tier monthly scan allowance.
    var scansThisMonth: Int {
        let key = "scanova.scans.\(Calendar.current.component(.year, from: Date()))-\(Calendar.current.component(.month, from: Date()))"
        return UserDefaults.standard.integer(forKey: key)
    }
    func recordScan() {
        let key = "scanova.scans.\(Calendar.current.component(.year, from: Date()))-\(Calendar.current.component(.month, from: Date()))"
        UserDefaults.standard.set(scansThisMonth + 1, forKey: key)
    }
    var canScan: Bool { tier >= .plus || scansThisMonth < 20 }
    func requires(_ needed: PlanTier) -> Bool { tier >= needed }
}
