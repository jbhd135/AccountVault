# AccountVault（账号保险箱 · iOS）

一款零第三方依赖、纯原生 SwiftUI 开发的 iPhone 账号与家庭组管理工具，专门针对**日常多格式邮箱、2FA 动态验证码、外区 Apple ID 以及「1 Apple ID + 1 会员主号 + 5 子账号」家庭组**设计，支持 **GitHub 云端免费编译未签名 `.ipa`** 与 **iCloud Drive / OneDrive Excel 表格双向联动**。

---

## 核心功能一览

- **账号库（邮箱 & Apple ID）**
  - 毫秒级搜索邮箱、地区（如“土”“土耳其”）、密保、出生日期与备注；按地区 / 邮箱服务商 / 状态快速筛选。
  - **Apple ID 不含 2FA**，保留地区、生日与密保独立复制；邮箱账号内置实时 6 位 TOTP 动态码。
  - **统一格式一键复制**：
    ```text
    邮箱：xxx@gmail.com
    密码：xxxxxx
    谷歌身份验证码获取地址（浏览器回车可获得）：https://2fa.live/tok/XXXXXX
    ```
- **家庭组管理（1 订阅 Apple ID + 1 会员主号 + 5 子账号）**
  - 三层清晰卡片：绿条订阅 Apple ID、橙条会员主号、编号 `1~5` 子账号车位。
  - 自动识别 `1207`、`20270313` 等到期简写并计算剩余天数（7 天内橙色预警、已过期标红），支持 `+1月` 一键续期与单槽位快捷删除。
  - 搜任意子账号邮箱，直接定位所属家庭组并高亮该成员。
- **智能粘贴导入 & 自动排版**
  - 支持 `----`、`:`、`|`、`—`、空格等多种混合分隔符、带空格的 4×8 小写 Base32 密钥、`https://2fa.live/tok/...` 以及 Excel `mailto:` 超链接自动清洗。
  - 支持 **Excel 框选 7 行家庭组直接粘贴建组**，也支持直接导入现有 `.xlsx` / `.csv` 文件。
- **手机 + 电脑 Excel 网盘联动（零特殊苹果证书权限）**
  - 通过 iOS 系统「文件」App（Security-Scoped Bookmark）绑定 **iCloud Drive / OneDrive / Google Drive** 里的 Excel 文件，自签 `.ipa` 长期稳定不掉权限。
  - 原生导出 **双工作表 `.xlsx`**（`Sheet 1：家庭组总表` 含绿/橙分色 + `Sheet 2：账号与AppleID`）及 UTF-8 BOM `.csv`。
- **本地加密与隐私**
  - 本地数据使用 `CryptoKit` **AES-GCM-256** 加密保存，支持 Face ID / 设备密码锁（可设离开 30 秒 ~ 15 分钟内免重复验证）、切后台自动模糊、复制后 30/60 秒剪贴板自动过期清空，默认不经通用剪贴板同步到其他设备。

---

## 云端免费编译未签名 `.ipa` 步骤（无需 Mac）

> [!CAUTION]
> **隐私提醒**：GitHub 公开仓库可免费使用 macOS 云端构建，请**绝对不要**把你自己的真实 Excel/账号数据提交到公开仓库中（`.gitignore` 已默认屏蔽 `.xlsx`/`.csv`/`.txt`）。

1. **上传代码到 GitHub**
   - 在 GitHub 新建一个仓库（公开仓库可免费使用 GitHub Actions macOS Runner；私有仓库每月也含一定免费分钟数）。
   - 将本 `AccountVault` 目录推送到仓库的 `main` 分支：
     ```bash
     cd AccountVault
     git init -b main
     git add .
     git commit -m "Initial AccountVault iOS app"
     git remote add origin https://github.com/<你的用户名>/<仓库名>.git
     git push -u origin main
     ```
