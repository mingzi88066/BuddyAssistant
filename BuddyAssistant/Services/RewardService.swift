import Foundation

/// Buddy 加油站奖励业务层。
/// 接口信息来源: 2026 年社区实测文章 (腾讯云开发者社区), 端点均可在设置中调整。
/// 判定原则: 绝不凭"请求已发出"判定成功 —— 成功必须由平台业务返回或复查状态确认。
@MainActor
final class RewardService {
    static let shared = RewardService()
    private init() {}

    struct ClaimResult {
        var outcome: ClaimOutcome
        var httpStatus: Int?
        var rawJSON: String
        var message: String?
    }

    // MARK: - 业务码常量 (社区实测)

    private static let codeAlreadyCheckedIn = 10001 // "今天已签到, 请明天再来" (HTTP 400)

    // MARK: - 每日签到: 状态查询

    func fetchCheckinStatus(accountId: UUID, config: EndpointConfig) async -> RewardSnapshot {
        guard !config.rewardStatusPath.isEmpty else {
            return RewardSnapshot(fetchedAt: Date(), canClaim: nil, todayCheckedIn: nil,
                                  streakDays: nil, balance: nil, confidence: .unknown,
                                  message: "未配置签到状态接口", rawJSON: "", httpStatus: 0)
        }
        guard let cred = credentials(for: accountId) else {
            return RewardSnapshot(fetchedAt: Date(), canClaim: nil, todayCheckedIn: nil,
                                  streakDays: nil, balance: nil, confidence: .unknown,
                                  message: "无登录凭据, 请先登录该账号", rawJSON: "", httpStatus: 0)
        }
        do {
            let resp = try await APIClient.shared.request(
                method: config.rewardStatusMethod,
                baseURL: config.baseURL,
                path: config.rewardStatusPath,
                authToken: cred.token,
                cookieHeader: cred.cookie,
                userId: cred.uid,
                extraHeaders: config.extraHeaders(),
                jsonBody: [:]
            )
            return Self.interpretCheckin(resp)
        } catch {
            return RewardSnapshot(fetchedAt: Date(), canClaim: nil, todayCheckedIn: nil,
                                  streakDays: nil, balance: nil, confidence: .unknown,
                                  message: error.localizedDescription, rawJSON: "", httpStatus: 0)
        }
    }

    // MARK: - 每日签到: 领取

    func claimCheckin(accountId: UUID, config: EndpointConfig) async -> ClaimResult {
        guard !config.claimPath.isEmpty else {
            return ClaimResult(outcome: .failed, httpStatus: nil, rawJSON: "", message: "未配置领取接口")
        }
        guard let cred = credentials(for: accountId) else {
            return ClaimResult(outcome: .notLoggedIn, httpStatus: nil, rawJSON: "", message: "无登录凭据, 请先登录")
        }
        do {
            let resp = try await APIClient.shared.request(
                method: config.claimMethod,
                baseURL: config.baseURL,
                path: config.claimPath,
                authToken: cred.token,
                cookieHeader: cred.cookie,
                userId: cred.uid,
                extraHeaders: config.extraHeaders(),
                jsonBody: [:]
            )
            return Self.interpretClaimResponse(resp)
        } catch {
            return ClaimResult(outcome: .networkError, httpStatus: nil, rawJSON: "",
                               message: error.localizedDescription)
        }
    }

    // MARK: - Buddy 旅行

    func fetchTravelStatus(accountId: UUID, config: EndpointConfig) async -> TravelSnapshot {
        let empty = TravelSnapshot(fetchedAt: Date(), state: nil, dailyLimitReached: nil,
                                   message: nil, rawJSON: "", httpStatus: 0)
        guard !config.travelStatusPath.isEmpty,
              let cred = credentials(for: accountId) else { return empty }
        do {
            let resp = try await APIClient.shared.request(
                method: "POST",
                baseURL: config.travelBaseURL,
                path: config.travelStatusPath,
                authToken: cred.token,
                cookieHeader: cred.cookie,
                userId: cred.uid,
                extraHeaders: config.extraHeaders(),
                jsonBody: [:]
            )
            return Self.interpretTravel(resp)
        } catch {
            var s = empty
            s.message = error.localizedDescription
            return s
        }
    }

    /// 通用旅行动作 (领取到达奖励 / 派出发)
    func travelAction(accountId: UUID, config: EndpointConfig, path: String) async -> ClaimResult {
        guard !path.isEmpty, let cred = credentials(for: accountId) else {
            return ClaimResult(outcome: .notLoggedIn, httpStatus: nil, rawJSON: "", message: "无登录凭据")
        }
        do {
            let resp = try await APIClient.shared.request(
                method: "POST",
                baseURL: config.travelBaseURL,
                path: path,
                authToken: cred.token,
                cookieHeader: cred.cookie,
                userId: cred.uid,
                extraHeaders: config.extraHeaders(),
                jsonBody: [:]
            )
            return Self.interpretClaimResponse(resp)
        } catch {
            return ClaimResult(outcome: .networkError, httpStatus: nil, rawJSON: "",
                               message: error.localizedDescription)
        }
    }

