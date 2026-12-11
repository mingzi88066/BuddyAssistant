import SwiftUI

/// 首页: 账号总览 + 奖励状态 + 一键领取
struct HomeView: View {
    @EnvironmentObject var accounts: AccountStore
    @EnvironmentObject var engine: AutoClaimEngine
    @EnvironmentObject var settings: SettingsStore

    var body: some View {
        NavigationStack {
            Group {
                if accounts.accounts.isEmpty {
                    emptyState
                } else {
                    content
                }
            }
            .navigationTitle("Buddy助手")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Task { await engine.runOnce(source: .manual) }
                    } label: {
                        if engine.isRunning {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .disabled(engine.isRunning || accounts.accounts.isEmpty)
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "person.badge.plus")
                .font(.system(size: 48))
                .foregroundColor(.secondary)
            Text("还没有添加账号")
                .font(.headline)
            Text("请前往「账号」页添加第一个 WorkBuddy 账号")
                .font(.subheadline)
                .foregroundColor(.secondary)
        }
        .padding()
    }

    private var content: some View {
        List {
            if settings.endpoints.needsConfig {
                Section {
                    NavigationLink {
                        SettingsView()
                    } label: {
                        Label("接口未配置: 请在设置中检查签到接口地址", systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundColor(.orange)
                    }
                }
            }

            Section("账号奖励总览") {
                ForEach(accounts.accounts) { account in
                    AccountCard(account: account)
                }
            }

            Section {
                Button {
                    Task { await engine.runOnce(source: .manual) }
                } label: {
                    HStack {
                        Spacer()
                        Label("一键领取全部", systemImage: "bolt.fill")
                            .font(.headline)
                        Spacer()
                    }
                    .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .disabled(engine.isRunning || settings.endpoints.needsConfig || accounts.activeAccounts.isEmpty)

                if settings.autoClaimEnabled {
                    Label("自动领取已开启: 前台每 \(settings.autoCheckIntervalMinutes) 分钟检查一次", systemImage: "timer")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                } else {
                    Label("自动领取未开启 (可在「设置」中开启)", systemImage: "timer")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
            }

            Section {
                Text("说明: 领取结果均以平台返回和复查状态确认, 不会凭点击判定成功。")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
        }
    }
}

// MARK: - 账号卡片

struct AccountCard: View {
    @EnvironmentObject var accounts: AccountStore
    @EnvironmentObject var engine: AutoClaimEngine
    @EnvironmentObject var settings: SettingsStore

    let account: WBAccount

    private var loginState: LoginState {
        accounts.loginStates[account.id] ?? .unknown
    }

    private var snapshot: RewardSnapshot? {
        accounts.rewardSnapshots[account.id]
    }

    private var progress: AutoClaimEngine.AccountProgress? {
        engine.progress[account.id]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                AvatarView(name: account.displayName)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(account.displayName)
                            .font(.headline)
                        if accounts.currentAccountId == account.id {
                            Text("当前")
                                .font(.caption2)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.accentColor.opacity(0.15))
                                .clipShape(Capsule())
                        }
                    }
                    StateBadge(state: loginState)
                }
                Spacer()
            }

            // 奖励状态
            HStack {
                if let snapshot {
                    Label(snapshot.statusSummary, systemImage: icon(for: snapshot))
                        .font(.subheadline)
                        .foregroundColor(color(for: snapshot))
                } else {
                    Label("尚未查询奖励状态", systemImage: "questionmark.circle")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
                Spacer()
            }

            // 上次领取
            HStack(spacing: 6) {
                if let last = account.lastClaimAt {
                    Text("上次领取: \(last.formatted(.dateTime.month().day().hour().minute()))")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    if let outcome = account.lastClaimOutcome {
                        OutcomeBadge(outcome: outcome)
                    }
                } else {
                    Text("从未领取")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
            }

            // 进行中提示
            if let progress, progress.phase != .idle, progress.phase != .done {
                HStack(spacing: 6) {
                    ProgressView()
                        .scaleEffect(0.7)
                    Text(progress.message ?? "处理中…")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
            } else if let progress, progress.phase == .done, let msg = progress.message {
                Text(msg)
                    .font(.footnote)
                    .foregroundColor(.green)
            }

            // 操作按钮
            HStack(spacing: 12) {
                Button {
                    Task { await engine.checkSingle(account) }
                } label: {
                    Label("查询", systemImage: "magnifyingglass")
                        .font(.subheadline)
                }
                .buttonStyle(.bordered)

                Button {
                    Task { await engine.claimSingle(account) }
                } label: {
                    Label("立即领取", systemImage: "gift.fill")
                        .font(.subheadline)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!canClaim)
            }
        }
        .padding(.vertical, 4)
    }

    private var canClaim: Bool {
        guard !settings.endpoints.needsConfig else { return false }
        guard !engine.isRunning, loginState != .loggedOut else { return false }
        return SessionVault.shared.hasCredential(for: account.id)
    }

    private func icon(for s: RewardSnapshot) -> String {
        switch s.canClaim {
        case true: return "gift.fill"
        case false: return "checkmark.seal.fill"
        case nil: return "questionmark.circle"
        }
    }

    private func color(for s: RewardSnapshot) -> Color {
        switch s.canClaim {
        case true: return .orange
        case false: return .green
        case nil: return .secondary
        }
    }
}
