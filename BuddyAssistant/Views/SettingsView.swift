import SwiftUI

/// 设置页: 自动领取 / 刷新间隔 / 通知 / 接口配置 / 后台限制说明
struct SettingsView: View {
    @EnvironmentObject var settings: SettingsStore

    var body: some View {
        NavigationStack {
            Form {
                autoClaimSection
                notificationSection
                endpointSection
                backgroundLimitsSection
                complianceSection
            }
            .navigationTitle("设置")
        }
    }

    // MARK: - 自动领取

    private var autoClaimSection: some View {
        Section("自动领取") {
            Toggle("开启自动领取", isOn: $settings.autoClaimEnabled)

            if settings.autoClaimEnabled {
                Picker("检查间隔 (前台)", selection: $settings.autoCheckIntervalMinutes) {
                    Text("15 分钟").tag(15)
                    Text("30 分钟").tag(30)
                    Text("60 分钟").tag(60)
                    Text("3 小时").tag(180)
                    Text("6 小时").tag(360)
                }

                Picker("领取冷却 (同一账号两次领取最小间隔)", selection: $settings.minClaimIntervalMinutes) {
                    Text("1 小时").tag(60)
                    Text("6 小时").tag(360)
                    Text("12 小时").tag(720)
                    Text("24 小时 (推荐)").tag(1440)
                }

                Toggle("Buddy 旅行 (到达领取/自动派遣)", isOn: $settings.travelEnabled)

                Text("前台运行时按检查间隔定时执行; 应用退到后台时依赖系统后台刷新 (不保证准点, 详见下方说明)。检测到可领取时自动执行, 已领取的账号直接跳过, 不发重复请求。")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
        }
        .onChange(of: settings.autoClaimEnabled) { enabled in
            if enabled {
                Task { _ = await NotificationService.shared.requestAuthorization() }
            }
        }
    }

    // MARK: - 通知

    private var notificationSection: some View {
        Section("通知") {
            Toggle("领取结果通知", isOn: $settings.notificationsEnabled)
                .onChange(of: settings.notificationsEnabled) { enabled in
                    if enabled {
                        Task { _ = await NotificationService.shared.requestAuthorization() }
                    }
                }
        }
    }

    // MARK: - 接口配置

    private var endpointSection: some View {
        Section {
            TextField("签到接口域名", text: $settings.endpoints.baseURL)
                .keyboardType(.URL)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            TextField("签到状态查询路径", text: $settings.endpoints.rewardStatusPath)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            TextField("领取签到路径", text: $settings.endpoints.claimPath)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)

            TextField("网页登录起始页", text: $settings.endpoints.loginURL)
                .keyboardType(.URL)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)

            TextField("备用授权站点 (每行一个, 登录验证时自动依次提取)", text: $settings.endpoints.alternateAuthOriginsRaw)
                .keyboardType(.URL)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)

            TextField("旅行接口域名", text: $settings.endpoints.travelBaseURL)
                .keyboardType(.URL)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            TextField("旅行状态路径", text: $settings.endpoints.travelStatusPath)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            TextField("旅行领取路径", text: $settings.endpoints.travelClaimPath)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            TextField("旅行派遣路径", text: $settings.endpoints.travelDepartPath)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)

            TextField("附加请求头 (每行一条 \"Key: Value\")", text: $settings.endpoints.extraHeadersRaw)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
        } header: {
            Text("接口配置 (已预填社区实测端点)")
        } footer: {
            Text("默认端点来自 2026 年社区实测: 状态查询 POST /v2/billing/meter/checkin-activity-status, 领取 POST /v2/billing/meter/daily-checkin, 认证头 Authorization: Bearer <accessToken>。若平台调整接口, 请用抓包工具核对后在此更新, 无需改代码。签到域名与旅行域名不同是正常现象。")
        }
    }

    // MARK: - iOS 后台限制说明 (如实)

    private var backgroundLimitsSection: some View {
        Section("iOS 后台运行限制 (重要)") {
            VStack(alignment: .leading, spacing: 8) {
                Label("系统后台刷新 (BGAppRefreshTask)", systemImage: "arrow.triangle.2.circlepath")
                    .font(.subheadline.weight(.medium))
                Text("由系统按 App 使用习惯/电量/网络自行调度, 不保证准点, 可能间隔数小时甚至不触发。")
                    .font(.footnote)
                    .foregroundColor(.secondary)

                Label("应用被彻底杀掉后", systemImage: "xmark.circle")
                    .font(.subheadline.weight(.medium))
                Text("普通 App 不会在后台继续运行, 后台刷新也不会触发。任何声称\"杀掉后仍可无限后台领取\"的说法都是不成立的。")
                    .font(.footnote)
                    .foregroundColor(.secondary)

                Label("最可靠的方案", systemImage: "hand.tap")
                    .font(.subheadline.weight(.medium))
                Text("每天点开一次 App —— 启动时会自动检查全部账号并领取, 前台定时器也会持续工作。开启通知后即使领取失败也会第一时间告知原因。")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
            .padding(.vertical, 4)
        }
    }

    // MARK: - 合规声明

    private var complianceSection: some View {
        Section("合规声明") {
            Text("本工具仅管理你本人的 WorkBuddy 账号, 使用正常登录凭据调用平台已开放的接口, 不绕过任何验证码/风控/反机器人机制, 不支持也不鼓励非本人账号的操作。请遵守 WorkBuddy 平台服务条款; 若平台规则禁止自动化领取, 请停止使用对应功能。")
                .font(.footnote)
                .foregroundColor(.secondary)
            Text("Buddy助手 v1.0.0")
                .font(.caption)
                .foregroundColor(.secondary)
        }
    }
}
