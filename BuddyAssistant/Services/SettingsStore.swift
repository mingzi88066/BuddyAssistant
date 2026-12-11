import Foundation

/// 平台接口配置。默认值来自 2026 年社区实测验证的 Buddy 加油站接口,
/// 全部可在"设置 → 接口配置"中修改 (平台接口调整时无需改代码)。
struct EndpointConfig: Codable, Equatable {
    /// 签到接口域名 (社区实测亦可用 https://copilot.tencent.com)
    var baseURL: String
    /// 网页登录起始页
    var loginURL: String
    /// 签到状态查询路径
    var rewardStatusPath: String
    var rewardStatusMethod: String
    /// 领取签到路径
    var claimPath: String
    var claimMethod: String
    /// 旅行接口域名 (与签到域名不同!)
    var travelBaseURL: String
    var travelStatusPath: String
    var travelClaimPath: String
    var travelDepartPath: String
    /// 备用授权站点: 登录页验证失败时自动跳这些站点提取 accessToken, 每行一个
    var alternateAuthOriginsRaw: String
    /// 附加请求头, 每行一条 "Key: Value"
    var extraHeadersRaw: String

    var needsConfig: Bool { rewardStatusPath.isEmpty || claimPath.isEmpty }

    func extraHeaders() -> [String: String] {
        var result: [String: String] = [:]
        for line in extraHeadersRaw.split(whereSeparator: { $0.isNewline }) {
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { continue }
            result[parts[0].trimmingCharacters(in: .whitespaces)] =
                parts[1].trimmingCharacters(in: .whitespaces)
        }
        return result
    }

    static let `default` = EndpointConfig(
        baseURL: "https://www.codebuddy.cn",
        loginURL: "https://www.workbuddy.cn",
        rewardStatusPath: "/v2/billing/meter/checkin-activity-status",
        rewardStatusMethod: "POST",
        claimPath: "/v2/billing/meter/daily-checkin",
        claimMethod: "POST",
        travelBaseURL: "https://www.workbuddy.cn",
        travelStatusPath: "/activity/growth/buddy/travel/status",
        travelClaimPath: "/activity/growth/buddy/travel/claim",
        travelDepartPath: "/activity/growth/buddy/travel/depart",
        alternateAuthOriginsRaw: "https://www.codebuddy.cn\nhttps://copilot.tencent.com",
        extraHeadersRaw: ""
    )
}

/// 应用设置: 本地持久化到 UserDefaults。
@MainActor
final class SettingsStore: ObservableObject {
    private struct Persisted: Codable {
        var endpoints: EndpointConfig
        var autoClaimEnabled: Bool
        var autoCheckIntervalMinutes: Int
        var minClaimIntervalMinutes: Int
        var travelEnabled: Bool
        var notificationsEnabled: Bool
    }

    private static let defaultsKey = "buddyassistant.settings.v1"

    @Published var endpoints: EndpointConfig { didSet { persist() } }
    @Published var autoClaimEnabled: Bool { didSet { persist() } }
    @Published var autoCheckIntervalMinutes: Int { didSet { persist() } }
    @Published var minClaimIntervalMinutes: Int { didSet { persist() } }
    @Published var travelEnabled: Bool { didSet { persist() } }
    @Published var notificationsEnabled: Bool { didSet { persist() } }

    /// 自动领取开关变化时由 AppModel 挂接, 用于刷新定时器
    var onAutoClaimChange: ((Bool) -> Void)?

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.defaultsKey),
           let stored = try? JSONDecoder().decode(Persisted.self, from: data) {
            endpoints = stored.endpoints
            autoClaimEnabled = stored.autoClaimEnabled
            autoCheckIntervalMinutes = stored.autoCheckIntervalMinutes
            minClaimIntervalMinutes = stored.minClaimIntervalMinutes
            travelEnabled = stored.travelEnabled
            notificationsEnabled = stored.notificationsEnabled
        } else {
            endpoints = .default
            autoClaimEnabled = false
            autoCheckIntervalMinutes = 60
            minClaimIntervalMinutes = 360
            travelEnabled = true
            notificationsEnabled = true
        }
    }

    private func persist() {
        let state = Persisted(
            endpoints: endpoints,
            autoClaimEnabled: autoClaimEnabled,
            autoCheckIntervalMinutes: autoCheckIntervalMinutes,
            minClaimIntervalMinutes: minClaimIntervalMinutes,
            travelEnabled: travelEnabled,
            notificationsEnabled: notificationsEnabled
        )
        if let data = try? JSONEncoder().encode(state) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
    }
}
