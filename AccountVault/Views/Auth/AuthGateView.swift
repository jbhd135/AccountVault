import SwiftUI
import UIKit

private enum AuthFormMode: String, CaseIterable, Identifiable {
    case login = "账号登录"
    case register = "注册新账号"

    var id: String { rawValue }
}

struct AuthGateView: View {
    @EnvironmentObject private var store: VaultStore

    @State private var mode: AuthFormMode = .login
    @State private var email = ""
    @State private var password = ""
    @State private var confirmPassword = ""
    @State private var feedbackMessage: String?
    @State private var feedbackIsError = false
    @State private var showingServerConfig = false

    private var canSubmit: Bool {
        !store.isCloudSyncing
            && store.hasSupabaseConfig
            && !email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && password.count >= 6
            && (mode == .login || password == confirmPassword)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    // Header branding
                    VStack(spacing: 10) {
                        Image(systemName: "lock.shield.fill")
                            .font(.system(size: 46))
                            .foregroundStyle(Color.accentColor)
                            .padding(18)
                            .background(Color.accentColor.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 22))

                        Text("账号保险箱")
                            .font(.title2.weight(.bold))

                        Text("登录账号开启端到端加密云同步，多台手机实时查看同一份数据")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 16)
                    }
                    .padding(.top, 20)

                    // Server status banner
                    Button {
                        showingServerConfig = true
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: store.hasSupabaseConfig ? "checkmark.icloud.fill" : "exclamationmark.icloud.fill")
                                .font(.title3)
                                .foregroundStyle(store.hasSupabaseConfig ? Color.green : Color.orange)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(store.hasSupabaseConfig ? "Supabase 云端已配置" : "尚未配置 Supabase 云端服务器")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text(store.activeSupabaseConfig?.normalizedURL ?? "点此填写 URL / Anon Key，或粘贴另一台手机的配置口令")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Spacer()
                            Text(store.hasSupabaseConfig ? "修改" : "配置")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.accentColor)
                        }
                        .padding(12)
                        .background(Color(.secondarySystemGroupedBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)

                    // Auth Form Card
                    VStack(spacing: 14) {
                        Picker("模式", selection: $mode) {
                            ForEach(AuthFormMode.allCases) { m in
                                Text(m.rawValue).tag(m)
                            }
                        }
                        .pickerStyle(.segmented)
                        .onChange(of: mode) { _, _ in
                            feedbackMessage = nil
                        }

                        VStack(spacing: 10) {
                            TextField("登录邮箱（例如 you@example.com）", text: $email)
                                .keyboardType(.emailAddress)
                                .textContentType(.emailAddress)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .padding(.horizontal, 12)
                                .padding(.vertical, 11)
                                .background(Color(.systemBackground))
                                .clipShape(RoundedRectangle(cornerRadius: 11))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 11)
                                        .stroke(Color(.separator).opacity(0.5), lineWidth: 0.8)
                                )

                            SecureField("密码（至少 6 位，同时用于端到端加密）", text: $password)
                                .textContentType(mode == .login ? .password : .newPassword)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 11)
                                .background(Color(.systemBackground))
                                .clipShape(RoundedRectangle(cornerRadius: 11))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 11)
                                        .stroke(Color(.separator).opacity(0.5), lineWidth: 0.8)
                                )

                            if mode == .register {
                                SecureField("再次确认密码", text: $confirmPassword)
                                    .textContentType(.newPassword)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 11)
                                    .background(Color(.systemBackground))
                                    .clipShape(RoundedRectangle(cornerRadius: 11))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 11)
                                            .stroke(Color(.separator).opacity(0.5), lineWidth: 0.8)
                                    )
                            }
                        }

                        if mode == .register && !confirmPassword.isEmpty && password != confirmPassword {
                            Text("两次输入的密码不一致")
                                .font(.caption)
                                .foregroundStyle(.red)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        if let msg = feedbackMessage {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: feedbackIsError ? "xmark.circle.fill" : "checkmark.circle.fill")
                                    .foregroundStyle(feedbackIsError ? Color.red : Color.green)
                                Text(msg)
                                    .font(.caption)
                                    .foregroundStyle(feedbackIsError ? Color.red : Color.primary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .background((feedbackIsError ? Color.red : Color.green).opacity(0.10))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        }

                        Button {
                            submitAuth()
                        } label: {
                            HStack(spacing: 8) {
                                if store.isCloudSyncing {
                                    ProgressView()
                                        .tint(.white)
                                }
                                Text(mode == .login ? "登录并同步数据" : "注册并开启云同步")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                        }
                        .buttonStyle(.borderedProminent)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .disabled(!canSubmit)

                        Text("所有账号、密码、密保与 2FA 均在手机端使用 AES-256-GCM 加密后上传，云端无法查看明文。请牢记密码。")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(16)
                    .background(Color(.secondarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 18))

                    // Offline fallback button
                    VStack(spacing: 6) {
                        Button {
                            store.enterOfflineMode()
                        } label: {
                            Text("暂用本地离线模式进入")
                                .font(.subheadline.weight(.medium))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 11)
                        }
                        .buttonStyle(.bordered)
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                        if !store.records.isEmpty || !store.familyGroups.isEmpty {
                            Text("本机已有 \(store.familyGroups.count) 组家庭组 · \(store.records.count) 条账号，登录云端账号后将自动合并上传，不会丢失")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 28)
            }
            .background(Color(.systemGroupedBackground))
            .navigationBarHidden(true)
            .sheet(isPresented: $showingServerConfig) {
                SupabaseServerConfigSheet()
            }
        }
    }

    private func submitAuth() {
        feedbackMessage = nil
        Task {
            let res: (ok: Bool, message: String)
            if mode == .login {
                res = await store.signInCloud(email: email, password: password)
            } else {
                res = await store.signUpCloud(email: email, password: password)
            }
            feedbackIsError = !res.ok
            feedbackMessage = res.message
        }
    }
}

