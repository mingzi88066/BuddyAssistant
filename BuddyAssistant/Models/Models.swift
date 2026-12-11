import Foundation

// MARK: - 账号

/// 一个 WorkBuddy 平台账号。凭据 (Bearer Token / Cookie) 存在 Keychain 中, 按账号严格隔离。
struct WBAccount: Identifiable, Codable, Hashable {
    let id: UUID
    var displayName: String
    var note: String
    var createdAt: Date
    var lastClaimAt: Date?
    var lastClaimOutcome: ClaimOutcome?

    init(displayName: String, note: String = "") {
        self.id = UUID()
        self.displayName = displayName
        self.note = note
        self.createdAt = Date()
    }
}

// MARK: - 登录状态

enum LoginState: String, Codable {
    case unknown    // 尚未校验
    case loggedIn   // 会话最近一次校验有效
    case expired    // 曾登录, 校验发现凭据失效
    case loggedOut  // 用户主动退出

    var label: String {
        switch self {
        case .unknown: return "未校验"
        case .loggedIn: return "已登录"
        case .expired: return "登录失效"
        case .loggedOut: return "已退出"
        }
    }
}

// MARK: - 领取结果

enum ClaimOutcome: String, Codable {
    case success        // 平台返回成功, 且复查状态确认
    case alreadyClaimed // 平台确认今日已领取 (幂等返回, 非错误)
    case unverified     // 平台疑似成功, 但复查无法确认 —— 绝不谎报成功
    case failed         // 平台明确返回失败
    case networkError   // 网络异常
    case notLoggedIn    // 凭据缺失或失效
    case rateLimited    // 触发频率/次数限制
    case serverError    // 服务器 5xx

    var label: String {
        switch self {
        case .success: return "领取成功"
        case .alreadyClaimed: return "今日已领取"
        case .unverified: return "结果未确认"
        case .failed: return "领取失败"
        case .networkError: return "网络异常"
        case .notLoggedIn: return "登录失效"
        case .rateLimited: return "触发频率限制"
        case .serverError: return "服务器错误"
        }
    }

    var isSuccessful: Bool { self == .success || self == .alreadyClaimed }
}

// MARK: - 奖励快照 (Buddy 加油站每日签到)

struct RewardSnapshot: Codable {
    var fetchedAt: Date
    var canClaim: Bool?          // nil = 无法判定
    var todayCheckedIn: Bool?
    var streakDays: Int?         // 连续签到天数
    var balance: Int?            // 积分余额
    var confidence: RewardConfidence
    var message: String?
    var rawJSON: String          // 平台原始返回, 便于人工核对
    var httpStatus: Int
    var businessCode: Int? = nil // 平台业务码 (code 字段)

    var isSessionInvalid: Bool { httpStatus == 401 || httpStatus == 403 }

    var statusSummary: String {
        var parts: [String] = []
        if let t = todayCheckedIn { parts.append(t ? "今日已签到" : "今日未签到") }
        if let s = streakDays { parts.append("连续\(s)天") }
        if let b = balance { parts.append("余额\(b)") }
        if parts.isEmpty { parts.append(message ?? "状态未知") }
        return parts.joined(separator: " · ")
    }
}

enum RewardConfidence: String, Codable {
    case definitive  // 字段语义明确 (如 today_checked_in / code)
    case heuristic   // 关键词推断, 需人工核对
    case unknown     // 无法解析
}

// MARK: - Buddy 旅行快照

struct TravelSnapshot: Codable {
    var fetchedAt: Date
    var state: String?           // idle / traveling / arrived
    var dailyLimitReached: Bool?
    var message: String?
    var rawJSON: String
    var httpStatus: Int

    var isSessionInvalid: Bool { httpStatus == 401 || httpStatus == 403 }
}

// MARK: - 领取记录

enum RecordKind: String, Codable {
    case checkin       // 每日签到领取
    case travelClaim   // 旅行到达领取
    case travelDepart  // 派 Buddy 出发

    var label: String {
        switch self {
        case .checkin: return "每日签到"
        case .travelClaim: return "旅行领取"
        case .travelDepart: return "派 Buddy 出发"
        }
    }
}

enum RecordSource: String, Codable {
    case manual      // 手动点击
    case auto        // 前台自动定时
    case background  // 系统后台刷新
}

struct ClaimRecord: Identifiable, Codable, Hashable {
    let id: UUID
    var accountId: UUID
    var accountName: String
    var kind: RecordKind
    var at: Date
    var outcome: ClaimOutcome
    var rewardSummary: String?
    var failureReason: String?
    var httpStatus: Int?
    var responseExcerpt: String?
    var source: RecordSource

    init(accountId: UUID, accountName: String, kind: RecordKind, outcome: ClaimOutcome,
         rewardSummary: String? = nil, failureReason: String? = nil,
         httpStatus: Int? = nil, responseExcerpt: String? = nil, source: RecordSource) {
        self.id = UUID()
        self.accountId = accountId
        self.accountName = accountName
        self.kind = kind
        self.at = Date()
        self.outcome = outcome
        self.rewardSummary = rewardSummary
        self.failureReason = failureReason
        self.httpStatus = httpStatus
        self.responseExcerpt = responseExcerpt
        self.source = source
    }
}
