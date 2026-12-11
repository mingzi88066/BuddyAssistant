import Foundation

enum AccountStoreError: LocalizedError {
    case invalidToken
    var errorDescription: String? { "Token 格式无效: 应为 JWT 形态 (eyJ 开头, 含两个点)" }
}

/// 账号仓库: 账号列表、登录状态、奖励快照的单一事实来源。
/// 账号数据持久化到 Application Support/accounts.json; 凭据只在 Keychain。
@MainActor
final class AccountStore: ObservableObject {
    private struct PersistedState: Codable {
        var accounts: [WBAccount] = []
        var loginStates: [UUID: LoginState] = [:]
        var currentAccountId: UUID?
    }

    @Published private(set) var accounts: [WBAccount] = []
    @Published private(set) var loginStates: [UUID: LoginState] = [:]
    @Published private(set) var rewardSnapshots: [UUID: RewardSnapshot] = [:]
    @Published private(set) var currentAccountId: UUID?

    var current: WBAccount? { accounts.first { $0.id == currentAccountId } }

    /// 自动/批量流程处理的账号 (已退出的账号跳过)
    var activeAccounts: [WBAccount] {
        accounts.filter { loginStates[$0.id] != .loggedOut }
    }

    private static var fileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("accounts.json")
    }

    // MARK: - 持久化

    func load() async {
        guard let data = try? Data(contentsOf: Self.fileURL),
              let state = try? JSONDecoder().decode(PersistedState.self, from: data) else { return }
        accounts = state.accounts
        loginStates = state.loginStates
        currentAccountId = state.currentAccountId ?? accounts.first?.id
    }

    private func persist() {
        let state = PersistedState(accounts: accounts, loginStates: loginStates,
                                   currentAccountId: currentAccountId)
        if let data = try? JSONEncoder().encode(state) {
            try? data.write(to: Self.fileURL, options: .atomic)
        }
    }

    // MARK: - 账号生命周期

    func createAccount(displayName: String) -> WBAccount {
        let account = WBAccount(displayName: displayName)
        accounts.append(account)
        loginStates[account.id] = .unknown
        if currentAccountId == nil { currentAccountId = account.id }
        persist()
        return account
    }

    /// 登录流程收尾: 凭据已由 LoginWebView 验证并保存, 这里只更新状态
    func finishLogin(for accountId: UUID, verified: Bool) {
        loginStates[accountId] = verified ? .loggedIn : .unknown
        if verified { currentAccountId = accountId }
        persist()
    }

    /// 切换当前账号: 保存当前 WebView 会话 → 恢复目标账号会话
    func switchAccount(to id: UUID) async {
        guard accounts.contains(where: { $0.id == id }) else { return }
        if let cur = currentAccountId, loginStates[cur] == .loggedIn {
            // 保存当前网页会话 (提取后按既有 authMode 保存)
            let creds = await SessionVault.shared.harvestCredentialsFromCurrentPage()
            let cookies = await SessionVault.shared.currentCookies()
            try? SessionVault.shared.saveCredential(
                token: creds.token, cookies: cookies, authMode: SessionVault.shared.authMode(for: cur),
                userId: creds.uid, for: cur)
        }
        currentAccountId = id
        await SessionVault.shared.restoreWebViewSession(for: id)
        persist()
    }

    func logout(_ id: UUID) async {
        SessionVault.shared.deleteAll(for: id)
        loginStates[id] = .loggedOut
        rewardSnapshots[id] = nil
        if currentAccountId == id {
            currentAccountId = accounts.first(where: { $0.id != id })?.id
        }
        persist()
    }

    func delete(_ id: UUID) async {
        SessionVault.shared.deleteAll(for: id)
        accounts.removeAll { $0.id == id }
        loginStates[id] = nil
        rewardSnapshots[id] = nil
        if currentAccountId == id {
            currentAccountId = accounts.first?.id
        }
        persist()
    }

    // MARK: - 状态更新

    func setLoginState(_ state: LoginState, for id: UUID) {
        loginStates[id] = state
        persist()
    }

    func applyRewardSnapshot(_ snapshot: RewardSnapshot, to id: UUID) {
        rewardSnapshots[id] = snapshot
        if snapshot.isSessionInvalid {
            loginStates[id] = .expired
        } else if snapshot.httpStatus != 0 {
            loginStates[id] = .loggedIn // 会话有效
        }
        persist()
    }

    func markClaimAttempt(_ id: UUID, outcome: ClaimOutcome) {
        if let idx = accounts.firstIndex(where: { $0.id == id }) {
            accounts[idx].lastClaimAt = Date()
            accounts[idx].lastClaimOutcome = outcome
        }
        persist()
    }
}