struct SupabaseServerConfigSheet: View {
    @EnvironmentObject private var store: VaultStore
    @Environment(\.dismiss) private var dismiss

    @State private var urlText = ""
    @State private var anonKeyText = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button {
                        if let clip = UIPasteboard.general.string, !clip.isEmpty {
                            if let cfg = SupabaseConfig.decodeConfigCode(clip) {
                                urlText = cfg.url
                                anonKeyText = cfg.anonKey
                                if store.saveSupabaseConfig(url: cfg.url, anonKey: cfg.anonKey) {
                                    dismiss()
                                }
                            } else {
                                store.showToast("剪贴板不是有效的 avcfg:// 配置口令")
                            }
                        } else {
                            store.showToast("剪贴板为空")
                        }
                    } label: {
                        Label("一键粘贴配置口令（另一台手机快速配置）", systemImage: "doc.on.clipboard")
                            .fontWeight(.semibold)
                    }

                    if store.hasSupabaseConfig {
                        Button {
                            store.copySupabaseConfigCode()
                        } label: {
                            Label("复制当前配置口令发给另一台手机", systemImage: "square.on.square")
                        }
                    }
                } header: {
                    Text("快捷导入 / 分享配置")
                }

                Section {
                    TextField("Project URL（如 https://xxxx.supabase.co）", text: $urlText)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(.subheadline, design: .monospaced))

                    TextField("Publishable / Anon Key（eyJ... 或 sb_publishable_...）", text: $anonKeyText, axis: .vertical)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(.caption, design: .monospaced))
                        .lineLimit(2...5)
                } header: {
                    Text("Supabase 项目参数")
                } footer: {
                    Text("配置步骤：\n1. 打开 supabase.com 免费新建项目；\n2. 在 SQL Editor 中粘贴运行仓库里的 supabase/schema.sql 创建加密库表；\n3. 在 Project Settings -> API 复制 Project URL 和 anon / publishable key 填到这里即可。\n提示：在 Authentication -> Providers -> Email 关闭 Confirm email 后，注册即可直接免验证登录。")
                }
            }
            .navigationTitle("配置 Supabase 云端")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                if let cfg = store.activeSupabaseConfig {
                    urlText = cfg.url
                    anonKeyText = cfg.anonKey
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        if store.saveSupabaseConfig(url: urlText, anonKey: anonKeyText) {
                            dismiss()
                        }
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }
}