2. **等待云端自动编译（约 2~3 分钟）**
   - 打开仓库的 **Actions** 页面，自动触发 **Build Unsigned iOS IPA** 工作流（也可以随时点击右侧 **Run workflow** 手动触发）。
   - 工作流会自动运行单元测试（验证 2FA、多格式解析、7 行家庭组和 `.xlsx` 读写），然后编译打包 `AccountVault-unsigned.ipa`。
3. **下载并签名安装到 iPhone**
   - 在运行成功的 Workflow 页面底部 **Artifacts** 下载 `AccountVault-unsigned-ipa`，解压得到 `AccountVault-unsigned.ipa`。
   - 使用你自己的苹果开发者证书通过常用签名工具（如 **轻松签 / ESign、Sideloadly、爱思助手、Feather、Xcode** 等）签名并安装到 iPhone。

---

## 手机与电脑 Excel 联动使用方法

1. 打开 App 进入 **「设置」** Tab，点击 **「导出双工作表 Excel (.xlsx)」**，将其保存到你的 **iCloud Drive** 或 **OneDrive** 文件夹（例如 `iCloud Drive/AccountVault/accounts.xlsx`）。
2. 再点击 **「绑定网盘里的 Excel 文件」**，选中刚刚保存的那个 `.xlsx` 文件。
3. 以后你在 iPhone 上新增/修改/续期/删除，约 1.5 秒后会在后台自动写回网盘表格；在电脑上用 Excel / WPS 修改、新增或删除行后，回到 App 时会自动合并（也可手动点 **「立即双向同步网盘表格」**）。
   - 每次写回之前都会先读取表格，所以电脑上的修改不会被手机覆盖；两边同时改了同一行时，取修改时间较新的一方。
   - 表格最后一列 **「记录ID(勿改) / 组ID(勿改)」** 用于识别同一条记录，请不要修改或删除；电脑上新增的行留空即可。
   - 如果表格一次少了大量行（比如误删或换成旧表），App 不会跟着删除，并会提示你检查。

---

## Supabase 账号登录与多手机同步配置（3 分钟免费开启）

1. 前往 [supabase.com](https://supabase.com) 免费创建一个新项目。
2. 在项目左侧进入 **SQL Editor -> New query**，复制粘贴仓库中的 [`supabase/schema.sql`](supabase/schema.sql) 并点击 **Run**，创建带行级安全策略（RLS）的 `user_vaults` 表。
3. （推荐）在 **Authentication -> Providers -> Email** 中关闭 **Confirm email**，这样注册新账号后可直接免邮箱验证登录。
4. 在 **Project Settings -> API** 中复制 **Project URL** 和 **anon / publishable key**：
   - **方式 A（App 内直接填）**：打开 App 登录页点 **「配置 Supabase 服务器」** 填入保存；之后可点 **「复制配置口令（`avcfg://...`）」** 发给另一台手机一键导入。
   - **方式 B（编译内置）**：在 GitHub 仓库 **Settings -> Secrets and variables -> Actions** 添加 `SUPABASE_URL` 与 `SUPABASE_ANON_KEY`，后续 CI 编译的 `.ipa` 将自动预配置服务器地址。
5. 所有账号、密码、密保与 2FA 均在手机端使用 **PBKDF2-HMAC-SHA256 + AES-256-GCM** 端到端加密后再上传云端，服务端无法查看明文。

---

## 版本升级 / 换机数据恢复说明

- **同签名证书直接覆盖安装（不卸载旧版）**：iOS 自动保留应用沙盒与 Keychain，新版数据结构完全向后兼容，旧数据直接无损继承。
- **卸载重装 / 换签名证书 / 换新手机**：
  - 已登录 **Supabase 云端账号**：在新版或新手机上登录同一账号密码，自动从云端拉回并解密全部数据。
  - 离线用户：升级前在 **「设置」** Tab 点击 **「导出完整备份包（.json）」** 存至「文件 / iCloud Drive」，安装新版后点击 **「从备份包恢复 / 合并旧版数据」** 即可 100% 无损恢复。

