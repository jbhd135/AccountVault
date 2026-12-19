# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## 项目概况

AccountVault 是纯原生 SwiftUI 的 iPhone 账号 / 家庭组管理 App（iOS 17+，Swift 5.9，**零第三方依赖**，只用 Foundation / SwiftUI / CryptoKit / Security / LocalAuthentication / UserNotifications）。UI 文案和用户可见字符串均为中文。主要分发方式是 GitHub Actions 编译**未签名 `.ipa`**，用户自签安装。

## 构建与测试

工程由 XcodeGen 根据 `project.yml` 生成，`*.xcodeproj` 已被 `.gitignore` 忽略——改了 target / 设置 / 版本号要改 `project.yml`，不要改生成的工程。

```bash
brew install xcodegen          # 本机目前未安装
xcodegen generate

# 跑全部单元测试（与 CI 一致，不签名）
xcodebuild test -project AccountVault.xcodeproj -scheme AccountVault \
  -destination 'platform=iOS Simulator,name=iPhone 16' CODE_SIGNING_ALLOWED=NO

# 跑单个测试
xcodebuild test -project AccountVault.xcodeproj -scheme AccountVault \
  -destination 'platform=iOS Simulator,name=iPhone 16' CODE_SIGNING_ALLOWED=NO \
  -only-testing:AccountVaultTests/AccountVaultTests/testTwoSheetXLSXRoundTrip
```

- 没有 lint / format 配置。
- 所有测试都在 `AccountVaultTests/AccountVaultTests.swift` 一个 `XCTestCase` 里，用 `@testable import AccountVault` 直接测 `Core/` 与 `Models/` 里的纯函数（解析、TOTP、xlsx 往返、合并、文件同步对账等），不测 `VaultStore` 和 UI。
- CI（`.github/workflows/build-ipa.yml`）：push 到 `main`/`master` 或 `v*` tag 时运行 → `xcodegen generate` 后执行 `git diff --exit-code AccountVault/Info.plist`（**XcodeGen 不得改动已提交的 Info.plist**）→ 可选用 secrets 把 `SUPABASE_URL` / `SUPABASE_ANON_KEY` 注入 Info.plist → 测试 → 未签名 archive → 校验 Info.plist 必需键 → 打包 ipa；tag 构建会创建 GitHub Release。
- 发布新版本：在 `project.yml` 中提升 `MARKETING_VERSION` 和 `CURRENT_PROJECT_VERSION`。
- ipa 文件名必须注明版本：CI 产物为 `AccountVault-v<版本>-build<构建号>[-<提交短哈希>]-unsigned.ipa`（tag 构建不带哈希）。
- Mac 版是同一 target 的 Mac Catalyst 构建（`SUPPORTS_MACCATALYST`，设备族 6），CI 临时签名并加上 `AccountVault-Mac.entitlements` 沙盒权限，产物为同名 `-mac.zip`。Mac 专有行为用 `#if targetEnvironment(macCatalyst)`：锁定与同步由 App 激活通知驱动（不用 scenePhase），另每 60 秒拉取云端；卡片列表用 `CardColumns`、大弹窗用 `.macLargeSheet()`、自定义标签的 `Menu` 必须加 `.macInlineMenu()`。

## 架构

### 单一状态中心：`Store/VaultStore.swift`
`@MainActor final class VaultStore: ObservableObject` 在 `AccountVaultApp` 中创建，以 `environmentObject` 注入全部视图。它持有 `records: [AccountRecord]`、`familyGroups: [FamilyGroup]`、`settings: VaultSettings` 以及锁屏 / toast / 同步状态，**所有增删改都经过它的方法**（视图不直接改模型）。

每次修改后调用 `persist()`：加密写本地 → 防抖触发网盘文件同步（1.5 秒）→ 云端自动同步 → 刷新到期提醒通知。删除操作会写入墓碑（`deletedRecordIDs` / `deletedFamilyGroupIDs`），并通过带 `ToastAction` 的 toast 提供撤销。

`records` / `familyGroups` 的 `didSet` 会让邮箱索引缓存失效（`recordEmailIndexCache` 等）；新增从这两个数组派生的缓存时也要在这里失效。

### 数据模型：`Models/AccountModels.swift`
- `AccountRecord`：邮箱账号或 Apple ID（`AccountType`）。Apple ID 不含 2FA；`sanitized` 会清除与类型不符的字段——加载和合并时都会调用。
- `createdAt` 是加入账号库的时间（旧数据为 nil），账号库按它倒序排列（`AccountRecord.importOrder`），表格同步与覆盖导入都要保留原值。
- 谷歌邮箱（`isGoogleEmail`）有 7 天养号字段（`NurtureHelper`；Apple ID 限购仍是 72h 的 `Cooldown72hHelper`），结束时发本地通知：`nurtureEndAt` / `nurtureDevice` / `nurtureApps`。`nurtureApps` 为空表示实时跟随该邮箱关联的订阅 App（`effectiveNurtureApps`），不是「没有」。`offerEligibility` 是订阅优惠资格，`.unset` 与「无优惠资格」含义不同。
- Apple ID 的续费日是 `appleRenewalDate`（不复用邮箱的 `subscriptionExpiry`）。该 Apple ID 只属于一个家庭组时与 `FamilyGroup.renewalDate` 双向同步，属于多个组时不同步；提醒按「邮箱 + 日期」去重。
- `FamilyGroup` = `FamilyAppleID`（订阅 Apple ID）+ `FamilyMasterAccount`（会员主号）+ 最多 5 个 `FamilyMember`。
- 临期提醒的「移出列表」存在 `VaultDatabase.reminderDismissals`（键 = 条目 id + 到期日，到期日变了自动重新出现），随云端同步，合并取较新一次操作；不要放进 `settings`（云端合并只保留本机 settings）。
- `VaultDatabase`（version 2）是持久化 / 备份 / 云同步共用的根结构。
- **向后兼容是硬性要求**：所有 `Codable` 类型都手写 `init(from:)`，并对每个字段使用 `decodeIfPresent ?? 默认值`（甚至 `try?` 容错），以便旧版数据和未知枚举值都能解码。新增字段必须照此写，并在测试中覆盖（参见 `testLegacyV1DatabaseBackwardCompatibility`、`testLegacyAndUnknownFieldDecoding`）。

