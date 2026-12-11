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

    /// 网页登录完成后调用: 收割凭据入 Keychain, 标记已登录并设为当前账号
    func confirmWebLogin(for accountId: UUID) async throws {
        try await SessionVault.shared.harvestFromWebView(for: accountId)
        loginStates[accountId] = .loggedIn
        currentAccountId = accountId
        persist()
    }

    /// 手动粘贴 Token 登录
    func confirmManualToken(_ token: String, for accountId: UUID) throws {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard SessionVault.looksLikeToken(trimmed) else {
            throw AccountStoreError.invalidToken
        }
        try SessionVault.shared.saveToken(trimmed, for: accountId)
        loginStates[accountId] = .loggedIn
        currentAccountId = accountId
        persist()
    }

    /// 切换当前账号: 保存当前 WebView 会话 → 恢复目标账号会话
    func switchAccount(to id: UUID) async {
        guard accounts.contains(where: { $0.id == id }) else { return }
        if let cur = currentAccountId, loginStates[cur] == .loggedIn {
            try? await SessionVault.shared.harvestFromWebView(for: cur)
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
