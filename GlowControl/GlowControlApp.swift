import SwiftUI
import UIKit

@main
struct GlowControlApp: App {
    @StateObject private var lock = AppLock()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(lock)
        }
    }
}

/// Runs the lights app and locks it again whenever the app goes to the background.
struct RootView: View {
    @EnvironmentObject private var lock: AppLock
    @Environment(\.scenePhase) private var phase
    @State private var overlay = OverlayWindow()

    var body: some View {
        HomeView()
            .accessibilityHidden(lock.stage != .unlocked)
            .onAppear { updateOverlay() }
            .onChange(of: lock.stage) { _, _ in updateOverlay() }
            .onChange(of: phase) { _, phase in
                if phase == .background { lock.lock() }
                updateOverlay()
            }
    }

    private func updateOverlay() {
        overlay.update(lock: lock, privacy: phase != .active)
    }
}

@MainActor
final class OverlayState: ObservableObject {
    @Published var privacy = false
}

/// The lock screen lives in its own window above everything else, so it also covers open sheets.
@MainActor
final class OverlayWindow {
    private var window: UIWindow?
    private let state = OverlayState()

    func update(lock: AppLock, privacy: Bool) {
        state.privacy = privacy
        let needed = lock.stage != .unlocked || privacy
        if needed {
            if window == nil { makeWindow(lock: lock) }
            window?.isHidden = false
        } else if let window {
            // Let the unlock animation finish before removing the window.
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(450))
                guard let self, lock.stage == .unlocked, !self.state.privacy else { return }
                window.isHidden = true
            }
        }
    }

    private func makeWindow(lock: AppLock) {
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState != .unattached }) ?? UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first
        else { return }
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        let host = UIHostingController(rootView: OverlayContent(lock: lock, state: state))
        host.view.backgroundColor = .clear
        window.rootViewController = host
        window.backgroundColor = .clear
        window.isHidden = false
        self.window = window
    }
}

private struct OverlayContent: View {
    @ObservedObject var lock: AppLock
    @ObservedObject var state: OverlayState

    var body: some View {
        ZStack {
            if lock.stage != .unlocked {
                LockScreen(lock: lock)
                    .transition(.asymmetric(insertion: .opacity, removal: .opacity.combined(with: .scale(scale: 1.08))))
                    .zIndex(2)
            } else if state.privacy {
                PrivacyCover()
                    .transition(.opacity)
                    .zIndex(1)
            }
        }
        .animation(.easeInOut(duration: 0.35), value: lock.stage)
        .animation(.easeInOut(duration: 0.2), value: state.privacy)
        .preferredColorScheme(.dark)
    }
}
