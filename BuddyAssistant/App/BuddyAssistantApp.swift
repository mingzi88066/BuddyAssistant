import BackgroundTasks
import SwiftUI

@main
struct BuddyAssistantApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var app = AppModel()

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environmentObject(app)
                .environmentObject(app.accounts)
                .environmentObject(app.history)
                .environmentObject(app.settings)
                .environmentObject(app.engine)
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // BGTask 注册必须在启动完成前完成
        BackgroundRefreshManager.shared.registerTasks()
        return true
    }
}

/// 应用容器: 组合各 Store, 启动时恢复状态
@MainActor
final class AppModel: ObservableObject {
    let accounts = AccountStore()
    let history = HistoryStore()
    let settings = SettingsStore()
    let engine: AutoClaimEngine

    init() {
        engine = AutoClaimEngine(accounts: accounts, history: history, settings: settings)
        settings.onAutoClaimChange = { [weak engine] _ in
            engine?.updateAutoTimer()
            Task { @MainActor in BackgroundRefreshManager.shared.scheduleNextRefresh() }
        }
    }

    func bootstrap() async {
        await accounts.load()
        await history.load()
        BackgroundRefreshManager.shared.configure(engine: engine, settings: settings)

        // 启动时恢复当前账号的 WebView 会话
        if let current = accounts.current, accounts.loginStates[current.id] == .loggedIn {
            await SessionVault.shared.restoreWebViewSession(for: current.id)
        }

        engine.updateAutoTimer()
        BackgroundRefreshManager.shared.scheduleNextRefresh()

        // 启动后立即检查一次 (可选: 用户预期"打开就看到最新状态")
        // 不自动领取, 只刷新状态展示
    }
}
