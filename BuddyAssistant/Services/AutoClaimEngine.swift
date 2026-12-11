import Foundation

/// 领取引擎: 按账号顺序处理 (查询 → 判断 → 领取 → 复查确认 → 记录/通知)。
/// - 同一账号同一时刻只处理一次 (防重复提交)
/// - 账号之间间隔 2 秒, 避免高频请求
/// - 网络层失败自动重试 (最多 2 次, 退避 3 秒)
/// - 成功判定: 平台业务返回 + 复查状态双重确认
@MainActor
final class AutoClaimEngine: ObservableObject {
    enum Phase: Equatable {
        case idle, checking, claiming, verifying, done, failed, skipped, notConfigured
    }

    struct AccountProgress: Equatable {
        var phase: Phase = .idle
        var message: String?
    }

    private let accounts: AccountStore
    private let history: HistoryStore
    private let settings: SettingsStore
    private let service: RewardService

    @Published var progress: [UUID: AccountProgress] = [:]
    @Published var isRunning = false
    @Published var lastRunDate: Date?

    private var inFlight = Set<UUID>()
    private var timer: Timer?

    init(accounts: AccountStore, history: HistoryStore, settings: SettingsStore,
         service: RewardService = .shared) {
        self.accounts = accounts
        self.history = history
        self.settings = settings
        self.service = service
    }

    // MARK: - 前台自动定时

