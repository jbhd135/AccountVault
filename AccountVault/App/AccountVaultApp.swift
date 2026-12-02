import SwiftUI

@main
struct AccountVaultApp: App {
    @StateObject private var store = VaultStore()
    @Environment(\.scenePhase) private var scenePhase
    @State private var showPrivacyBlur = false

    var body: some Scene {
        WindowGroup {
            ZStack {
                MainTabView()
                    .environmentObject(store)
                    .blur(radius: (showPrivacyBlur || store.isLocked) ? 16 : 0)
                    .allowsHitTesting(!store.isLocked)

                if store.isLocked {
                    LockScreenOverlayView {
                        store.authenticateWithBiometrics()
                    }
                }
            }
            .onAppear {
                if store.isLocked {
                    store.authenticateWithBiometrics()
                }
            }
            .onChange(of: scenePhase) { _, newPhase in
                switch newPhase {
                case .active:
                    showPrivacyBlur = false
                    if store.isLocked {
                        store.authenticateWithBiometrics()
                    }
                case .inactive:
                    if store.settings.blurInBackground {
                        showPrivacyBlur = true
                    }
                case .background:
                    if store.settings.blurInBackground {
                        showPrivacyBlur = true
                    }
                    if store.settings.faceIDEnabled {
                        store.isLocked = true
                    }
                @unknown default:
                    break
                }
            }
        }
    }
}
