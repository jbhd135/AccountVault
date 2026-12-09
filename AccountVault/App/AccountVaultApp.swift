import SwiftUI

@main
struct AccountVaultApp: App {
    @StateObject private var store = VaultStore()
    @Environment(\.scenePhase) private var scenePhase
    @State private var showPrivacyBlur = false

    var body: some Scene {
        WindowGroup {
            ZStack {
                if store.requiresAuthGate {
                    AuthGateView()
                        .environmentObject(store)

                    if let toast = store.toastMessage {
                        VStack {
                            Spacer()
                            ToastBannerView(message: toast)
                                .padding(.bottom, 28)
                                .allowsHitTesting(false)
                        }
                    }
                } else {
                    MainTabView()
                        .environmentObject(store)
                        .blur(radius: (showPrivacyBlur || store.isLocked) ? 18 : 0)
                        .allowsHitTesting(!store.isLocked)

                    if showPrivacyBlur && !store.isLocked {
                        PrivacyShieldView()
                            .transition(.opacity)
                    }

                    if store.isLocked {
                        LockScreenOverlayView(errorMessage: store.lockErrorMessage) {
                            store.authenticateWithBiometrics()
                        }
                        .transition(.opacity)
                    }
                }
            }
            .animation(.easeInOut(duration: 0.2), value: store.isLocked)
            .onAppear {
                if !store.requiresAuthGate {
                    if store.isLocked {
                        store.authenticateWithBiometrics()
                    }
                    if store.cloudSession != nil && store.settings.cloudSyncAutoEnabled {
                        Task { await store.syncCloudNow(silent: true) }
                    }
                }
            }
            .onChange(of: scenePhase) { _, newPhase in
                switch newPhase {
                case .active:
                    showPrivacyBlur = false
                case .inactive, .background:
                    if !store.requiresAuthGate && store.settings.blurInBackground {
                        showPrivacyBlur = true
                    }
                @unknown default:
                    break
                }
                store.handleScenePhase(newPhase)
            }
        }
    }
}
