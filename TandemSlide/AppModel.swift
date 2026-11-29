import SwiftUI
import UIKit

struct ShareItems: Identifiable {
    let id = UUID()
    let items: [Any]
}

enum Tab: Hashable { case weigh, history, rig }

@MainActor
final class AppModel: ObservableObject {
    @Published var library = Library() { didSet { if library != oldValue { persist() } } }
    @Published var tab: Tab = .weigh
    @Published var steer = "" { didSet { if steer != oldValue { calculationPreviews = [] } } }
    @Published var drive = "" { didSet { if drive != oldValue { calculationPreviews = [] } } }
    @Published var trailer = "" { didSet { if trailer != oldValue { calculationPreviews = [] } } }
    @Published var reweighing: Weigh?
    @Published var share: ShareItems?
    @Published var showPaywall = false
    @Published private(set) var showsWelcomePaywall = false
    @Published private(set) var ready = false
    @Published var showPreviewPrompt = false
    @Published var showMilestone = false
    @Published var toast: String?
    @Published var reviewSignal = 0
    @Published var now = Date()

    let testing: Bool
    let purchases = Purchases.shared
    private let url: URL
    private let arguments: [String]
    private let hadLegacyLibrary: Bool
    private var starting = false
    private var previewFeature: PremiumFeature?
    private var pendingPreview: (@MainActor () async -> Bool)?
    private var previewsInFlight: Set<PremiumFeature> = []
    private var calculationPreviews: Set<PremiumFeature> = []
    private var toastTask: Task<Void, Never>?
    private var savedLibrary = false

