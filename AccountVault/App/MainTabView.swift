import SwiftUI

enum MainTab: Int, Hashable {
    case vault = 0
    case family = 1
    case reminder = 2
    case sync = 3
}

struct MainTabView: View {
    @EnvironmentObject private var store: VaultStore
    @State private var selectedTab: MainTab = .vault
    /// 再点一次当前标签：对应页面回到顶部
    @State private var scrollToTopSignals: [MainTab: Int] = [:]

    private var tabSelection: Binding<MainTab> {
        Binding(
            get: { selectedTab },
            set: { tab in
                if tab == selectedTab { scrollToTopSignals[tab, default: 0] += 1 }
                selectedTab = tab
            }
        )
    }
    @State private var importSheetMode: ImportTabMode?
    @State private var focusedFamilyGroupID: UUID?
    @State private var focusedFamilyEmail: String?
    @State private var focusedVaultEmail: String?

    var body: some View {
        ZStack(alignment: .bottom) {
            TabView(selection: tabSelection) {
                VaultListView(
                    externalFocusEmail: $focusedVaultEmail,
                    onOpenFamilyGroup: { groupID, email in
                        focusedFamilyGroupID = groupID
                        focusedFamilyEmail = email
                        selectedTab = .family
                    },
                    onJumpToImport: {
                        importSheetMode = .standard
                    }
                )
                .environment(\.scrollToTopSignal, scrollToTopSignals[.vault, default: 0])
                .tabItem {
                    Label("账号库", systemImage: "person.crop.rectangle.stack.fill")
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
                        importSheetMode = .family
                    }
                )
                .environment(\.scrollToTopSignal, scrollToTopSignals[.family, default: 0])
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
                .environment(\.scrollToTopSignal, scrollToTopSignals[.reminder, default: 0])
                .tabItem {
                    Label("临期提醒", systemImage: "bell.badge.fill")
                }
                .badge(store.reminderActionCount)
                .tag(MainTab.reminder)

                SyncSettingsView()
                    .tabItem {
                        Label("设置", systemImage: store.cloudSession != nil ? "checkmark.icloud.fill" : "gearshape.fill")
                    }
                    .tag(MainTab.sync)
            }

            if let toast = store.toastMessage {
                ToastBannerView(
                    message: toast,
                    actionTitle: store.toastAction?.title,
                    onAction: { store.performToastAction() }
                )
                .padding(.bottom, 62)
                .allowsHitTesting(store.toastAction != nil)
                .zIndex(10)
            }
        }
        .sheet(item: $importSheetMode) { mode in
            ImportSheetHost(
                initialMode: mode,
                onImportedAccounts: {
                    importSheetMode = nil
                    selectedTab = .vault
                },
                onImportedFamilies: {
                    importSheetMode = nil
                    selectedTab = .family
                },
                onClose: { importSheetMode = nil }
            )
            .environmentObject(store)
            .macLargeSheet()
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

/// 以弹出页承载「智能导入」，并持有自己的导入模式状态
private struct ImportSheetHost: View {
    @State private var mode: ImportTabMode
    let onImportedAccounts: () -> Void
    let onImportedFamilies: () -> Void
    let onClose: () -> Void

    init(initialMode: ImportTabMode, onImportedAccounts: @escaping () -> Void, onImportedFamilies: @escaping () -> Void, onClose: @escaping () -> Void) {
        _mode = State(initialValue: initialMode)
        self.onImportedAccounts = onImportedAccounts
        self.onImportedFamilies = onImportedFamilies
        self.onClose = onClose
    }

    var body: some View {
        SmartImportView(
            importMode: $mode,
            onImportedAccounts: onImportedAccounts,
            onImportedFamilies: onImportedFamilies,
            onClose: onClose
        )
        .presentationDragIndicator(.visible)
    }
}
