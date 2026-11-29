import StoreKit
import SwiftUI

@main
struct TandemSlideApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .preferredColorScheme(.dark)
                .tint((model.library.theme ?? .amber).accent)
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var previewAccepted = false

    var body: some View {
        Group {
            if !model.ready {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(D.bg.ignoresSafeArea())
            } else if model.showsWelcomePaywall {
                PaywallView(purchases: model.purchases, onClose: model.closeWelcomePaywall)
            } else {
                tabs
            }
        }
        .foregroundStyle(D.ink)
        .task { await model.start() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                model.now = Date()
                if model.ready { Task { await model.purchases.refresh() } }
            }
        }
        .onReceive(model.purchases.objectWillChange) { _ in model.objectWillChange.send() }
    }

    private var tabs: some View {
        TabView(selection: $model.tab) {
            WeighView()
                .tabItem { Label("Weigh", systemImage: "scalemass.fill") }
                .tag(Tab.weigh)
            HistoryView()
                .tabItem { Label("History", systemImage: "clock.arrow.circlepath") }
                .tag(Tab.history)
            RigView()
                .tabItem { Label("Rig", systemImage: "truck.box.fill") }
                .tag(Tab.rig)
        }
        .sheet(item: $model.reweighing) { weigh in
            ReweighSheet(weigh: weigh)
        }
        .sheet(item: $model.share) { share in
            ActivitySheet(items: share.items).presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $model.showPaywall) {
            PaywallView(purchases: model.purchases) { model.showPaywall = false }
        }
        .sheet(isPresented: $model.showPreviewPrompt, onDismiss: {
            let accepted = previewAccepted
            previewAccepted = false
            model.resolvePreview(accepted: accepted)
        }) {
            PremiumPreviewSheet {
                model.showPreviewPrompt = false
            } onContinue: {
                previewAccepted = true
                model.showPreviewPrompt = false
            }
        }
        .overlay {
            if model.showMilestone {
                ZStack(alignment: .bottom) {
                    Color.black.opacity(0.5).ignoresSafeArea()
                        .onTapGesture { model.showMilestone = false }
                    MilestoneView()
                        .background(D.card, in: RoundedRectangle(cornerRadius: 26))
                        .padding(12)
                }
            }
        }
        .overlay(alignment: .bottom) {
            if let toast = model.toast {
                Text(toast)
                    .font(.footnote.weight(.semibold))
                    .padding(.vertical, 10).padding(.horizontal, 16)
                    .background(D.raised, in: Capsule())
                    .padding(.bottom, 64)
                    .accessibilityIdentifier("toast")
            }
        }
    }
}

private struct PremiumPreviewSheet: View {
    let onCancel: () -> Void
    let onContinue: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                Text("Try this Premium feature once for free")
                    .font(.title2.bold())
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("preview.title")
                Button("Continue", action: onContinue)
                    .buttonStyle(BigButton())
                    .accessibilityIdentifier("preview.continue")
                Button("Cancel", role: .cancel, action: onCancel)
                    .buttonStyle(BigButton(filled: false))
                    .accessibilityIdentifier("preview.cancel")
            }
            .padding(24)
        }
        .foregroundStyle(D.ink)
        .background(D.bg.ignoresSafeArea())
        .presentationDetents([.medium, .large])
    }
}
