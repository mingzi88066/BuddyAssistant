import SwiftUI

/// 账号页: 添加 / 删除 / 切换 / 退出登录 / 重新登录
struct AccountsView: View {
    @EnvironmentObject var accounts: AccountStore
    @EnvironmentObject var engine: AutoClaimEngine
    @State private var showAddSheet = false
    @State private var reloginAccount: WBAccount?

    var body: some View {
        NavigationStack {
            Group {
                if accounts.accounts.isEmpty {
                    VStack(spacing: 14) {
                        Image(systemName: "person.2")
                            .font(.system(size: 44))
                            .foregroundColor(.secondary)
                        Text("暂无账号")
                            .font(.headline)
                        Button("添加账号") { showAddSheet = true }
                            .buttonStyle(.borderedProminent)
                    }
                } else {
                    accountList
                }
            }
            .navigationTitle("账号")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { showAddSheet = true } label: { Image(systemName: "plus") }
                }
            }
            .sheet(isPresented: $showAddSheet) {
                AddAccountView()
            }
            .sheet(item: $reloginAccount) { account in
                LoginWebView(account: account)
            }
        }
    }

    private var accountList: some View {
        List {
            Section {
                ForEach(accounts.accounts) { account in
                    AccountRow(account: account, onRelogin: {
                        reloginAccount = account
                    })
                }
            } header: {
                Text("共 \(accounts.accounts.count) 个账号 · 点按切换当前账号")
            } footer: {
                Text("每个账号的凭据独立保存在 Keychain 中, 相互隔离, 不会串号。\n手动领取前请确保接口配置正确 (见「设置」)。")
            }
        }
    }
}

// MARK: - 账号行

struct AccountRow: View {
    @EnvironmentObject var accounts: AccountStore
    let account: WBAccount
    let onRelogin: () -> Void

    @State private var showDeleteConfirm = false
    @State private var showTokenSheet = false
    @State private var manualToken = ""
    @State private var tokenError: String?

    private var state: LoginState { accounts.loginStates[account.id] ?? .unknown }

    var body: some View {
        HStack(spacing: 12) {
            AvatarView(name: account.displayName)
            VStack(alignment: .leading, spacing: 4) {
                Text(account.displayName)
                    .font(.headline)
                HStack(spacing: 6) {
                    StateBadge(state: state)
                    if accounts.currentAccountId == account.id {
                        Text("当前账号")
                            .font(.caption2)
                            .foregroundColor(.accentColor)
                    }
                }
                if let outcome = account.lastClaimOutcome, let last = account.lastClaimAt {
                    HStack(spacing: 4) {
                        OutcomeBadge(outcome: outcome)
                        Text(last.formatted(.dateTime.month().day().hour().minute()))
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                }
            }
            Spacer()
            Image(systemName: accounts.currentAccountId == account.id ? "checkmark.circle.fill" : "circle")
                .foregroundColor(.accentColor)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if accounts.currentAccountId != account.id {
                Task { await accounts.switchAccount(to: account.id) }
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) { showDeleteConfirm = true } label: {
                Label("删除", systemImage: "trash")
            }
            Button {
                Task { await accounts.logout(account.id) }
            } label: {
                Label("退出", systemImage: "rectangle.portrait.and.arrow.right")
            }
            .tint(.orange)
            Button { onRelogin() } label: {
                Label("重登", systemImage: "arrow.triangle.2.circlepath")
            }
            .tint(.blue)
        }
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            Button { showTokenSheet = true } label: {
                Label("Token", systemImage: "key")
            }
            .tint(.indigo)
        }
        .confirmationDialog(
            "删除账号「\(account.displayName)」?",
            isPresented: $showDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("删除账号及其凭据", role: .destructive) {
                Task { await accounts.delete(account.id) }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将从 Keychain 中删除该账号的全部登录凭据。领取记录保留。")
        }
        .alert("粘贴 accessToken", isPresented: $showTokenSheet) {
            TextField("eyJhbGci...", text: $manualToken)
            Button("保存") {
                do {
                    try accounts.confirmManualToken(manualToken, for: account.id)
                    manualToken = ""
                } catch {
                    tokenError = error.localizedDescription
                }
            }
            Button("取消", role: .cancel) { manualToken = "" }
        } message: {
            Text("粘贴该账号的 accessToken (JWT 形态)。适用于网页登录未能自动捕获凭据的情况。")
        }
        .alert("Token 无效", isPresented: .init(
            get: { tokenError != nil },
            set: { if !$0 { tokenError = nil } }
        )) {
            Button("好的", role: .cancel) {}
        } message: {
            Text(tokenError ?? "")
        }
    }
}

// MARK: - 添加账号流程

struct AddAccountView: View {
    @EnvironmentObject var accounts: AccountStore
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var note = ""
    @State private var loginAccount: WBAccount?

    var body: some View {
        NavigationStack {
            Form {
                Section("账号信息") {
                    TextField("账号名称 (自定义, 如 \"工作号\")", text: $name)
                    TextField("备注 (可选)", text: $note)
                }
                Section {
                    Button {
                        startLogin()
                    } label: {
                        Label("下一步: 网页登录", systemImage: "safari")
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                } footer: {
                    Text("将打开内置浏览器访问 WorkBuddy 登录页。完成登录后点击右上角\"完成登录并保存\", App 自动捕获登录凭据 (Token/Cookie) 并存入 Keychain。每个账号的凭据相互独立。")
                }
            }
            .navigationTitle("添加账号")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .fullScreenCover(item: $loginAccount) { account in
                LoginWebView(account: account, onFinished: { _ in dismiss() })
            }
        }
    }

    private func startLogin() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        loginAccount = accounts.createAccount(displayName: trimmed)
    }
}