    // MARK: - 凭据与验证

    enum AuthMode: String {
        case token  // 仅 Authorization: Bearer
        case cookie // 仅 Cookie 头
        case both   // 两者都带 (默认)
    }

    private func credentials(for accountId: UUID) -> (token: String?, cookie: String?, uid: String?)? {
        let vault = SessionVault.shared
        let mode = AuthMode(rawValue: vault.authMode(for: accountId)) ?? .both
        let token = vault.bearerToken(for: accountId)
        let cookie = vault.cookieHeader(for: accountId)
        let uid = vault.userId(for: accountId)
        switch mode {
        case .token: return token != nil ? (token, nil, uid) : nil
        case .cookie: return cookie != nil ? (nil, cookie, uid) : nil
        case .both: return (token, cookie, uid)
        }
    }

    struct CredentialCheck {
        var ok: Bool
        var httpStatus: Int
        var message: String?
    }

    /// 用指定类型的凭据调一次签到状态接口, 判定凭据是否真实可用。
    /// 登录保存 / 手动粘贴 Token 前必须验证, 避免存入无效凭据 (HTTP 401 那种情况)。
    func verifyCredential(accountId: UUID, mode: AuthMode, config: EndpointConfig) async -> CredentialCheck {
        guard !config.rewardStatusPath.isEmpty else {
            return CredentialCheck(ok: false, httpStatus: 0, message: "未配置状态接口")
        }
        let vault = SessionVault.shared
        let token = mode != .cookie ? vault.bearerToken(for: accountId) : nil
        let cookie = mode != .token ? vault.cookieHeader(for: accountId) : nil
        let uid = vault.userId(for: accountId)
        guard token != nil || cookie != nil else {
            return CredentialCheck(ok: false, httpStatus: 0, message: "无凭据")
        }
        do {
            let resp = try await APIClient.shared.request(
                method: config.rewardStatusMethod,
                baseURL: config.baseURL,
                path: config.rewardStatusPath,
                authToken: token,
                cookieHeader: cookie,
                userId: uid,
                extraHeaders: config.extraHeaders(),
                jsonBody: [:]
            )
            let snap = Self.interpretCheckin(resp)
            let ok = snap.businessCode == 0
                || snap.businessCode == Self.codeAlreadyCheckedIn
                || snap.todayCheckedIn != nil
            return CredentialCheck(ok: ok, httpStatus: resp.httpStatus, message: snap.message)
        } catch {
            return CredentialCheck(ok: false, httpStatus: 0, message: error.localizedDescription)
        }
    }

    // MARK: - 解析: 签到状态

    static func interpretCheckin(_ resp: APIClient.Response) -> RewardSnapshot {
        var s = RewardSnapshot(fetchedAt: Date(), canClaim: nil, todayCheckedIn: nil,
                               streakDays: nil, balance: nil, confidence: .unknown,
                               message: nil, rawJSON: JSONExplorer.prettyJSON(resp.data),
                               httpStatus: resp.httpStatus)

        // 会话失效
        if resp.httpStatus == 401 || resp.httpStatus == 403 {
            s.message = "登录态失效 (HTTP \(resp.httpStatus)), 请重新登录, 或左滑账号手动粘贴 accessToken 和用户 ID (uid)"
            return s
        }
        guard let root = JSONExplorer.parse(resp.data) else {
            s.message = "返回内容不是 JSON (HTTP \(resp.httpStatus)), 请核对接口配置"
            return s
        }

        let code = JSONExplorer.asInt(JSONExplorer.find(root, names: ["code", "ret"]))
        s.businessCode = code
        let msg = JSONExplorer.asString(JSONExplorer.find(root, names: ["msg", "message"]))
        let data = JSONExplorer.find(root, names: ["data"]) as? [String: Any]
        fillDataFields(data, into: &s)

        // code 10001: 今天已签到 (HTTP 400 亦属正常业务返回)
        if code == codeAlreadyCheckedIn {
            s.todayCheckedIn = true
            s.canClaim = false
            s.confidence = .definitive
            s.message = msg
            return s
        }
        // 业务错误
        if let c = code, c != 0 {
            s.message = "业务返回异常 code=\(c) msg=\(msg ?? "-")"
            return s
        }
        // code == 0 或缺失 code: 以 data 为准
        s.message = msg
        s.confidence = s.todayCheckedIn != nil ? .definitive : .heuristic
        if s.todayCheckedIn == nil, let data, data.isEmpty {
            s.message = msg ?? "返回 data 为空, 无法判定签到状态"
        }
        s.canClaim = s.todayCheckedIn.map { !$0 }
        return s
    }

