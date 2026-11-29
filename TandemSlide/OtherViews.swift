import Charts
import SwiftUI

struct HistoryView: View {
    @EnvironmentObject private var model: AppModel
    @State private var showArchive = false
    @State private var showStatistics = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("History").font(.largeTitle.weight(.heavy))
                calibrationCard
                let all = model.library.weighs(for: model.rig)
                let weighs = model.library.visibleWeighs(for: model.rig, now: model.now,
                                                         fullHistory: model.hasPro || showArchive)
                if weighs.isEmpty {
                    let emptyMessage: LocalizedStringKey = all.isEmpty
                        ? "Each time you tap “Log re-weigh”, the advice and the second ticket are saved here."
                        : "No recent tickets."
                    Text(emptyMessage)
                        .font(.subheadline).foregroundStyle(D.muted).panel()
                }
                ForEach(weighs) { w in
                    row(w)
                        .contextMenu {
                            Button("Edit re-weigh") { model.reweighing = w }
                            Button("Delete", role: .destructive) { model.deleteWeigh(w.id) }
                        }
                }
                if weighs.count < all.count {
                    Button { model.requestPremium(.fullHistory) { showArchive = true; return true } } label: {
                        Label("Open full history", systemImage: "archivebox")
                    }
                    .buttonStyle(BigButton(filled: false))
                    .accessibilityIdentifier("history.archive")
                }
                if all.contains(where: { $0.predicted != nil && $0.after != nil }) {
                    Button { model.requestPremium(.statistics) { showStatistics = true; return true } } label: {
                        Label("Prediction accuracy", systemImage: "chart.xyaxis.line")
                    }
                    .buttonStyle(BigButton(filled: false))
                    .accessibilityIdentifier("history.statistics")
                }
                if !model.library.weighs.isEmpty {
                    Button { model.exportCSV() } label: { Label("Export CSV", systemImage: "square.and.arrow.up") }
                        .buttonStyle(BigButton(filled: false))
                        .accessibilityIdentifier("history.csv")
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 24)
        }
        .background(D.bg.ignoresSafeArea())
        .onChange(of: model.tab) { _, tab in if tab != .history { showArchive = false } }
        .onChange(of: model.rig.id) { _, _ in showArchive = false }
        .sheet(isPresented: $showStatistics) {
            AccuracyView(weighs: model.library.weighs(for: model.rig), unit: model.unit)
        }
    }

    private var calibrationCard: some View {
        let c = model.calibration
        return VStack(alignment: .leading, spacing: 4) {
            Text("YOUR TRAILER").font(.caption.weight(.bold)).foregroundStyle(D.muted)
            if c.samples > 0 && model.usesCalibration {
                Text("\(Int(c.rates.perHole.rounded())) lb / hole").font(.system(size: 34, weight: .heavy)).foregroundStyle(D.green)
                Text("Calibrated from \(c.samples) re-weigh\(c.samples == 1 ? "" : "s")\(c.error.map { " · error about ±\(Int($0)) lb" } ?? "")\n(default was \(Int(model.rig.rates.perHole)) lb/hole)")
                    .font(.subheadline).foregroundStyle(D.muted)
            } else if c.samples > 0 {
                Text("\(c.samples) re-weigh\(c.samples == 1 ? "" : "s") logged").font(.title2.weight(.heavy))
                Button("Calculate with trailer calibration") {
                    model.tab = .weigh
                    if model.reading != nil { model.previewCalculation(.calibration) }
                }
                .font(.subheadline.weight(.bold)).foregroundStyle(D.amber)
            } else {
                Text("\(Int(model.rig.rates.perHole)) lb / hole (default)").font(.title2.weight(.heavy))
                Text("Log a re-weigh after you slide — the app learns your trailer.").font(.subheadline).foregroundStyle(D.muted)
            }
        }
        .panel(stroke: c.samples > 0 ? D.green : D.line)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("history.calibration")
    }

    private func row(_ w: Weigh) -> some View {
        let legal = w.after.map { model.rig.limits.isLegal($0) }
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(w.date.formatted(.dateTime.month(.abbreviated).day()))\(w.place.isEmpty ? "" : " · " + w.place)").font(.headline)
                Spacer()
                if let legal {
                    Text(legal ? "Legal" : "Re-scaled")
                        .font(.caption.weight(.bold)).foregroundStyle(.black)
                        .padding(.vertical, 3).padding(.horizontal, 8)
                        .background(legal ? D.green : D.amber, in: Capsule())
                }
            }
            Text("Advice: \(historyHeadline(w))").font(.subheadline).foregroundStyle(D.muted)
            if let p = w.predicted, let a = w.after {
                Text("Predicted drive \(model.unit.format(p.drive)) · actual \(model.unit.format(a.drive))")
                    .font(.subheadline).foregroundStyle(D.muted)
            } else if w.after == nil {
                HStack {
                    Button("Add re-weigh") { model.reweighing = w }
                    Spacer()
                    Menu("Remind me") {
                        Button("In 15 minutes") { model.remindToReweigh(w, multiple: false) }
                        Button("In 5 and 15 minutes") { model.remindToReweigh(w, multiple: true) }
                    }
                }
                .font(.subheadline.weight(.bold)).foregroundStyle(D.amber)
            }
        }
        .panel()
    }

    private func historyHeadline(_ weigh: Weigh) -> String {
        if weigh.moved.isNone && !model.rig.limits.isLegal(weigh.before) {
            return String(localized: "An axle or gross weight was over its limit.")
        }
        return AdviceCard.headline(weigh.moved).replacingOccurrences(of: "\n", with: " ")
    }
}

