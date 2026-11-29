import Foundation

struct Entitlement: Codable, Equatable {
    static let legacyTrialDays = 30

    var firstOpen: Date
    var proStartedAt: Date?
    var trialClaimedAt: Date?
    var purchasedPro: Bool
    var trialDays: Int

    init(firstOpen: Date = Date(), purchasedPro: Bool = false, trialDays: Int = 0) {
        self.firstOpen = firstOpen
        self.purchasedPro = purchasedPro
        self.trialDays = trialDays
    }

    enum CodingKeys: String, CodingKey { case firstOpen, proStartedAt, trialClaimedAt, purchasedPro, trialDays }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        firstOpen = try container.decode(Date.self, forKey: .firstOpen)
        proStartedAt = try container.decodeIfPresent(Date.self, forKey: .proStartedAt)
        trialClaimedAt = try container.decodeIfPresent(Date.self, forKey: .trialClaimedAt)
        purchasedPro = try container.decodeIfPresent(Bool.self, forKey: .purchasedPro) ?? false
        trialDays = try container.decodeIfPresent(Int.self, forKey: .trialDays) ?? Self.legacyTrialDays
    }

    var trialStart: Date {
        let firstPaidOpen = proStartedAt ?? firstOpen
        return min(firstPaidOpen, trialClaimedAt ?? firstPaidOpen)
    }
    var trialEnd: Date { trialStart.addingTimeInterval(Double(trialDays) * 86_400) }

    func hasPro(at now: Date, free: Bool = Launch.isFree) -> Bool {
        free || purchasedPro || (trialDays > 0 && now >= trialStart && now < trialEnd)
    }

    func remainingDays(at now: Date) -> Int {
        guard trialDays > 0, now >= trialStart, now < trialEnd else { return 0 }
        return Int(ceil(trialEnd.timeIntervalSince(now) / 86_400))
    }

    mutating func restoreLegacyTrial(originalPurchaseDate: Date) {
        trialDays = Self.legacyTrialDays
        trialClaimedAt = min(trialClaimedAt ?? originalPurchaseDate, originalPurchaseDate)
    }
}
