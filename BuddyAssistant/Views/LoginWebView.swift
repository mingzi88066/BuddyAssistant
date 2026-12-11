import SwiftUI
import WebKit

/// 共享的登录 WebView 容器 (SessionVault 收割 localStorage 时需要访问同一实例)
@MainActor
final class LoginWebViewHolder: ObservableObject {
    static let sharedWebView: WKWebView = {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default() // 系统唯一持久存储; 切换账号由 SessionVault 负责清空/恢复
        return WKWebView(frame: .zero, configuration: cfg)
    }()

    private(set) var didLoadInitial = false

    func loadIfNeeded(_ url: URL) {
        guard !didLoadInitial else { return }
        didLoadInitial = true
        Self.sharedWebView.load(URLRequest(url: url))
    }
}

struct PlatformWebView: UIViewRepresentable {
    let holder: LoginWebViewHolder

    func makeUIView(context: Context) -> WKWebView {
        LoginWebViewHolder.sharedWebView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

/// 内置浏览器登录: 打开 WorkBuddy 登录页 → 用户完成登录 → 收割凭据按账号存 Keychain。
/// 打开前会清空 WebView 全部 Cookie, 保证与其它账号的会话完全隔离。
struct LoginWebView: View {
    let account: WBAccount
    var onFinished: (Bool) -> Void = { _ in }

    @EnvironmentObject var accounts: AccountStore
    @EnvironmentObject var settings: SettingsStore
    @StateObject private var holder = LoginWebViewHolder()

    @State private var saving = false
    @State private var errorText: String?

    private var loginURL: URL {
        URL(string: settings.endpoints.loginURL) ?? URL(string: "https://www.workbuddy.cn")!
    }

    var body: some View {
        NavigationStack {
            PlatformWebView(holder: holder)
                .ignoresSafeArea(edges: .bottom)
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
        .alert("保存失败", isPresented: .init(
            get: { errorText != nil },
            set: { if !$0 { errorText = nil } }
        )) {
            Button("好的", role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
    }

    private func save() async {
        saving = true
        do {
            try await accounts.confirmWebLogin(for: account.id)
            onFinished(true)
        } catch {
            errorText = error.localizedDescription
            saving = false
        }
    }
}
