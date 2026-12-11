# 构建与 IPA 出包指南

## 前提条件 (缺一不可)

| 项 | 要求 |
|---|---|
| 硬件 | 一台 Mac (或 macOS 虚拟机/云 Mac, 但 iCloud Keychain 功能受限) |
| 系统 | macOS 13+ |
| Xcode | Xcode 15+ (App Store 下载) |
| Apple 账号 | 免费 Apple ID 即可真机调试 (7 天有效期); 正式分发需 Apple Developer Program ($99/年) |
| XcodeGen | `brew install xcodegen` |

> 本项目在 Windows 环境中开发, Windows 无法编译 iOS 应用或生成签名 IPA —— 这一步必须在 Mac 上完成。

## 步骤一: 生成 Xcode 工程

```bash
cd BuddyAssistant
xcodegen generate          # 生成 BuddyAssistant.xcodeproj
```

## 步骤二: 配置签名

1. 打开 `BuddyAssistant.xcodeproj`
2. 选中 target `BuddyAssistant` → Signing & Capabilities
3. 勾选 "Automatically manage signing", 选择你的 Team
4. 把 Bundle Identifier 改成唯一值, 如 `com.yourname.buddyassistant`

## 步骤三: 真机运行 (开发验证)

- iPhone 用数据线连接 Mac → Xcode 顶部选择该设备 → `Cmd + R`
- 首次安装需在 iPhone: 设置 → 通用 → VPN与设备管理 → 信任开发者证书

## 步骤四: 导出 IPA

命令行方式:

```bash
xcodebuild archive \
  -project BuddyAssistant.xcodeproj \
  -scheme BuddyAssistant \
  -configuration Release \
  -archivePath build/BuddyAssistant.xcarchive

xcodebuild -exportArchive \
  -archivePath build/BuddyAssistant.xcarchive \
  -exportPath build/ipa \
  -exportOptionsPlist ExportOptions.plist
```

先把 `ExportOptions.plist` 里的 `YOUR_TEAM_ID` 换成你的 Team ID (Xcode → Settings → Accounts 可查), 分发方式可选:
- `development` — 开发者设备安装 (测试用)
- `ad-hoc` — 注册 UDID 的设备
- `app-store` — 上 TestFlight / App Store

Xcode 图形方式: Product → Archive → Organizer → Distribute App, 按引导导出即可。

产出: `build/ipa/BuddyAssistant.ipa`

## 步骤五: 安装到 iPhone

- 开发阶段: Xcode 直接 Cmd+R, 或 Apple Configurator / `ideviceinstaller`
- TestFlight: 上传到 App Store Connect → TestFlight 分发 (最方便, 无需 UDID)

## 常见问题

- **`xcodegen: command not found`** → `brew install xcodegen`
- **签名报错 "No profiles"** → Bundle ID 与 Team 不匹配, 检查步骤二
- **BGTaskScheduler 注册失败日志** → 确认 Info.plist 的 `BGTaskSchedulerPermittedIdentifiers` 已含 `com.buddyassistant.autoclaim.refresh` (XcodeGen 已配置)
- **后台刷新不触发** → 设置 → 通用 → 后台 App刷新 需开启; 且系统按习惯调度, 不保证准点 (详见 App 设置页说明)