private struct AccuracyView: View {
    let weighs: [Weigh]
    let unit: WeightUnit
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let points = weighs.compactMap { weigh -> (date: Date, error: Double)? in
            guard let predicted = weigh.predicted, let after = weigh.after else { return nil }
            return (weigh.date, unit.show(abs(predicted.drive - after.drive)))
        }.sorted { $0.date < $1.date }

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Drive-axle prediction error").font(.headline)
                    Text("Difference between the predicted and measured drive-axle weight.")
                        .font(.subheadline).foregroundStyle(D.muted)
                    Chart {
                        ForEach(Array(points.enumerated()), id: \.offset) { entry in
                            LineMark(x: .value("Date", entry.element.date), y: .value("Error", entry.element.error))
                                .foregroundStyle(D.amber)
                            PointMark(x: .value("Date", entry.element.date), y: .value("Error", entry.element.error))
                                .foregroundStyle(D.amber)
                        }
                    }
                    .frame(height: 210)
                    .accessibilityLabel("Drive-axle prediction error")
                    Text("Weight unit: \(unit.rawValue)").font(.caption).foregroundStyle(D.muted)
                }
                .panel()
                .padding(16)
            }
            .background(D.bg.ignoresSafeArea())
            .navigationTitle("Prediction accuracy")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Close") { dismiss() } } }
        }
    }
}