    init(arguments: [String] = ProcessInfo.processInfo.arguments) {
        self.arguments = arguments
        testing = Launch.has("-ui-testing", in: arguments)
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                 appropriateFor: nil, create: true)) ?? FileManager.default.temporaryDirectory
        url = base.appendingPathComponent(testing ? "tandemslide-ui-\(Launch.value("-data-id", in: arguments) ?? "x").json" : "tandemslide.json")
        if testing && Launch.has("-reset", in: arguments) { try? FileManager.default.removeItem(at: url) }
        if let data = try? Data(contentsOf: url), var saved = try? JSONDecoder().decode(Library.self, from: data) {
            hadLegacyLibrary = saved.preserveLegacyHistory()
            library = saved
        } else {
            hadLegacyLibrary = false
        }
        if testing, let fixture = Launch.value("-fixture", in: arguments) { Fixtures.apply(fixture, to: self) }
        now = Date()
    }

    func start() async {
        guard !starting else { return }
        starting = true
        await purchases.start(now: Date(), testing: testing,
                              testPro: Launch.has("-test-pro", in: arguments),
                              testLegacy: Launch.has("-test-legacy", in: arguments))
        now = Date()
        let explicitPaywall = testing && Launch.has("-paywall", in: arguments)
        let runWelcome = !testing || Launch.has("-test-welcome-paywall", in: arguments)
        let legacyInstall = hadLegacyLibrary || (purchases.entitlement?.trialDays ?? 0) > 0
        if runWelcome && !explicitPaywall && !legacyInstall && !hasPro && library.didShowWelcomePaywall != true
            && !Launch.has("-skip-welcome-paywall", in: arguments) {
            library.didShowWelcomePaywall = true
            showsWelcomePaywall = true
        }
        ready = true
        if explicitPaywall { showPaywall = true }
    }

    func closeWelcomePaywall() { showsWelcomePaywall = false }

    func requestPremium(_ feature: PremiumFeature, perform: @escaping @MainActor () async -> Bool) {
        guard pendingPreview == nil, !previewsInFlight.contains(feature) else { return }
        if hasPro {
            Task { _ = await perform() }
            return
        }
        guard library.hasPreview(feature) else { showPaywall = true; return }
        pendingPreview = perform
        previewFeature = feature
        showPreviewPrompt = true
    }

    func resolvePreview(accepted: Bool) {
        guard let feature = previewFeature, let perform = pendingPreview else { return }
        pendingPreview = nil
        previewFeature = nil
        guard accepted else { return }
        previewsInFlight.insert(feature)
        Task {
            defer { previewsInFlight.remove(feature) }
            if await perform(), !hasPro { library.usePreview(feature) }
        }
    }

    private func persist() {
        do {
            let data = try JSONEncoder().encode(library)
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            savedLibrary = true
        } catch { savedLibrary = false }
    }

    var hasPro: Bool { purchases.hasPro(at: Date()) }
    var unit: WeightUnit { library.unit }
    var rig: Rig { library.rig }
    var calibration: Calibration { library.calibration(for: rig) }
    var rates: Rates { usesCalibration ? calibration.rates : rig.rates }
    var usesCalibration: Bool { hasPro || calculationPreviews.contains(.calibration) }
    var usesKPRA: Bool { hasPro || calculationPreviews.contains(.kpra) }
    var usesFifthWheel: Bool { hasPro || calculationPreviews.contains(.fifthWheel) }

    func previewCalculation(_ feature: PremiumFeature) {
        guard canPreviewCalculation(feature) else { return }
        requestPremium(feature) { [weak self] in
            guard let self, self.canPreviewCalculation(feature) else { return false }
            self.calculationPreviews.insert(feature)
            return true
        }
    }

    private func canPreviewCalculation(_ feature: PremiumFeature) -> Bool {
        guard let reading, !rig.limits.isLegal(reading), reading.gross <= rig.limits.gross else { return false }
        switch feature {
        case .calibration: return !usesCalibration && calibration.samples > 0
        case .kpra: return !usesKPRA && rig.rearRoom != nil
        case .fifthWheel: return !usesFifthWheel
        default: return false
        }
    }

    func parse(_ text: String) -> Double? {
        let digits = text.filter { $0.isNumber || $0 == "." }
        guard let value = Double(digits), value > 0, value < 200_000 else { return nil }
        return unit.store(value)
    }

    var reading: Axles? {
        guard let s = parse(steer), let d = parse(drive), let t = parse(trailer) else { return nil }
        return Axles(steer: s, drive: d, trailer: t)
    }

    var advice: Advice? {
        reading.map { AxleMath.solve($0, limits: rig.limits, rates: rates,
                                    rearRoom: usesKPRA ? rig.rearRoom : nil, allowFifthWheel: usesFifthWheel) }
    }

    func recordCalculation() {
        guard !testing, advice != nil else { return }
        library.coreReviewProgress = .recording(library.coreReviewProgress)
        if savedLibrary { CoreReview.shared.record(library.coreReviewProgress) }
    }

    func clear() {
        steer = ""; drive = ""; trailer = ""
    }

    func notify(_ text: String) {
        toast = text
        toastTask?.cancel()
        toastTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            if !Task.isCancelled { self.toast = nil }
        }
    }


    func startReweigh() {
        guard let reading, let advice else { return }
        guard hasPro || library.canAddFreeWeigh else { showPaywall = true; return }
        let weigh = Weigh(rigID: rig.id, before: reading, moved: advice.move ?? Move(), predicted: advice.predicted)
        library.weighs.insert(weigh, at: 0)
        reweighing = weigh
    }

    func saveReweigh(_ weigh: Weigh, after: Axles, place: String) {
        guard let i = library.weighs.firstIndex(where: { $0.id == weigh.id }),
              let savedRig = library.rigs.first(where: { $0.id == weigh.rigID }) else { return }
        let wasLogged = library.weighs[i].after != nil
        let wasLegal = library.weighs[i].after.map { savedRig.limits.isLegal($0) } ?? false
        let legal = savedRig.limits.isLegal(after)
        var next = library
        next.weighs[i].after = after
        next.weighs[i].place = String(place.prefix(40))
        if legal != wasLegal { next.milestones.firstTryLegal = max(0, next.milestones.firstTryLegal + (legal ? 1 : -1)) }
        if library.weighs[i].after != after { calculationPreviews.remove(.calibration) }
        library = next
        ReweighReminders.cancel(weigh.id)
        reweighing = nil
        notify(legal ? "Re-weigh logged — all axles legal" : "Re-weigh logged")
        guard !wasLogged else { return }
        clear()
        if library.milestones.firstTryLegal >= 10 && !library.milestones.shownTen {
            library.milestones.shownTen = true
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 700_000_000)
                self.showMilestone = true
            }
        }
        if legal && !testing { reviewSignal += 1 }
    }

    func requestLegalReweighReview(_ request: () -> Void) {
        var next = library.review
        guard CoreReview.shared.attempt(ifEligible: { next.shouldAsk(legalReweighs: library.legalReweighs(for: rig)) }, request) else { return }
        library.review = next
    }

    func deleteWeigh(_ id: UUID) {
        calculationPreviews.remove(.calibration)
        library.weighs.removeAll { $0.id == id }
        ReweighReminders.cancel(id)
    }

    func remindToReweigh(_ weigh: Weigh, multiple: Bool) {
        let schedule: @MainActor () async -> Bool = { [weak self] in
            guard let self, self.library.weighs.contains(where: { $0.id == weigh.id && $0.after == nil }) else { return false }
            guard await ReweighReminders.schedule(weigh.id, multiple: multiple) else {
                self.notify(String(localized: "Couldn’t set the reminder. Check notification permissions."))
                return false
            }
            guard self.library.weighs.contains(where: { $0.id == weigh.id && $0.after == nil }) else {
                ReweighReminders.cancel(weigh.id)
                return false
            }
            self.notify(String(localized: "Re-weigh reminder scheduled"))
            return true
        }
        if multiple {
            requestPremium(.reweighReminders, perform: schedule)
        } else {
            Task { _ = await schedule() }
        }
    }

    func setTheme(_ theme: AppTheme) {
        guard (library.theme ?? .amber) != theme else { return }
        if theme == .amber {
            library.theme = theme
            return
        }
        requestPremium(.theme) { [weak self] in
            guard let self else { return false }
            self.library.theme = theme
            return true
        }
    }


    func addRig() {
        guard hasPro else { showPaywall = true; return }
        var rig = Rig()
        rig.tractor = "Tractor \(library.rigs.count + 1)"
        library.rigs.append(rig)
        library.currentRig = rig.id
    }

    func select(_ rig: Rig) {
        if rig.id != library.rig.id { calculationPreviews = [] }
        library.currentRig = rig.id
    }

    func updateRig(_ change: (inout Rig) -> Void) {
        var rig = library.rig
        change(&rig)
        if rig != library.rig { calculationPreviews = [] }
        library.rig = rig
    }

    func setUnit(_ unit: WeightUnit) {
        if library.unit != unit { calculationPreviews = [] }
        library.unit = unit
    }


    func shareResult(_ image: UIImage) {
        share = ShareItems(items: [image, "Scale ticket to legal with Tandem Slide Calc #TruckerTips #SlideYourTandems"])
    }

    func copyTrailerCode() {
        requestPremium(.copyTrailer) { [weak self] in
            guard let self else { return false }
            UIPasteboard.general.string = "Our trailer settings for Tandem Slide Calc:\n" + TrailerCode.make(self.rig, calibrated: self.rates)
            self.notify("Trailer code copied")
            return true
        }
    }

    func importTrailerCode(_ text: String?) {
        requestPremium(.importTrailer) { [weak self] in
            guard let self else { return false }
            guard let text, let payload = TrailerCode.decode(text) else {
                self.notify("No trailer code found on the clipboard")
                return false
            }
            self.updateRig { TrailerCode.apply(payload, to: &$0) }
            self.notify("Imported \(payload.trailer): \(Int(payload.perHole)) lb/hole")
            return true
        }
    }

    func exportCSV() {
        requestPremium(.csv) { [weak self] in self?.prepareCSV() ?? false }
    }

    private func prepareCSV() -> Bool {
        let text = CSVExport.make(library.weighs, rigs: library.rigs, unit: unit)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Scale history.csv")
        do {
            try Data(text.utf8).write(to: file, options: .atomic)
            share = ShareItems(items: [file])
            return true
        } catch {
            notify("Export failed")
            return false
        }
    }
}

