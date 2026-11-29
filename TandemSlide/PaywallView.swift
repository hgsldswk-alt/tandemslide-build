import StoreKit
import SwiftUI

struct PaywallView: View {
    @ObservedObject var purchases: Purchases
    let onClose: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    hero
                    features
                    comparison
                    if typeSize.isAccessibilitySize { checkout }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 20)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !typeSize.isAccessibilitySize {
                    checkout
                        .padding(.horizontal, 16)
                        .padding(.top, 10)
                        .background { D.bg.shadow(color: .black.opacity(0.22), radius: 12, y: -4) }
                }
            }
            .background(D.bg.ignoresSafeArea())
            .foregroundStyle(D.ink)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(D.ink)
                            .frame(width: 44, height: 44)
                            .background(D.raised, in: Circle())
                    }
                    .accessibilityLabel("Continue with the free version")
                    .accessibilityIdentifier("paywall.close")
                }
            }
            .toolbarBackground(D.bg, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .task { await purchases.loadPrice() }
            .onChange(of: purchases.entitlement?.purchasedPro) { _, value in
                if value == true { onClose() }
            }
            .onDisappear { purchases.message = nil }
            .alert("Notice", isPresented: Binding(get: { purchases.message != nil }, set: { if !$0 { purchases.message = nil } })) {
                Button("OK", role: .cancel) { purchases.message = nil }
            } message: {
                if let message = purchases.message { Text(message) }
            }
        }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Unlock Premium")
                .font(.largeTitle.weight(.heavy))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("paywall.title")
            Text("Get a better estimate for the rig you drive.")
                .font(.body)
                .foregroundStyle(D.ink)
            TruckDiagram(move: Move(holes: 5))
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(colors: [Color(red: 0.37, green: 0.25, blue: 0.09), D.card, D.raised],
                           startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 22)
        )
        .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(D.amber.opacity(0.32)))
    }

    private var features: some View {
        VStack(alignment: .leading, spacing: 14) {
            feature("Fifth-wheel adjustments", "See how many notches to move when tandems alone leave an axle over.",
                    icon: "arrow.left.and.right", color: D.amber)
            feature("KPRA check", "Check whether a rear slide fits the clearance you set.",
                    icon: "ruler", color: D.clay)
            feature("Trailer calibration", "Use your re-weighs to estimate weight transfer on your trailer.",
                    icon: "slider.horizontal.3", color: D.green)
            feature("Unlimited rigs & tickets", "Keep records for every tractor and trailer you drive.",
                    icon: "truck.box.fill", color: D.blue)
            feature("Full history & charts", "Find older tickets and track drive-axle prediction error.",
                    icon: "chart.xyaxis.line", color: D.amber)
            feature("CSV export", "Send your scale history to a spreadsheet.",
                    icon: "square.and.arrow.up", color: D.green)
            feature("Trailer codes", "Share or reuse a fleet trailer’s setup.",
                    icon: "arrow.left.arrow.right", color: D.blue)
            feature("Extra re-weigh reminders", "Get an earlier nudge and a follow-up for a pending ticket.",
                    icon: "bell.badge", color: D.clay)
            feature("Accent colors", "Choose amber, ocean blue or pine green for controls.",
                    icon: "paintpalette", color: D.green)
        }
        .panel()
    }

    private func feature(_ title: LocalizedStringKey, _ detail: LocalizedStringKey, icon: String, color: Color) -> some View {
        HStack(alignment: .top, spacing: 11) {
            PremiumIcon(name: icon, color: color)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.bold))
                Text(detail).font(.subheadline).foregroundStyle(D.muted)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var comparison: some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 12) {
            GridRow {
                Color.clear.frame(width: 1, height: 1).accessibilityHidden(true)
                Text("Free version").foregroundStyle(D.muted)
                Text("Premium").foregroundStyle(D.amber)
            }
            .font(.subheadline.weight(.bold))
            .accessibilityAddTraits(.isHeader)
            comparisonRow("Tandem advice", "Included", "Included")
            comparisonRow("Tractor / trailer", "1 rig", "Unlimited")
            comparisonRow("Saved tickets", "Up to 5", "Unlimited")
            comparisonRow("History", "Recent", "Full")
        }
        .panel()
    }

    private func comparisonRow(_ label: LocalizedStringKey, _ free: LocalizedStringKey,
                               _ premium: LocalizedStringKey) -> some View {
        GridRow {
            Text(label).fontWeight(.semibold)
            Text(free).foregroundStyle(D.muted)
            Text(premium)
        }
        .font(.footnote)
    }

    private var checkout: some View {
        VStack(spacing: 5) {
            if let product = purchases.product {
                purchaseButton("One-time purchase \(product.displayPrice)") { Task { await purchases.purchasePro() } }
            } else if ProcessInfo.processInfo.arguments.contains("-ui-testing") {
                purchaseButton("One-time purchase $4.99") { Task { await purchases.purchasePro() } }
            } else if purchases.loadingPrice {
                purchaseButton("Loading price…") {}.disabled(true)
            } else {
                purchaseButton("Retry price lookup") { Task { await purchases.loadPrice() } }
            }
            Text("No subscriptions. No ads.").font(.caption).foregroundStyle(D.muted)
            Button("Restore Purchases") { Task { await purchases.restore() } }
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(D.amber)
                .disabled(purchases.busy)
                .accessibilityIdentifier("paywall.restore")
        }
    }

    private func purchaseButton(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "lock.open.fill").accessibilityHidden(true)
                VStack(spacing: 2) {
                    Text(title).font(.headline)
                    Text("One purchase. Lifetime access.").font(.caption.weight(.semibold))
                }
                .multilineTextAlignment(.center)
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 10)
        }
        .buttonStyle(BigButton(accent: D.purchaseAmber, foreground: .white))
        .disabled(purchases.busy)
        .accessibilityIdentifier("paywall.buy")
    }
}
