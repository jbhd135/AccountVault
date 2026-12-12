import SwiftUI
import UniformTypeIdentifiers

private enum ExportKind {
    case xlsx
    case csv
    case txt
    case fullBackup

    var contentType: UTType {
        switch self {
        case .xlsx: return .xlsxSpreadsheet
        case .csv: return .commaSeparatedText
        case .txt: return .plainText
        case .fullBackup: return .json
        }
    }

    func defaultFileName() -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyyMMdd"
        let stamp = df.string(from: Date())
        switch self {
        case .xlsx: return "AccountVault_\(stamp).xlsx"
        case .csv: return "AccountVault_\(stamp).csv"
        case .txt: return "AccountVault_\(stamp).txt"
        case .fullBackup: return "AccountVault_Backup_\(stamp).json"
        }
    }
}

private enum FilePickerPurpose {
    case bindCloudSync
    case oneOffImport
    case restoreBackup
}

struct SyncSettingsView: View {
    @EnvironmentObject private var store: VaultStore

    @State private var showingFileImporter = false
    @State private var filePickerPurpose: FilePickerPurpose = .bindCloudSync
    @State private var showingExporter = false
    @State private var exportKind: ExportKind = .xlsx
    @State private var exportDocument = ExportBinaryDocument(data: Data())

    // Cloud & Backup Modals
    @State private var showingServerConfig = false
    @State private var showingSignOutDialog = false
    @State private var showingExportBackupSheet = false
    @State private var backupExportPassword = ""

    @State private var pendingEncryptedEnvelope: VaultCryptoEnvelope?
    @State private var backupDecryptPassword = ""
    @State private var backupDecryptError: String?
    @State private var pendingRestoredDatabase: VaultDatabase?

