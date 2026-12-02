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
  - 本地数据使用 `CryptoKit` **AES-GCM-256** 加密保存，支持 Face ID / 设备密码锁、切后台自动模糊、复制后 30/60 秒剪贴板自动过期清空。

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

1. 打开 App 进入 **「网盘」** Tab，点击 **「导出双工作表 Excel (.xlsx)」**，将其保存到你的 **iCloud Drive** 或 **OneDrive** 文件夹（例如 `iCloud Drive/AccountVault/accounts.xlsx`）。
2. 再点击 **「绑定网盘里的 Excel 文件」**，选中刚刚保存的那个 `.xlsx` 文件。
3. 以后你在 iPhone 上新增/修改/续期/删除，都会自动写回网盘表格；在电脑上直接用 Excel / WPS 打开即可随时查看或修改，改完后在手机端点 **「立即双向同步网盘表格」** 即可合并最新数据。