同一账号在账号库和家庭组里各存一份（Apple ID：账号库 + 各组订阅 Apple ID；邮箱：账号库 + 各组母号 / 子号），由 `Core/AccountCopySync.swift` 保持一致：`persist()` 时与 `copySyncBaseline` 比较，把改动过的字段带到其余各份、互补空白；原本就不一致的不覆盖，在账号详情页由用户选择。整体替换数据时（云端合并、恢复备份）要重置该基线。

家庭组里出现的账号会被 `syncFamilyAccountsIntoVault` 自动 upsert 到账号库；到期日 / 订阅 App 等信息在账号库与家庭组之间双向传播（`propagateEmailExpiryToFamilies`、`syncAppLinkToPeerAppleIDs`）。`FamilyHierarchyIndex` 提供「邮箱 → 所属家庭组角色」反查。

### 三条持久化 / 同步通道（相互独立）
1. **本地加密**：`Core/CryptoVaultStorage.swift`——AES-GCM-256 加密写入 `Application Support/AccountVault/vault.enc`（另有 snapshot），密钥存 Keychain；Keychain 不可用时（未签名模拟器测试宿主报 -34018）回退为本地密钥文件。
2. **网盘 Excel 双向同步**：通过 Security-Scoped Bookmark 绑定「文件」App 中的 `.xlsx`/`.csv`。`VaultStore.performFileSync` 流程：后台读取并用 `ExcelCodec` 解析 → 主线程执行 `FileSyncEngine.reconcile` 三方合并（以 `settings.fileSyncBaseline` 中每行指纹作为基线；两边都改则取较新一方；表格一次少大量行时拒绝删除）→ 后台导出并通过 `BoundFileIO` 协调写回 → 更新基线。表格最后一列「记录ID(勿改) / 组ID(勿改)」是行身份，修改导出格式时必须保留。账号表新增列要加在记录ID列之前、已有列之后：`accountFingerprint` 会忽略第 22 列之后的空列，旧基线才不会误报冲突；还要像 `hasGoogleColumns` 那样处理旧版表格缺列的情况。
3. **Supabase 云同步**：`Core/SupabaseCloudService.swift` 直接调 REST（无 SDK）；整个 `VaultDatabase` 在客户端用 PBKDF2-HMAC-SHA256 派生密钥 + AES-GCM 加密（`Core/VaultBackupCodec.swift`），作为单行存入 `user_vaults` 表（`supabase/schema.sql`，RLS）。多设备合并由 `VaultMergeEngine.merge`（按修改时间 + 墓碑）完成。服务器配置可来自 Info.plist（CI 注入）、App 内填写，或 `avcfg://` 配置口令。

`.json` 完整备份（可选密码加密）复用同一个 `VaultBackupCodec` / `VaultMergeEngine`。

### 其他 Core 模块
- `ExcelCodec`：手写的 xlsx 读写（自带 ZIP 与 XML 解析，无依赖），以及带 UTF-8 BOM 的 CSV。导出的 xlsx 含两个工作表：「家庭组总表」（每组 7 行一块，绿/橙配色）和「账号与AppleID」。注意 Swift 会把 `\r\n` 视为单个 `Character`，解析 CSV 时要当心（曾经出过 bug）。
- `SmartParser`：容错的粘贴解析，支持 `----`、`:`、`|`、`—`、空格等混合分隔符，带空格的 Base32 密钥，`2fa.live/tok/` 链接，Excel `mailto:` 链接清洗，以及 7 行家庭组块；同时负责到期简写（`1207`、`20270313`）的年份推断。
- `TOTPGenerator`（RFC 6238）、`ClipboardHelper`（统一复制格式 + 定时过期 + 仅限本机剪贴板）、`ReminderNotificationScheduler` + `Models/ExpiryReminder.swift`（到期提醒）、`Models/RegionHelper.swift`（地区 / 国旗 / 货币）。

### 视图
`App/MainTabView.swift` 是主 Tab 容器；`AccountVaultApp` 负责登录关卡（`AuthGateView`：Supabase 登录或离线模式）、Face ID 锁屏（带宽限期）和切后台模糊。视图按功能分目录放在 `Views/` 下，共享样式在 `Views/Components/Theme.swift`。

## 约束
- 不要往仓库提交真实账号数据：`.gitignore` 已屏蔽 `*.xlsx`、`*.csv`、`*.txt`。演示数据只用 `VaultStore.loadSyntheticDemoData()` 和测试里的 `example.com` 地址。
- 保持零第三方依赖，未签名自签安装的前提下也不使用需要特殊权限的能力（例如 iCloud 容器）。