    var body: some View {
        NavigationStack {
            Form {
                // 1. Supabase Cloud Account & Multi-Device Sync
                Section {
                    if let session = store.cloudSession {
                        HStack(spacing: 10) {
                            Image(systemName: "person.crop.circle.badge.checkmark")
                                .font(.title2)
                                .foregroundStyle(Color.green)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(session.email)
                                    .font(.subheadline.weight(.semibold))
                                Text(store.isCloudSyncing ? "正在与云端同步..." : store.settings.lastCloudSyncDescription)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if store.isCloudSyncing {
                                ProgressView()
                            } else {
                                Circle()
                                    .fill(Color.green)
                                    .frame(width: 9, height: 9)
                            }
                        }

                        if let err = store.cloudSyncError, !err.isEmpty {
                            Text("最近同步异常：\(err)")
                                .font(.caption2)
                                .foregroundStyle(.red)
                        }

                        Toggle("每次修改自动加密同步至云端", isOn: $store.settings.cloudSyncAutoEnabled)
                            .onChange(of: store.settings.cloudSyncAutoEnabled) { _, _ in
                                store.persist(triggerCloudSync: false)
                            }

                        Button {
                            Task { await store.syncCloudNow(silent: false) }
                        } label: {
                            Label("立即双向云同步（拉取其他手机最新数据）", systemImage: "arrow.triangle.2.circlepath.icloud")
                                .fontWeight(.semibold)
                        }
                        .disabled(store.isCloudSyncing)

                        Button {
                            store.copySupabaseConfigCode()
                        } label: {
                            Label("复制配置口令（发给另一台手机一键登录）", systemImage: "qrcode")
                        }

                        Button {
                            showingServerConfig = true
                        } label: {
                            Label("查看 / 修改 Supabase 服务器配置", systemImage: "server.rack")
                        }

                        Button(role: .destructive) {
                            showingSignOutDialog = true
                        } label: {
                            Label("退出云端账号", systemImage: "rectangle.portrait.and.arrow.right")
                        }
                    } else {
                        HStack(spacing: 10) {
                            Image(systemName: "icloud.slash")
                                .font(.title3)
                                .foregroundStyle(Color.orange)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("当前为本地离线模式")
                                    .font(.subheadline.weight(.semibold))
                                Text("登录云端账号后可在多台手机同步查看，重装换机不丢数据")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Button {
                            store.openCloudLoginGate()
                        } label: {
                            Label("登录 / 注册云端账号", systemImage: "person.badge.key.fill")
                                .fontWeight(.semibold)
                        }

                        Button {
                            showingServerConfig = true
                        } label: {
                            Label(
                                store.hasSupabaseConfig ? "修改 Supabase 服务器配置" : "配置 Supabase 云端服务器",
                                systemImage: "server.rack"
                            )
                        }
                    }
                } header: {
                    Text("云端账号与多机同步（AES-256 端到端加密）")
                } footer: {
                    Text("另一台手机安装本软件后，粘贴配置口令并登录同一个账号密码，即可自动解密同步全部账号、家庭组、密保与备注。")
                }

                // 2. Full Backup & Restore for App Upgrade / Reinstall / Device Migration
                Section {
                    Button {
                        backupExportPassword = ""
                        showingExportBackupSheet = true
                    } label: {
                        Label("导出完整备份包（.json，可选加密密码）", systemImage: "externaldrive.badge.plus")
                            .fontWeight(.semibold)
                    }

                    Button {
                        filePickerPurpose = .restoreBackup
                        showingFileImporter = true
                    } label: {
                        Label("从备份包恢复 / 合并旧版数据", systemImage: "arrow.counterclockwise.circle")
                    }
                } header: {
                    Text("版本升级 / 换机数据迁移（100% 无损）")
                } footer: {
                    Text("• 同一证书直接覆盖安装（不卸载旧版）时，系统会自动保留旧版数据。\n• 若卸载重装、更换签名证书或换新手机，建议先点「导出完整备份包」存到手机「文件」或 iCloud Drive，或直接登录上方云端账号自动恢复。")
                }

                // 3. Cloud Drive linkage (System Files app -> iCloud Drive / OneDrive / Google Drive)
                Section {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(store.boundSyncFileName ?? "未绑定网盘 Excel 文件")
                                .font(.subheadline.weight(.semibold))
                            Text(store.settings.lastSyncDescription)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if store.isFileSyncing {
                            ProgressView()
                        } else {
                            Circle()
                                .fill(store.boundSyncFileName != nil ? Color.green : Color.orange)
                                .frame(width: 9, height: 9)
                        }
                    }

                    Picker("同步格式", selection: $store.settings.syncFormat) {
                        ForEach(SyncFileFormat.allCases) { f in
                            Text(f.label).tag(f)
                        }
                    }
                    .onChange(of: store.settings.syncFormat) { _, _ in
                        store.syncFormatDidChange()
                    }

                    Toggle("自动双向同步（修改后、回到 App 时）", isOn: $store.settings.autoSyncEnabled)
                        .onChange(of: store.settings.autoSyncEnabled) { _, enabled in
                            store.persist(triggerCloudSync: false)
                            if enabled { store.scheduleFileSync(delaySeconds: 0.3) }
                        }

                    Button {
                        filePickerPurpose = .bindCloudSync
                        showingFileImporter = true
                    } label: {
                        Label(
                            store.boundSyncFileName == nil ? "绑定网盘里的 Excel 文件" : "更换绑定的网盘文件",
                            systemImage: "folder.badge.gearshape"
                        )
                    }

                    if store.boundSyncFileName != nil {
                        Button {
                            store.syncWithBoundFile()
                        } label: {
                            Label("立即双向同步网盘表格", systemImage: "arrow.triangle.2.circlepath")
                                .fontWeight(.semibold)
                        }
                        .disabled(store.isFileSyncing)

                        Button(role: .destructive) {
                            store.unbindSyncFile()
                        } label: {
                            Label("解除网盘文件绑定", systemImage: "link.badge.minus")
                        }
                    }
                } header: {
                    Text("系统「文件」网盘联动（iCloud Drive / OneDrive）")
                } footer: {
                    Text("电脑上改过、加过或删掉的行，下次同步都会合并回手机；两边都改了同一行时取较新的一方。表格最后一列「记录ID / 组ID」用于识别同一条记录，请不要修改或删除。")
                }

                // 4. Excel Import & Export
                Section("Excel 导入与导出") {
                    Button {
                        triggerExport(.xlsx)
                    } label: {
                        Label("导出双工作表 Excel（.xlsx：家庭组 + 账号库）", systemImage: "tablecells.badge.ellipsis")
                    }

                    Button {
                        triggerExport(.csv)
                    } label: {
                        Label("导出账号库 CSV（UTF-8 BOM 不乱码）", systemImage: "doc.plaintext")
                    }

                    Button {
                        triggerExport(.txt)
                    } label: {
                        Label("导出统一排版文本（.txt）", systemImage: "text.alignleft")
                    }

                    Button {
                        filePickerPurpose = .oneOffImport
                        showingFileImporter = true
                    } label: {
                        Label("导入已有 Excel / CSV 文件", systemImage: "square.and.arrow.down")
                    }
                }

                // 5. Security & Privacy
                Section {
                    Toggle("Face ID / 设备密码锁", isOn: Binding(
                        get: { store.settings.faceIDEnabled },
                        set: { store.setFaceIDEnabled($0) }
                    ))

                    if store.settings.faceIDEnabled {
                        Picker("离开多久后需要重新验证", selection: $store.settings.lockGraceSeconds) {
                            Text("立即").tag(0)
                            Text("30 秒").tag(30)
                            Text("1 分钟").tag(60)
                            Text("5 分钟").tag(300)
                            Text("15 分钟").tag(900)
                        }
                        .onChange(of: store.settings.lockGraceSeconds) { _, _ in
                            store.persist(triggerCloudSync: false)
                        }
                    }

                    #if !targetEnvironment(macCatalyst)
                    Toggle("切到后台多任务自动模糊防偷窥", isOn: $store.settings.blurInBackground)
                        .onChange(of: store.settings.blurInBackground) { _, _ in
                            store.persist(triggerCloudSync: false)
                        }

                    #endif

                    Toggle("默认隐藏密码与密保明文", isOn: $store.settings.hideSecretsByDefault)
                        .onChange(of: store.settings.hideSecretsByDefault) { _, newValue in
                            store.hideSecrets = newValue
                            store.persist(triggerCloudSync: false)
                        }

                    Picker("复制后自动清空剪贴板", selection: $store.settings.clipboardClearSeconds) {
                        Text("关闭").tag(0)
                        Text("30 秒").tag(30)
                        Text("60 秒").tag(60)
                    }
                    .onChange(of: store.settings.clipboardClearSeconds) { _, _ in
                        store.persist(triggerCloudSync: false)
                    }

                    Toggle("复制内容仅留在本机（不经通用剪贴板同步到 Mac）", isOn: $store.settings.clipboardLocalOnly)
                        .onChange(of: store.settings.clipboardLocalOnly) { _, _ in
                            store.persist(triggerCloudSync: false)
                        }

                    Button {
                        store.isLocked = true
                        store.authenticateWithBiometrics()
                    } label: {
                        Label("立即锁定", systemImage: "lock.fill")
                    }
                    .disabled(!store.settings.faceIDEnabled)
                } header: {
                    Text("安全与隐私")
                } footer: {
                    Text("复制密码或验证码去别的 App 粘贴、再切回来时，在设定时间内不需要重新验证。")
                }

                // 6. Stats & Demo Helper
                Section("本地加密保险箱") {
                    HStack {
                        Text("家庭组数量")
                        Spacer()
                        Text("\(store.familyGroups.count) 组").foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("独立账号与 Apple ID")
                        Spacer()
                        Text("\(store.records.count) 条").foregroundStyle(.secondary)
                    }
                    Button("载入演示数据（便于测试）") {
                        store.loadSyntheticDemoData()
                    }
                }

                Section("关于") {
                    HStack {
                        Text("当前版本")
                        Spacer()
                        Text(appVersionText).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showingServerConfig) {
                SupabaseServerConfigSheet()
            }
            .sheet(isPresented: $showingExportBackupSheet) {
                exportBackupPasswordSheet
            }
            .sheet(isPresented: Binding(
                get: { pendingEncryptedEnvelope != nil },
                set: { if !$0 { pendingEncryptedEnvelope = nil } }
            )) {
                decryptBackupPasswordSheet
            }
            .confirmationDialog("退出云端账号", isPresented: $showingSignOutDialog, titleVisibility: .visible) {
                Button("退出登录（保留本机数据）") {
                    store.signOutCloud(clearLocalData: false)
                }
                Button("退出登录并清空本机缓存", role: .destructive) {
                    store.signOutCloud(clearLocalData: true)
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("云端数据安全保留在你的账号中，重新登录随时可拉回。")
            }
            .confirmationDialog(
                "选择备份恢复方式",
                isPresented: Binding(
                    get: { pendingRestoredDatabase != nil },
                    set: { if !$0 { pendingRestoredDatabase = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let db = pendingRestoredDatabase {
                    Button("合并恢复（保留现有 + 导入 \(db.familyGroups.count) 组 / \(db.records.count) 条）") {
                        store.restoreFromBackupDatabase(db, replaceExisting: false)
                        pendingRestoredDatabase = nil
                    }
                    Button("全量覆盖本机数据", role: .destructive) {
                        store.restoreFromBackupDatabase(db, replaceExisting: true)
                        pendingRestoredDatabase = nil
                    }
                    Button("取消", role: .cancel) {
                        pendingRestoredDatabase = nil
                    }
                }
            } message: {
                if let db = pendingRestoredDatabase {
                    Text("已读取备份：家庭组 \(db.familyGroups.count) 组、独立账号 \(db.records.count) 条。")
                }
            }
            .fileImporter(
                isPresented: $showingFileImporter,
                allowedContentTypes: allowedTypesForCurrentPurpose,
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    guard let first = urls.first else { return }
                    switch filePickerPurpose {
                    case .bindCloudSync:
                        store.bindSyncFile(url: first)
                    case .oneOffImport:
                        store.importOneOffFile(url: first)
                    case .restoreBackup:
                        handleBackupFileSelection(url: first)
                    }
                case .failure(let error):
                    store.showToast("选择文件失败：\(error.localizedDescription)")
                }
            }
            .fileExporter(
                isPresented: $showingExporter,
                document: exportDocument,
                contentType: exportKind.contentType,
                defaultFilename: exportKind.defaultFileName()
            ) { result in
                switch result {
                case .success:
                    store.showToast("导出成功，可在「文件」中查看或发送给新设备")
                case .failure(let error):
                    store.showToast("导出失败：\(error.localizedDescription)")
                }
            }
        }
    }

    private var appVersionText: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }

    private var allowedTypesForCurrentPurpose: [UTType] {
        switch filePickerPurpose {
        case .bindCloudSync:
            return [.xlsxSpreadsheet, .commaSeparatedText]
        case .oneOffImport:
            return [.xlsxSpreadsheet, .commaSeparatedText, .plainText]
        case .restoreBackup:
            return [.json, .data, .plainText]
        }
    }

    private var exportBackupPasswordSheet: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("设置加密密码（留空则导出普通 JSON 备份）", text: $backupExportPassword)
                } header: {
                    Text("备份加密密码（可选）")
                } footer: {
                    Text("设置密码后将使用 AES-256-GCM 加密，换手机/重装恢复时需输入同一密码；如果仅存在私人 iCloud 目录也可留空快速导出。")
                }

                Section {
                    Button {
                        do {
                            let data = try store.exportFullBackupData(password: backupExportPassword)
                            exportKind = .fullBackup
                            exportDocument = ExportBinaryDocument(data: data)
                            showingExportBackupSheet = false
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                showingExporter = true
                            }
                        } catch {
                            store.showToast("生成备份失败：\(error.localizedDescription)")
                        }
                    } label: {
                        Text(backupExportPassword.isEmpty ? "立即导出完整备份（.json）" : "立即导出加密备份（AES-256）")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            .navigationTitle("导出完整备份")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { showingExportBackupSheet = false }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private var decryptBackupPasswordSheet: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("输入导出时设置的备份密码", text: $backupDecryptPassword)
                    if let err = backupDecryptError {
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                } header: {
                    Text("此备份已加密")
                }

                Section {
                    Button("解密并继续") {
                        guard let env = pendingEncryptedEnvelope else { return }
                        do {
                            let db = try VaultBackupCodec.decrypt(envelope: env, password: backupDecryptPassword)
                            pendingEncryptedEnvelope = nil
                            backupDecryptPassword = ""
                            backupDecryptError = nil
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                pendingRestoredDatabase = db
                            }
                        } catch {
                            backupDecryptError = error.localizedDescription
                        }
                    }
                    .fontWeight(.semibold)
                    .disabled(backupDecryptPassword.isEmpty)
                }
            }
            .navigationTitle("解锁加密备份")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") {
                        pendingEncryptedEnvelope = nil
                        backupDecryptPassword = ""
                        backupDecryptError = nil
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func handleBackupFileSelection(url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        do {
            let data = try Data(contentsOf: url)
            switch VaultBackupCodec.inspect(data: data) {
            case .encrypted(let env):
                backupDecryptPassword = ""
                backupDecryptError = nil
                pendingEncryptedEnvelope = env
            case .plain(let db):
                pendingRestoredDatabase = db
            case .invalid:
                store.showToast("该文件不是有效的 AccountVault 备份包")
            }
        } catch {
            store.showToast("读取备份文件失败：\(error.localizedDescription)")
        }
    }

    private func triggerExport(_ kind: ExportKind) {
        exportKind = kind
        switch kind {
        case .xlsx:
            exportDocument = ExportBinaryDocument(data: ExcelCodec.exportXLSX(records: store.records, familyGroups: store.familyGroups))
        case .csv:
            exportDocument = ExportBinaryDocument(data: ExcelCodec.exportAccountsCSV(records: store.records))
        case .txt:
            exportDocument = ExportBinaryDocument(data: ExcelCodec.exportFormattedText(records: store.records, familyGroups: store.familyGroups))
        case .fullBackup:
            break
        }
        showingExporter = true
    }
}
