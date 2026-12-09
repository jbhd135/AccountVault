# AccountVault（账号保险箱）— Claude Code 项目说明

iOS 17+ SwiftUI 单机 App：管理邮箱 / Apple ID 账号、家庭组（5x / 20x / Pro）、2FA、临期提醒；
可选 Supabase 端到端加密云同步，以及 iCloud Drive / OneDrive 上 Excel / CSV 表格的双向同步。
界面文案、注释、提交信息一律用**中文**。

## 构建与测试

Xcode 工程由 XcodeGen 生成，`*.xcodeproj` 不入库（见 `.gitignore`）。

```bash
brew install xcodegen          # 首次
xcodegen generate              # 改了 project.yml 或新增/删除文件后都要重新生成
xcodebuild test -project AccountVault.xcodeproj -scheme AccountVault \
  -destination 'platform=iOS Simulator,name=iPhone 16' CODE_SIGNING_ALLOWED=NO
```

- 新增 / 删除 / 重命名 Swift 文件后必须重新 `xcodegen generate`，否则 Xcode 看不到。
- CI：`.github/workflows/build-ipa.yml`（push 到 main、`v*` 标签、或手动 workflow_dispatch 触发）
  跑单元测试 → 打无签名 IPA → 上传为 Artifact；推 `v*` 标签会自动建 Release 并附 IPA。
- CI 里 `git diff --exit-code AccountVault/Info.plist`：不要让 xcodegen 改动 Info.plist。
- 发版时在 `project.yml` 同时递增 `MARKETING_VERSION` 与 `CURRENT_PROJECT_VERSION`。

## 代码结构

| 目录 | 内容 |
|---|---|
| `App/` | 入口 `AccountVaultApp`（锁屏 / 隐私遮罩 / scenePhase）、`MainTabView`（账号库 / 家庭组 / 临期提醒 / 设置；导入为 `+` 菜单弹出页） |
| `Store/VaultStore.swift` | 唯一的 `@MainActor ObservableObject`，所有增删改都走这里 |
| `Models/` | `AccountModels`（AccountRecord、FamilyGroup、VaultSettings…）、`RegionHelper`（含 `ExpiryDateHelper`）、临期提醒、家庭关系索引 |
| `Core/` | 加密存储、Supabase、Excel/CSV 编解码、`FileSyncEngine`（表格三方合并）、智能粘贴解析、TOTP、提醒通知 |
| `Views/Components/Theme.swift` | 设计规范：`vaultCard()`、`TagPill`、`MonogramAvatar`、`EmptyStateView`、`CountdownRing` 等，新界面优先复用 |
| `AccountVaultTests/` | 解析、TOTP、家庭组、Excel、文件同步等单元测试 |

## 必须遵守的约定

- **改数据后调用 `persist()`**：它负责本地加密保存、防抖写回网盘表格（`scheduleFileSync`）、云同步与提醒刷新。
  只想本地保存、不触发同步时用 `persist(triggerCloudSync: false)`。
- **改动记录要更新 `updatedAt = Date()`**：云端合并（`VaultMergeEngine`）和表格合并都按它判断新旧。
- **删除要写墓碑**：`deletedRecordIDs` / `deletedFamilyGroupIDs`，否则会被云端或表格“复活”。
  删除 / 续期 / 切换状态这类一键操作通过 `showToast(_:action: ToastAction(...))` 提供「撤销」。
- **日期**统一用 `ExpiryDateHelper`，存储格式 `YYYY/MM/DD`；续期用 `renewFromToday`（未过期顺延、已过期从今天起算）。
- **表格同步**：导出的表格末列「记录ID(勿改) / 组ID(勿改)」是识别同一条记录的依据；
  修改 `ExcelCodec` 的列时，同步检查 `accountRowCells`、`familyBlockRows`、`familyFingerprintColumns`，
  并保证家庭组里表格不承载的字段在 `FileSyncEngine.applyFileGroup` 中被保留。
- **Face ID** 走 `setFaceIDEnabled` / `handleScenePhase`，验证失败保持锁定（fail closed），不要改成放行。
- 剪贴板一律经 `store.copy(_:label:)`（处理自动过期与“仅本机”选项），不要直接写 `UIPasteboard`。

## 已知坑

- Swift 把 `"\r\n"` 当作**一个** `Character`，逐字符解析 CSV / 文本时要同时判断 `"\n"` 和 `"\r\n"`。
- `Task.detached` 里只做纯计算和文件 IO（`BoundFileIO`），结果回到主线程再改 `VaultStore`。
- 安全域文件（网盘书签）访问前后要 `startAccessingSecurityScopedResource` / `stop…`。
- 不要提交任何真实账号导出（`.xlsx` / `.csv` / `.txt` 已被忽略）或 Supabase 密钥；
  CI 的 Supabase 配置来自仓库 Secrets `SUPABASE_URL` / `SUPABASE_ANON_KEY`。

## 工作流程

- 在分支上开发，开 PR 合并到 `main`；合并后 CI 自动产出 IPA（Actions → 最新一次运行 → Artifacts）。
- 改完逻辑补对应单元测试；UI 改动尽量复用 `Theme.swift` 组件，保持卡片 / 标签风格一致。
