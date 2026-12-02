import SwiftUI
import UniformTypeIdentifiers

private enum ExportKind {
    case xlsx
    case csv
    case txt

    var contentType: UTType {
        switch self {
        case .xlsx: return .xlsxSpreadsheet
        case .csv: return .commaSeparatedText
        case .txt: return .plainText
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
        }
    }
}

private enum FilePickerPurpose {
    case bindCloudSync
    case oneOffImport
}

struct SyncSettingsView: View {
    @EnvironmentObject private var store: VaultStore

    @State private var showingFileImporter = false
    @State private var filePickerPurpose: FilePickerPurpose = .bindCloudSync
    @State private var showingExporter = false
    @State private var exportKind: ExportKind = .xlsx
    @State private var exportDocument = ExportBinaryDocument(data: Data())

    var body: some View {
        NavigationStack {
            Form {
                // Cloud Drive linkage (System Files app -> iCloud Drive / OneDrive / Google Drive)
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
                        Circle()
                            .fill(store.boundSyncFileName != nil ? Color.green : Color.orange)
                            .frame(width: 9, height: 9)
                    }

                    Picker("同步格式", selection: $store.settings.syncFormat) {
                        ForEach(SyncFileFormat.allCases) { f in
                            Text(f.label).tag(f)
                        }
                    }
                    .onChange(of: store.settings.syncFormat) { _, _ in
                        store.persist(triggerCloudSync: false)
                    }

                    Toggle("每次修改自动写回网盘表格", isOn: $store.settings.autoSyncEnabled)
                        .onChange(of: store.settings.autoSyncEnabled) { _, _ in
                            store.persist(triggerCloudSync: false)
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

                        Button(role: .destructive) {
                            store.unbindSyncFile()
                        } label: {
                            Label("解除网盘文件绑定", systemImage: "link.badge.minus")
                        }
                    }
                } header: {
                    Text("系统「文件」网盘联动（iCloud Drive / OneDrive / Google Drive）")
                } footer: {
                    Text("使用方式：① 先点下方「导出双工作表 .xlsx」存到你的 iCloud Drive 或 OneDrive 文件夹；② 再点「绑定网盘里的 Excel 文件」选中它。以后手机修改自动写回，电脑直接用 Excel 打开查看或编辑，点「立即双向同步」即合并。")
                }

                // Excel Import & Export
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

                // Security & Privacy
                Section("安全与隐私") {
                    Toggle("启动 / 切回前台需要 Face ID 解锁", isOn: $store.settings.faceIDEnabled)
                        .onChange(of: store.settings.faceIDEnabled) { _, _ in
                            store.persist(triggerCloudSync: false)
                        }

                    Toggle("切到后台多任务自动模糊防偷窥", isOn: $store.settings.blurInBackground)
                        .onChange(of: store.settings.blurInBackground) { _, _ in
                            store.persist(triggerCloudSync: false)
                        }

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

                    Button {
                        store.isLocked = true
                    } label: {
                        Label("立即测试锁屏", systemImage: "lock.fill")
                    }
                }

                // Stats & Demo Helper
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
            }
            .navigationTitle("网盘与安全")
            .navigationBarTitleDisplayMode(.inline)
            .fileImporter(
                isPresented: $showingFileImporter,
                allowedContentTypes: filePickerPurpose == .bindCloudSync
                    ? [.xlsxSpreadsheet, .commaSeparatedText]
                    : [.xlsxSpreadsheet, .commaSeparatedText, .plainText],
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
                    store.showToast("导出成功，可在「文件」网盘中查看")
                case .failure(let error):
                    store.showToast("导出失败：\(error.localizedDescription)")
                }
            }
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
        }
        showingExporter = true
    }
}
