import SwiftUI
import WebKit

/// 共享的登录 WebView 容器 (SessionVault 收割 localStorage 时需要访问同一实例)
@MainActor
final class LoginWebViewHolder: NSObject, ObservableObject, WKNavigationDelegate {
    static let sharedWebView: WKWebView = {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default() // 系统唯一持久存储; 切换账号由 SessionVault 负责清空/恢复
        return WKWebView(frame: .zero, configuration: cfg)
    }()

    private var pendingNav: CheckedContinuation<Bool, Never>?
    private(set) var didLoadInitial = false

    override init() {
        super.init()
        Self.sharedWebView.navigationDelegate = self
    }

    func loadIfNeeded(_ url: URL) {
        guard !didLoadInitial else { return }
        didLoadInitial = true
        Self.sharedWebView.load(URLRequest(url: url))
    }

    /// 加载指定 URL 并等待页面完成 (带 15 秒超时), 用于跳转到备用授权站点提取 Token
    func loadAndWait(_ url: URL) async -> Bool {
        await withCheckedContinuation { cont in
            guard pendingNav == nil else {
                cont.resume(returning: false)
                return
            }
            pendingNav = cont
            Self.sharedWebView.load(URLRequest(url: url))
            DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
                guard let self else { return }
                if let c = self.pendingNav {
                    self.pendingNav = nil
                    c.resume(returning: false)
                }
            }
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            if let c = self.pendingNav {
                self.pendingNav = nil
                c.resume(returning: true)
            }
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in
            if let c = self.pendingNav {
                self.pendingNav = nil
                c.resume(returning: false)
            }
        }
    }
}

struct PlatformWebView: UIViewRepresentable {
    let holder: LoginWebViewHolder

    func makeUIView(context: Context) -> WKWebView {
        LoginWebViewHolder.sharedWebView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

/// 内置浏览器登录 → 提取凭据 → **调用签到接口验证** → 验证通过才保存。
/// 当前页面验证失败时, 自动跳转备用授权站点 (如 www.codebuddy.cn) 提取 accessToken 再验证。
struct LoginWebView: View {
    let account: WBAccount
    var onFinished: (Bool) -> Void = { _ in }

    @EnvironmentObject var accounts: AccountStore
    @EnvironmentObject var settings: SettingsStore
    @StateObject private var holder = LoginWebViewHolder()

    @State private var saving = false
    @State private var statusText: String?
    @State private var errorText: String?

    private var loginURL: URL {
        URL(string: settings.endpoints.loginURL) ?? URL(string: "https://www.workbuddy.cn")!
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                PlatformWebView(holder: holder)
                    .ignoresSafeArea(edges: .bottom)
                if saving, let statusText {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(statusText)
                            .font(.footnote)
                    }
                    .padding(10)
                    .background(.thinMaterial, in: Capsule())
                    .padding(.top, 4)
                }
            }
            .navigationTitle("网页登录 · \(account.displayName)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { onFinished(false) }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Task { await save() }
                    } label: {
                        if saving { ProgressView() } else { Text("完成登录并保存") }
                    }
                    .disabled(saving)
                }
            }
        }
        .task {
            // 关键隔离步骤: 进入登录页前清空所有 Cookie
            await SessionVault.shared.clearWebViewCookies()
            holder.loadIfNeeded(loginURL)
        }
        .alert("未能获取有效凭据", isPresented: .init(
            get: { errorText != nil },
            set: { if !$0 { errorText = nil } }
        )) {
            Button("好的", role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
    }

    // MARK: - 保存流程 (提取 → 验证 → 通过才保存)

    private func save() async {
        saving = true
        defer { saving = false }

        do {
            // 1) 当前页面提取 Token / uid / Cookie
            //    签到接口鉴权需要两个头: Authorization: Bearer <token> + X-User-Id: <uid>
            statusText = "正在提取当前页面凭据…"
            let creds = await SessionVault.shared.harvestCredentialsFromCurrentPage()
            let token = creds.token
            let cookies = await SessionVault.shared.currentCookies()
            if let uid = creds.uid {
                try? SessionVault.shared.saveUserId(uid, for: account.id)
            }

            // 2) 有 Token → 只用 Token 验证 (签到接口推荐方式)
            if let token {
                try SessionVault.shared.saveToken(token, for: account.id)
                statusText = "已提取 Token\(creds.uid != nil ? " 和用户 ID" : ""), 正在调用签到接口验证…"
                let check = await RewardService.shared.verifyCredential(
                    accountId: account.id, mode: .token, config: settings.endpoints)
                if check.ok {
                    try SessionVault.shared.saveCredential(
                        token: token, cookies: cookies, authMode: "token",
                        userId: creds.uid, for: account.id)
                    accounts.finishLogin(for: account.id, verified: true)
                    onFinished(true)
                    return
                }
            }

            // 3) 无 Token 但有 Cookie → 用 Cookie 验证
            if token == nil, !cookies.isEmpty {
                try SessionVault.shared.saveCredential(
                    token: nil, cookies: cookies, authMode: "cookie", for: account.id)
                statusText = "已提取 Cookie, 正在验证…"
                let check = await RewardService.shared.verifyCredential(
                    accountId: account.id, mode: .cookie, config: settings.endpoints)
                if check.ok {
                    accounts.finishLogin(for: account.id, verified: true)
                    onFinished(true)
                    return
                }
            }

            // 4) 当前页面验证不过 → 跳备用授权站点提取 accessToken 再验证
            for origin in alternateOrigins {
                statusText = "当前页面凭据无效, 正在检查 \(origin.host ?? "") …"
                guard await holder.loadAndWait(origin) else { continue }
                let alt = await SessionVault.shared.harvestCredentialsFromCurrentPage()
                guard let altToken = alt.token else { continue }
                try SessionVault.shared.saveToken(altToken, for: account.id)
                if let uid = alt.uid { try? SessionVault.shared.saveUserId(uid, for: account.id) }
                statusText = "在 \(origin.host ?? "") 提取到 Token, 正在验证…"
                let check = await RewardService.shared.verifyCredential(
                    accountId: account.id, mode: .token, config: settings.endpoints)
                if check.ok {
                    try SessionVault.shared.saveCredential(
                        token: altToken, cookies: cookies, authMode: "token",
                        userId: alt.uid, for: account.id)
                    accounts.finishLogin(for: account.id, verified: true)
                    onFinished(true)
                    return
                }
            }

            // 5) 全部失败 → 给出可操作指引
            errorText = """
            登录成功, 但未能拿到可通过签到接口验证的凭据。
            签到接口需要 accessToken (JWT) 和用户 ID (uid) 两个凭据。

            可尝试:
            1. 在浏览器里访问 www.codebuddy.cn 并登录, 再点「完成登录并保存」;
            2. 「账号」页左滑该账号 → 「Token」, 手动粘贴 accessToken 和 uid
               (电脑浏览器登录后 F12 → Application → Local Storage, 找 eyJ 开头的字段和 uid/userId 字段)。
            """
        } catch {
            errorText = error.localizedDescription
        }
    }

    private var alternateOrigins: [URL] {
        settings.endpoints.alternateAuthOriginsRaw
            .split(whereSeparator: { $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .compactMap { URL(string: $0) }
    }
}
