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
                        .blur(radius: (showPrivacyBlur || store.isLocked) ? 16 : 0)
                        .allowsHitTesting(!store.isLocked)

                    if store.isLocked {
                        LockScreenOverlayView {
                            store.authenticateWithBiometrics()
                        }
                    }
                }
            }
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
                    if !store.requiresAuthGate {
                        store.scheduleReminderRefresh(immediate: true)
                        if store.isLocked {
                            store.authenticateWithBiometrics()
                        }
                        if store.cloudSession != nil && store.settings.cloudSyncAutoEnabled {
                            Task { await store.syncCloudNow(silent: true) }
                        }
                    }
                case .inactive:
                    if !store.requiresAuthGate && store.settings.blurInBackground {
                        showPrivacyBlur = true
                    }
                case .background:
                    if !store.requiresAuthGate && store.settings.blurInBackground {
                        showPrivacyBlur = true
                    }
                    if !store.requiresAuthGate && store.settings.faceIDEnabled {
                        store.isLocked = true
                    }
                @unknown default:
                    break
                }
            }
        }
    }
}