    private static func fillDataFields(_ data: [String: Any]?, into s: inout RewardSnapshot) {
        guard let data else { return }
        s.streakDays = JSONExplorer.asInt(JSONExplorer.find(data, names: ["streakdays", "streak", "consecutivedays"]))
        s.balance = JSONExplorer.asInt(JSONExplorer.find(data, names: ["balance", "points", "score", "credit"]))
        if let dates = JSONExplorer.find(data, names: ["checkindates", "dates"]) as? [Any] {
            let today = Self.todayString()
            let checked = dates.contains {
                if let str = JSONExplorer.asString($0) { return str.hasPrefix(today) }
                return false
            }
            s.todayCheckedIn = checked
        }
        if let b = JSONExplorer.asBool(JSONExplorer.find(data, names: ["todaycheckedin", "checkedintoday"])) {
            s.todayCheckedIn = b
        }
    }

    // MARK: - 解析: 领取响应

    static func interpretClaimResponse(_ resp: APIClient.Response) -> ClaimResult {
        let raw = JSONExplorer.prettyJSON(resp.data)

        if resp.httpStatus == 401 || resp.httpStatus == 403 {
            return ClaimResult(outcome: .notLoggedIn, httpStatus: resp.httpStatus, rawJSON: raw,
                               message: "登录态失效 (HTTP \(resp.httpStatus))")
        }
        if resp.httpStatus == 429 {
            return ClaimResult(outcome: .rateLimited, httpStatus: resp.httpStatus, rawJSON: raw,
                               message: "请求过于频繁, 已被限流")
        }
        if resp.httpStatus >= 500 {
            return ClaimResult(outcome: .serverError, httpStatus: resp.httpStatus, rawJSON: raw,
                               message: "服务器错误 HTTP \(resp.httpStatus)")
        }

        guard let root = JSONExplorer.parse(resp.data) else {
            // 2xx 但非 JSON: 视为失败, 留原始内容供排查
            let outcome: ClaimOutcome = (200..<300).contains(resp.httpStatus) ? .unverified : .failed
            return ClaimResult(outcome: outcome, httpStatus: resp.httpStatus, rawJSON: raw,
                               message: "返回内容不是 JSON")
        }

        let code = JSONExplorer.asInt(JSONExplorer.find(root, names: ["code", "ret"]))
        let msg = JSONExplorer.asString(JSONExplorer.find(root, names: ["msg", "message"]))

        // 幂等返回: 今日已签到
        if code == codeAlreadyCheckedIn {
            return ClaimResult(outcome: .alreadyClaimed, httpStatus: resp.httpStatus, rawJSON: raw,
                               message: msg ?? "今日已签到")
        }
        // 业务错误码
        if let c = code, c != 0 {
            return ClaimResult(outcome: .failed, httpStatus: resp.httpStatus, rawJSON: raw,
                               message: "code=\(c) \(msg ?? "")")
        }
        // 4xx 其他
        if !(200..<300).contains(resp.httpStatus) {
            return ClaimResult(outcome: .failed, httpStatus: resp.httpStatus, rawJSON: raw,
                               message: "HTTP \(resp.httpStatus) \(msg ?? "")")
        }

        // 2xx + code==0: 平台接受请求。最终结果仍需复查状态确认。
        let explicitOK = JSONExplorer.asBool(JSONExplorer.find(root, names: ["success", "issuccess"]))
        if explicitOK == false {
            return ClaimResult(outcome: .failed, httpStatus: resp.httpStatus, rawJSON: raw,
                               message: msg ?? "平台返回失败")
        }
        return ClaimResult(outcome: .success, httpStatus: resp.httpStatus, rawJSON: raw, message: msg)
    }

    // MARK: - 解析: 旅行状态

    static func interpretTravel(_ resp: APIClient.Response) -> TravelSnapshot {
        var s = TravelSnapshot(fetchedAt: Date(), state: nil, dailyLimitReached: nil,
                               message: nil, rawJSON: JSONExplorer.prettyJSON(resp.data),
                               httpStatus: resp.httpStatus)
        if resp.httpStatus == 401 || resp.httpStatus == 403 {
            s.message = "登录态失效"
            return s
        }
        guard let root = JSONExplorer.parse(resp.data) else {
            s.message = "返回内容不是 JSON, 旅行功能可能已调整 (不影响签到主流程)"
            return s
        }
        let code = JSONExplorer.asInt(JSONExplorer.find(root, names: ["code", "ret"]))
        s.message = JSONExplorer.asString(JSONExplorer.find(root, names: ["msg", "message"]))
        if let c = code, c != 0 { return s }
        if let data = JSONExplorer.find(root, names: ["data"]) as? [String: Any] {
            s.state = JSONExplorer.asString(JSONExplorer.find(data, names: ["state", "status"]))
            s.dailyLimitReached = JSONExplorer.asBool(JSONExplorer.find(data, names: ["dailylimitreached", "limitreached"]))
        }
        return s
    }

    // MARK: - 日期工具

    /// 平台为中文服务, 以东八区日期计算 "今天"
    static func todayString() -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let comps = calendar.dateComponents([.year, .month, .day], from: Date())
        return String(format: "%04d-%02d-%02d", comps.year ?? 0, comps.month ?? 0, comps.day ?? 0)
    }
}
