import Foundation
import Security
import StoreKit
import SwiftUI

private actor EntitlementVault {
    private let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.hgsldswk.tandemslide.trial",
        kSecAttrAccount as String: "paid-first-open"
    ]

    func load(now: Date) -> Entitlement {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        if SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
           let bytes = result as? Data, let entitlement = try? JSONDecoder().decode(Entitlement.self, from: bytes) {
            return entitlement
        }
        let entitlement = Entitlement(firstOpen: now)
        save(entitlement)
        return entitlement
    }

    func save(_ value: Entitlement) {
        var dates = value
        dates.purchasedPro = false
        guard let bytes = try? JSONEncoder().encode(dates) else { return }
        let attributes = [kSecValueData as String: bytes]
        if SecItemUpdate(query as CFDictionary, attributes as CFDictionary) == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = bytes
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(item as CFDictionary, nil)
        }
    }
}

@MainActor
final class Purchases: ObservableObject {
    static let shared = Purchases()

    func hasPro(at now: Date) -> Bool { entitlement?.hasPro(at: now) ?? Launch.isFree }

    @Published private(set) var entitlement: Entitlement?
    @Published private(set) var product: Product?
    @Published private(set) var loadingPrice = false
    @Published private(set) var busy = false
    @Published var message: LocalizedStringKey?

    let proID = Bundle.main.object(forInfoDictionaryKey: "TandemSlideProProductID") as? String ?? "com.hgsldswk.tandemslide.pro"
    private let legacyTrialID = Bundle.main.object(forInfoDictionaryKey: "TandemSlideTrialProductID") as? String ?? "com.hgsldswk.tandemslide.trial"
    private let vault = EntitlementVault()
    private var listener: Task<Void, Never>?
    private var revision = 0
    private var testMode = false

    deinit { listener?.cancel() }

    func start(now: Date, testing: Bool, testPro: Bool, testLegacy: Bool) async {
        testMode = testing
        if testing {
            entitlement = Entitlement(firstOpen: now, purchasedPro: testPro,
                                      trialDays: testLegacy ? Entitlement.legacyTrialDays : 0)
            return
        }
        var saved = await vault.load(now: now)
        if !Launch.isFree && saved.trialDays > 0 && saved.proStartedAt == nil && saved.trialClaimedAt == nil {
            saved.proStartedAt = now
            await vault.save(saved)
        }
        entitlement = saved
        guard !Launch.isFree else { return }
        await refresh()
        listener = Task { [weak self] in
            for await result in StoreKit.Transaction.updates {
                guard !Task.isCancelled else { return }
                if case .verified(let transaction) = result,
                   self?.proID == transaction.productID || self?.legacyTrialID == transaction.productID {
                    await self?.apply(transaction)
                }
            }
        }
    }

    func refresh() async {
        guard !testMode, !Launch.isFree else { return }
        revision += 1
        let stamp = revision
        var pro = false
        var trial: Date?
        for await result in StoreKit.Transaction.currentEntitlements {
            guard case .verified(let transaction) = result, transaction.revocationDate == nil else { continue }
            if transaction.productID == proID { pro = true }
            if transaction.productID == legacyTrialID {
                let original = transaction.originalPurchaseDate
                trial = min(trial ?? original, original)
            }
        }
        guard revision == stamp, var value = entitlement else { return }
        value.purchasedPro = pro
        if let trial { value.restoreLegacyTrial(originalPurchaseDate: trial) }
        let hadLegacyChange = value.trialClaimedAt != entitlement?.trialClaimedAt
        entitlement = value
        if hadLegacyChange { await vault.save(value) }
    }

    func loadPrice() async {
        guard !testMode, !Launch.isFree, product == nil, !loadingPrice else { return }
        loadingPrice = true
        defer { loadingPrice = false }
        do { product = try await Product.products(for: [proID]).first }
        catch is CancellationError { }
        catch { message = "Couldn’t load the price. Check your connection and try again." }
    }

    func purchasePro() async {
        guard !busy, let product, product.id == proID else { return }
        busy = true
        defer { busy = false }
        do {
            switch try await product.purchase() {
            case .success(.verified(let transaction)): await apply(transaction)
            case .success(.unverified): message = "The App Store couldn’t verify this purchase."
            case .pending: message = "Purchase is pending approval."
            case .userCancelled: break
            @unknown default: message = "The App Store couldn’t verify this purchase."
            }
        } catch { message = "Purchase didn’t go through. Please try again." }
    }

    func restore() async {
        guard !busy, !Launch.isFree else { return }
        busy = true
        defer { busy = false }
        if testMode {
            var value = entitlement ?? Entitlement()
            value.purchasedPro = true
            entitlement = value
            return
        }
        do {
            try await AppStore.sync()
            await refresh()
            if entitlement?.purchasedPro != true {
                message = entitlement?.trialClaimedAt != nil
                    ? "Purchases restored." : "No previous purchase found for this Apple ID."
            }
        } catch { message = "Couldn’t restore. Please try again." }
    }

    private func apply(_ transaction: StoreKit.Transaction) async {
        revision += 1
        if var value = entitlement, transaction.revocationDate == nil {
            if transaction.productID == proID { value.purchasedPro = true }
            if transaction.productID == legacyTrialID {
                value.restoreLegacyTrial(originalPurchaseDate: transaction.originalPurchaseDate)
            }
            entitlement = value
            await vault.save(value)
        }
        await transaction.finish()
        await refresh()
    }
}

