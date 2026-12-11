# Buddy助手 (BuddyAssistant)

一款原生 iOS (Swift + SwiftUI) 应用, 用于管理多个 WorkBuddy 账号并自动领取「Buddy 加油站」每日签到奖励。

> **重要 — 交付边界说明 (请先读)**
>
> 1. 本仓库交付的是**完整可编译的 Xcode 项目源码** (SwiftUI, iOS 16+)。**IPA 安装包必须在 macOS + Xcode 上编译签名生成**, 本项目在 Windows 环境开发, 无法在此产出 IPA。构建步骤见 `BUILD_GUIDE.md`, 全程约 10 分钟。
> 2. 平台接口信息来自 **2026 年社区实测公开文章** (腾讯云开发者社区), 已预填到 App 的接口配置中。若平台已调整接口, 在 App「设置 → 接口配置」里改 URL 即可, 无需改代码。详见 `API_NOTES.md`。
> 3. 本项目**不伪造任何登录状态和领取结果**: 领取成功必须由平台业务返回 (`code: 0`) + 复查状态接口 (`today_checked_in`) 双重确认; 无法确认时显示「结果未确认」而非谎报成功。

---

## 功能清单

| 模块 | 说明 |
|---|---|
| 多账号管理 | 添加/删除/切换账号, 每个账号独立卡片, 显示登录状态、奖励状态、上次领取时间与结果 |
| 登录 | 内置浏览器 (WKWebView) 网页登录, 自动捕获 accessToken (JWT) 与 Cookie; 支持手动粘贴 Token 兜底; **密码不落盘, 凭据只存 iOS Keychain** |
| 会话保存 | 重启自动恢复; 登录失效自动标记并提示重登 |
| 账号隔离 | 每个账号凭据按 UUID 独立存 Keychain; 网络请求显式携带指定账号的 Bearer/Cookie, 不使用共享 CookieStorage; 切换账号时 WebView 会话清空重灌 |
| 奖励查询 | 先查状态 (`checkin-activity-status`): `today_checked_in` / `streak_days` / `balance` |
| 一键领取 | 已签 → 幂等跳过不发请求; 未签 → 领取 (`daily-checkin`) → **复查状态确认** → 记录/通知 |
| 自动领取 | 前台定时器 (可配间隔) + 系统后台刷新 (BGAppRefreshTask, 限制见设置页) |
| Buddy 旅行 | 到达自动领取 / 空闲且未达上限自动派遣 (可开关, 失败不影响签到主流程) |
| 防重复提交 | 同账号同刻只处理一次; 冷却时间; 已签账号不发领取请求; 业务码 10001 (已签) 幂等处理 |
| 领取记录 | 记录账号/时间/类型/结果/奖励/失败原因/HTTP 状态/**平台原始返回**; 支持按账号筛选 |
| 通知 | 领取成功/失败本地通知 |

## 项目结构

```
BuddyAssistant/
├── project.yml                 # XcodeGen 工程定义 (生成 .xcodeproj)
├── ExportOptions.plist         # xcodebuild 导出 IPA 配置模板
├── BUILD_GUIDE.md              # 编译 / 签名 / 出 IPA 完整步骤
├── API_NOTES.md                # 接口来源、字段、已知坑、需人工核实的事项
├── TEST_PLAN.md                # 12 项测试用例 + 真机测试报告模板
└── BuddyAssistant/
    ├── App/BuddyAssistantApp.swift   # 入口 / AppDelegate / AppModel
    ├── Models/Models.swift           # 账号 / 状态 / 记录模型
    ├── Services/
    │   ├── KeychainService.swift     # Keychain 封装 (凭据永不明文)
    │   ├── SessionVault.swift        # 按账号隔离的凭据保险库 + WebView 会话切换
    │   ├── APIClient.swift           # 无共享 Cookie 的独立 HTTP 客户端
    │   ├── RewardService.swift       # 签到查询/领取/旅行 + 平台返回解析
    │   ├── AutoClaimEngine.swift     # 领取引擎 (顺序执行/重试/防重/复查)
    │   ├── BackgroundRefreshManager.swift
    │   ├── NotificationService.swift
    │   ├── AccountStore.swift / HistoryStore.swift / SettingsStore.swift
    │   └── JSONExplorer.swift        # 容错 JSON 解析
    └── Views/                        # 首页 / 账号 / 记录 / 设置 四个 Tab + 登录 WebView
```

## 设计要点

- **账号隔离**: 请求层 `APIClient` 关闭了系统 Cookie 自动附带, 每个请求的 `Authorization: Bearer` / `Cookie` 头来自指定账号的 Keychain 条目 —— 物理上不存在串号可能。
- **成功判定链**: `查询状态 (未签) → 发领取请求 (code=0) → 复查状态 (today_checked_in=true)` 三步齐备才显示「领取成功」。任何一步存疑显示「结果未确认/失败原因」。
- **幂等**: `code: 10001` (今天已签到, HTTP 400) 是正常业务返回, 被正确归类为「今日已领取」而非错误。
- **iOS 后台限制如实说明**: 不夸大后台刷新能力, 应用彻底被杀后无法后台领取 —— 这是 iOS 平台约束, 见设置页说明。
- **合规**: 只操作本人账号、使用正常登录凭据、不绕过验证码/风控; 自动领取有频率限制且遵循幂等, 不轰炸接口。

## 快速开始

1. 在 macOS 上: `brew install xcodegen && cd BuddyAssistant && xcodegen generate`
2. 打开 `BuddyAssistant.xcodeproj`, 选择你的签名 Team, 连接 iPhone, Cmd+R。
3. 首次使用: 「账号」页添加账号 → 网页登录 → 回到「首页」点「立即领取」验证闭环。

详细步骤、命令行出 IPA、TestFlight 分发见 **BUILD_GUIDE.md**; 上线前人工核验接口见 **API_NOTES.md**; 验收清单见 **TEST_PLAN.md**。