enum Fixtures {
    @MainActor
    static func apply(_ name: String, to model: AppModel) {
        var lib = Library()
        lib.rigs[0].tractor = "Pete 579"
        lib.rigs[0].trailer = "Utility 53′"
        lib.rigs[0].rearRoom = 6
        let id = lib.rigs[0].id
        let day: TimeInterval = 86_400
        let samples: [(String, Double, Axles, Move, Axles)] = [
            ("Joplin, MO", 1, Axles(steer: 11_450, drive: 35_100, trailer: 32_400), Move(holes: 5, notches: 0),
             Axles(steer: 11_460, drive: 33_790, trailer: 33_700)),
            ("Amarillo, TX", 4, Axles(steer: 11_300, drive: 33_100, trailer: 34_700), Move(holes: -3, notches: 0),
             Axles(steer: 11_290, drive: 33_910, trailer: 33_900)),
            ("Barstow, CA", 8, Axles(steer: 12_350, drive: 34_300, trailer: 31_900), Move(holes: 2, notches: -1),
             Axles(steer: 11_880, drive: 34_120, trailer: 32_450)),
            ("Gary, IN", 12, Axles(steer: 11_600, drive: 34_900, trailer: 32_800), Move(holes: 4, notches: 0),
             Axles(steer: 11_610, drive: 33_850, trailer: 33_840)),
        ]
        for (place, ago, before, move, after) in samples {
            var w = Weigh(rigID: id, before: before, moved: move, predicted: AxleMath.apply(move, to: before, rates: Rates()), after: after)
            w.place = place
            w.date = Date().addingTimeInterval(-ago * day)
            lib.weighs.append(w)
        }
        if name == "ticket-cap" {
            lib.weighs.append(Weigh(rigID: id, before: samples[0].2, moved: Move()))
        }
        lib.milestones.firstTryLegal = name == "milestone" ? 9 : 3
        model.library = lib
        if name != "empty-input" {
            model.steer = "11450"; model.drive = "35100"; model.trailer = "32400"
        }
    }
}