    func updateAutoTimer() {
        timer?.invalidate()
        timer = nil
        guard settings.autoClaimEnabled else { return }
        let interval = TimeInterval(max(15, settings.autoCheckIntervalMinutes) * 60)
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.runOnce(source: .auto)
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    // MARK: - 单账号操作 (UI 手动入口)

    func checkSingle(_ account: WBAccount) async {
        guard !inFlight.contains(account.id) else { return }
        inFlight.insert(account.id)
        defer { inFlight.remove(account.id) }
        progress[account.id] = .init(phase: .checking, message: "正在查询")
        let snapshot = await fetchWithRetry(accountId: account.id)
        accounts.applyRewardSnapshot(snapshot, to: account.id)
        progress[account.id] = .init(phase: .done, message: snapshot.statusSummary)
    }

    func claimSingle(_ account: WBAccount) async {
        await process(account, source: .manual, force: true)
    }

    // MARK: - 批量执行 (一键领取全部 / 自动)

    func runOnce(source: RecordSource, targets: [WBAccount]? = nil) async {
        guard !isRunning else { return }
        let list = targets ?? accounts.activeAccounts
        guard !list.isEmpty else { return }
        isRunning = true
        defer {
            isRunning = false
            lastRunDate = Date()
        }
        for (index, account) in list.enumerated() {
            await process(account, source: source, force: false)
            if index < list.count - 1 {
                try? await Task.sleep(nanoseconds: 2_000_000_000) // 账号间礼貌间隔
            }
        }
    }

    // MARK: - 核心流程

    private func process(_ account: WBAccount, source: RecordSource, force: Bool) async {
        guard !inFlight.contains(account.id) else { return }
        inFlight.insert(account.id)
        defer { inFlight.remove(account.id) }

        guard !settings.endpoints.needsConfig else {
            progress[account.id] = .init(phase: .notConfigured, message: "接口未配置")
            return
        }

        // 冷却检查 (仅自动流程; 手动领取由用户自主决定)
        if !force, let last = account.lastClaimAt,
           Date().timeIntervalSince(last) < TimeInterval(settings.minClaimIntervalMinutes * 60) {
            progress[account.id] = .init(phase: .skipped, message: "冷却期内, 跳过本次")
            return
        }

        // 1. 查询状态
        progress[account.id] = .init(phase: .checking, message: "正在查询奖励状态")
        let before = await fetchWithRetry(accountId: account.id)
        accounts.applyRewardSnapshot(before, to: account.id)

        if before.isSessionInvalid {
            accounts.setLoginState(.expired, for: account.id)
            let hint = "登录态失效 (HTTP \(before.httpStatus))。请: 1) 账号页左滑→重登 (登录时自动验证凭据); 2) 或左滑→Token 手动粘贴 accessToken。"
            progress[account.id] = .init(phase: .failed, message: hint)
            await record(account, kind: .checkin, outcome: .notLoggedIn, summary: nil,
                         reason: hint, httpStatus: before.httpStatus,
                         raw: before.rawJSON, source: source)
            await notify(account.displayName, outcome: .notLoggedIn, message: "登录失效, 请重新登录或粘贴 Token")
            return
        }

        var checkinOutcome: ClaimOutcome?
        if before.todayCheckedIn == true {
            // 已签 → 幂等跳过, 不发领取请求
            checkinOutcome = .alreadyClaimed
            progress[account.id] = .init(phase: .done, message: before.statusSummary)
        } else if before.todayCheckedIn == false {
            // 2. 领取
            progress[account.id] = .init(phase: .claiming, message: "正在领取奖励")
            let claim = await service.claimCheckin(accountId: account.id, config: settings.endpoints)

            // 3. 复查确认 (绝不凭请求发出判定成功)
            var final = claim
            if claim.outcome == .success || claim.outcome == .unverified {
                progress[account.id] = .init(phase: .verifying, message: "正在复查确认")
                let after = await service.fetchCheckinStatus(accountId: account.id, config: settings.endpoints)
                accounts.applyRewardSnapshot(after, to: account.id)
                if after.todayCheckedIn == true {
                    final.outcome = .success
                    if final.message == nil { final.message = after.statusSummary }
                } else if claim.outcome == .success {
                    final.outcome = .unverified
                    final.message = "平台返回成功, 但复查未能确认签到状态, 请人工核对"
                }
            }
            checkinOutcome = final.outcome
            accounts.markClaimAttempt(account.id, outcome: final.outcome)
            await record(account, kind: .checkin, outcome: final.outcome,
                         summary: before.statusSummary.isEmpty ? "每日签到" : before.statusSummary,
                         reason: final.outcome.isSuccessful ? nil : final.message,
                         httpStatus: final.httpStatus, raw: final.rawJSON, source: source)
            progress[account.id] = .init(phase: final.outcome.isSuccessful ? .done : .failed,
                                         message: final.message ?? final.outcome.label)
            await notify(account.displayName, outcome: final.outcome, message: final.message)
        } else {
            progress[account.id] = .init(phase: .failed,
                                         message: before.message ?? "奖励状态无法判定")
        }

        // 4. 旅行 (可选附加收益, 失败不影响签到判定)
        if settings.travelEnabled {
            await processTravel(account, source: source)
        }

        _ = checkinOutcome // 供调试断点
    }

    // MARK: - 旅行

    private func processTravel(_ account: WBAccount, source: RecordSource) async {
        guard !settings.endpoints.travelStatusPath.isEmpty else { return }
        let status = await service.fetchTravelStatus(accountId: account.id, config: settings.endpoints)
        guard status.httpStatus != 0, !status.isSessionInvalid else { return } // 接口不可用则静默跳过

        switch (status.state ?? "").lowercased() {
        case "arrived":
            progress[account.id]?.message = "Buddy 已到达, 正在领取旅行奖励"
            let claim = await service.travelAction(accountId: account.id,
                                                   config: settings.endpoints,
                                                   path: settings.endpoints.travelClaimPath)
            // 复查: 状态不再是 arrived 即确认
            var final = claim
            if claim.outcome == .success || claim.outcome == .unverified {
                let after = await service.fetchTravelStatus(accountId: account.id, config: settings.endpoints)
                if let state = after.state?.lowercased(), state != "arrived" {
                    final.outcome = .success
                } else if claim.outcome == .success {
                    final.outcome = .unverified
                    final.message = "复查未能确认领取结果"
                }
            }
            await record(account, kind: .travelClaim, outcome: final.outcome,
                         summary: "Buddy 旅行到达奖励",
                         reason: final.outcome.isSuccessful ? nil : final.message,
                         httpStatus: final.httpStatus, raw: final.rawJSON, source: source)
            progress[account.id]?.message = final.outcome.isSuccessful ? "旅行奖励领取成功" : final.message
            await notify(account.displayName, outcome: final.outcome, message: final.message)

        case "idle" where status.dailyLimitReached != true:
            progress[account.id]?.message = "正在派 Buddy 出发"
            let depart = await service.travelAction(accountId: account.id,
                                                    config: settings.endpoints,
                                                    path: settings.endpoints.travelDepartPath)
            await record(account, kind: .travelDepart, outcome: depart.outcome,
                         summary: "派 Buddy 出发",
                         reason: depart.outcome.isSuccessful ? nil : depart.message,
                         httpStatus: depart.httpStatus, raw: depart.rawJSON, source: source)
            progress[account.id]?.message = depart.outcome.isSuccessful ? "Buddy 已出发" : depart.message

        case "traveling":
            progress[account.id]?.message = "Buddy 旅行中, 到达后再领取"
        default:
            break
        }
    }

    // MARK: - 辅助

    private func fetchWithRetry(accountId: UUID) async -> RewardSnapshot {
        var snapshot = await service.fetchCheckinStatus(accountId: accountId, config: settings.endpoints)
        var attempt = 0
        while snapshot.httpStatus == 0 && attempt < 2 { // 仅网络层失败重试
            attempt += 1
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            snapshot = await service.fetchCheckinStatus(accountId: accountId, config: settings.endpoints)
        }
        return snapshot
    }

    private func record(_ account: WBAccount, kind: RecordKind, outcome: ClaimOutcome,
                        summary: String?, reason: String?, httpStatus: Int?,
                        raw: String, source: RecordSource) async {
        let excerpt = String(raw.prefix(800))
        history.add(ClaimRecord(accountId: account.id, accountName: account.displayName,
                                kind: kind, outcome: outcome, rewardSummary: summary,
                                failureReason: reason, httpStatus: httpStatus,
                                responseExcerpt: excerpt, source: source))
    }

    private func notify(_ accountName: String, outcome: ClaimOutcome, message: String?) async {
        guard settings.notificationsEnabled else { return }
        await NotificationService.shared.postClaimResult(account: accountName,
                                                         outcome: outcome, message: message)
    }
}