struct RigView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    upgradeCard
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
                Section("Tractor / trailer") {
                    TextField("Tractor", text: bind(\.tractor))
                    TextField("Trailer", text: bind(\.trailer)).accessibilityIdentifier("rig.trailer")
                    Button("Add another tractor/trailer") { model.addRig() }
                }
                Section {
                    Picker("Units", selection: Binding(get: { model.library.unit }, set: model.setUnit)) {
                        ForEach(WeightUnit.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Picker("Limits", selection: bind(\.preset)) {
                        ForEach(LimitPreset.allCases) { Text($0.title).tag($0) }
                    }
                    if model.rig.preset == .custom {
                        limitField("Steer limit", \.steer)
                        limitField("Drive limit", \.drive)
                        limitField("Trailer limit", \.trailer)
                        limitField("Gross limit", \.gross)
                    }
                } header: { Text("Limits") } footer: {
                    Text("Canada and state limits vary — check your permit and local rules.")
                }
                Section {
                    Stepper("\(Int(model.rig.rates.perHole)) lb per hole", value: bind(\.rates.perHole), in: 50...800, step: 10)
                    Stepper("\(Int(model.rig.rates.perNotch)) lb per fifth-wheel notch", value: bind(\.rates.perNotch), in: 100...1_500, step: 25)
                    Stepper("Holes are \(model.rig.holeSpacing)″ apart", value: bind(\.holeSpacing), in: 1...24)
                } header: { Text("Starting estimate") } footer: {
                    Text("Common: ~250 lb per hole on 6″ spacing. Premium can calibrate the estimate from logged re-weighs.")
                }
                Section {
                    Toggle("Set rear slide limit", isOn: Binding(get: { model.rig.rearRoom != nil }, set: { on in
                        model.updateRig { $0.rearRoom = on ? 4 : nil }
                    }))
                    if let room = model.rig.rearRoom {
                        Stepper("Holes left toward the rear: \(room)", value: Binding(get: { room }, set: { v in model.updateRig { $0.rearRoom = v } }), in: 0...30)
                        if !model.hasPro {
                            Button("Check rear slide against KPRA") {
                                model.tab = .weigh
                                if model.reading != nil { model.previewCalculation(.kpra) }
                            }
                        }
                    }
                } header: { Text("KPRA (e.g. California 40 ft)") } footer: {
                    Text("Count how many holes you can still slide toward the rear before the kingpin-to-rear-axle distance is over the limit.")
                }
                Section("Share with your fleet") {
                    Button("Copy trailer code") { model.copyTrailerCode() }
                    Button("Paste trailer code") {
                        if model.testing, let text = ProcessInfo.processInfo.environment["UITEST_CODE"] {
                            model.importTrailerCode(text)
                        } else {
                            model.importTrailerCode(UIPasteboard.general.string)
                        }
                    }
                    .accessibilityIdentifier("rig.paste")
                }
                Section("Appearance") {
                    ForEach(AppTheme.allCases, id: \.self) { theme in
                        Button { model.setTheme(theme) } label: {
                            HStack {
                                Circle().fill(theme.accent).frame(width: 14, height: 14).accessibilityHidden(true)
                                Text(theme.title).foregroundStyle(D.ink)
                                Spacer()
                                if (model.library.theme ?? .amber) == theme {
                                    Image(systemName: "checkmark").accessibilityLabel("Selected")
                                } else if theme != .amber && !model.hasPro {
                                    Image(systemName: "lock").accessibilityLabel("Premium")
                                }
                            }
                        }
                        .accessibilityIdentifier("rig.theme.\(theme.rawValue)")
                        .accessibilityAddTraits((model.library.theme ?? .amber) == theme ? .isSelected : [])
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(D.bg.ignoresSafeArea())
            .navigationTitle(model.rig.name)
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var upgradeCard: some View {
        Group {
            if model.purchases.entitlement?.purchasedPro == true {
                Label("Premium unlocked", systemImage: "checkmark.seal.fill")
                    .font(.headline).foregroundStyle(D.green).panel()
            } else {
                Button { model.showPaywall = true } label: {
                    HStack(spacing: 12) {
                        PremiumIcon(name: "lock.open.fill", color: D.amber)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Unlock Premium").font(.headline).foregroundStyle(D.amber)
                            let days = model.purchases.entitlement?.remainingDays(at: model.now) ?? 0
                            if days > 0 {
                                Text("Premium access ends in \(days) days").font(.subheadline).foregroundStyle(D.ink)
                            } else {
                                Text("One purchase. Lifetime access.").font(.subheadline).foregroundStyle(D.ink)
                            }
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(D.amber)
                    }
                    .panel(stroke: D.amber.opacity(0.55))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("rig.unlock")
            }
        }
    }

    private func bind<T>(_ path: WritableKeyPath<Rig, T>) -> Binding<T> {
        Binding(get: { model.rig[keyPath: path] }, set: { v in model.updateRig { $0[keyPath: path] = v } })
    }

    private func limitField(_ title: String, _ path: WritableKeyPath<Limits, Double>) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField("lb", value: Binding(get: { model.unit.show(model.rig.custom[keyPath: path]).rounded() },
                                           set: { v in model.updateRig { $0.custom[keyPath: path] = model.unit.store(v) } }),
                      format: .number)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .frame(width: 110)
        }
    }
}

struct ShareCard: View {
    let advice: Advice
    let unit: WeightUnit

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.system(size: 24, weight: .heavy)).foregroundStyle(D.ink)
            TruckDiagram(move: advice.move)
            if let p = advice.predicted {
                Text("Steer \(unit.format(p.steer)) · Drive \(unit.format(p.drive)) · Trailer \(unit.format(p.trailer)) \(unit.rawValue)")
                    .font(.subheadline).foregroundStyle(D.muted)
            }
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("#TruckerTips #SlideYourTandems").font(.subheadline.weight(.bold)).foregroundStyle(D.amber)
                    Text("Tandem Slide Calc").font(.caption).foregroundStyle(D.muted)
                }
                Spacer()
                if let qr = QR.image() {
                    Image(uiImage: qr).interpolation(.none).resizable().frame(width: 72, height: 72)
                        .padding(4).background(Color.white, in: RoundedRectangle(cornerRadius: 6))
                }
            }
        }
        .padding(20)
        .frame(width: 380)
        .background(D.bg)
    }

    private var title: String {
        switch advice {
        case .legal: "Already legal — no slide needed"
        case .unload: "Over gross — unload needed"
        case .move(let m, _): AdviceCard.headline(m).replacingOccurrences(of: "\n", with: " ") + " → all legal"
        case .bestEffort(let m, _):
            m.isNone ? String(localized: "An axle is still over its limit.")
                : AdviceCard.headline(m).replacingOccurrences(of: "\n", with: " ")
        }
    }

    @MainActor
    static func render(advice: Advice, unit: WeightUnit) -> UIImage {
        let renderer = ImageRenderer(content: ShareCard(advice: advice, unit: unit))
        renderer.scale = 3
        return renderer.uiImage ?? UIImage()
    }
}

struct MilestoneView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(spacing: 14) {
            Text("MILESTONE").font(.caption.weight(.bold)).foregroundStyle(D.muted)
            Text("\(model.library.milestones.firstTryLegal) legal on the first re-weigh").font(.title.weight(.heavy))
                .multilineTextAlignment(.center).foregroundStyle(D.amber)
            Text("That's about \(model.library.milestones.firstTryLegal) extra scale fees you didn't pay.").foregroundStyle(D.muted)
            Button("Share") {
                model.showMilestone = false
                let card = ImageRenderer(content: VStack(spacing: 10) {
                    Text("\(model.library.milestones.firstTryLegal) legal on 1st re-weigh").font(.title.weight(.heavy)).foregroundStyle(D.amber)
                    Text("#TruckerTips #SlideYourTandems · Tandem Slide Calc").font(.subheadline).foregroundStyle(D.muted)
                }.padding(24).background(D.bg))
                card.scale = 3
                if let image = card.uiImage { model.shareResult(image) }
            }
            .buttonStyle(BigButton())
            .accessibilityIdentifier("milestone.share")
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .foregroundStyle(D.ink)
    }
}
