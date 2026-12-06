import SwiftUI

enum MainTab: Int, Hashable {
    case vault = 0
    case family = 1
    case reminder = 2
    case smartImport = 3
    case sync = 4
}

struct MainTabView: View {
    @EnvironmentObject private var store: VaultStore
    @State private var selectedTab: MainTab = .vault
    @State private var preferredImportMode: ImportTabMode = .standard
    @State private var focusedFamilyGroupID: UUID?
    @State private var focusedFamilyEmail: String?
    @State private var focusedVaultEmail: String?

    var body: some View {
        ZStack(alignment: .bottom) {
            TabView(selection: $selectedTab) {
                VaultListView(
                    externalFocusEmail: $focusedVaultEmail,
                    onOpenFamilyGroup: { groupID, email in
                        focusedFamilyGroupID = groupID
                        focusedFamilyEmail = email
                        selectedTab = .family
                    },
                    onJumpToImport: {
                        preferredImportMode = .standard
                        selectedTab = .smartImport
                    }
                )
                .tabItem {
                    Label("账号库", systemImage: "tray.full.fill")
                }
                .tag(MainTab.vault)

                FamilyListView(
                    focusedGroupID: $focusedFamilyGroupID,
                    focusedEmail: $focusedFamilyEmail,
                    onOpenVaultEmail: { email in
                        focusedVaultEmail = email
                        selectedTab = .vault
                    },
                    onJumpToFamilyImport: {
                        preferredImportMode = .family
                        selectedTab = .smartImport
                    }
                )
                .tabItem {
                    Label("家庭组", systemImage: "person.3.fill")
                }
                .badge(store.urgentFamilyGroupCount)
                .tag(MainTab.family)

                ReminderCenterView(
                    onOpenFamilyGroup: { groupID, email in
                        focusedFamilyGroupID = groupID
                        focusedFamilyEmail = email
                        selectedTab = .family
                    },
                    onOpenVaultEmail: { email in
                        focusedVaultEmail = email
                        selectedTab = .vault
                    }
                )
                .tabItem {
                    Label("临期提醒", systemImage: "bell.badge.fill")
                }
                .badge(store.reminderActionCount)
                .tag(MainTab.reminder)

                SmartImportView(
                    importMode: $preferredImportMode,
                    onImportedAccounts: { selectedTab = .vault },
                    onImportedFamilies: { selectedTab = .family }
                )
                .tabItem {
                    Label("导入", systemImage: "square.and.arrow.down.fill")
                }
                .tag(MainTab.smartImport)

                SyncSettingsView()
                .tabItem {
                    Label("云端", systemImage: store.cloudSession != nil ? "checkmark.icloud.fill" : "icloud.fill")
                }
                .tag(MainTab.sync)
            }

            if let toast = store.toastMessage {
                ToastBannerView(message: toast)
                    .padding(.bottom, 64)
                    .allowsHitTesting(false)
            }
        }
        .task {
            store.performStartupMaintenance()
            if await ReminderNotificationScheduler.authorizationStatus() == .notDetermined {
                if await ReminderNotificationScheduler.requestAuthorization() {
                    store.scheduleReminderRefresh(immediate: true)
                }
            }
        }
    }
}
