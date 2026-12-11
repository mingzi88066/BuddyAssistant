import BackgroundTasks
import Foundation
import UIKit

/// 系统后台刷新 (BGAppRefreshTask)。
///
/// ⚠️ iOS 后台限制 (如实说明, 不夸大):
/// - BGAppRefresh 由系统按使用习惯、电量、网络等调度, 不保证准点执行, 可能间隔数小时甚至不执行。
/// - 普通应用被用户彻底杀掉后, 后台刷新不会运行。
/// - 若需准点领取, 依赖用户每日打开 App (前台定时器 + 启动时立即检查) 才是最可靠路径。
final class BackgroundRefreshManager {
    static let shared = BackgroundRefreshManager()
    static let taskIdentifier = "com.buddyassistant.autoclaim.refresh"
    private init() {}

    private weak var engine: AutoClaimEngine?
    private weak var settings: SettingsStore?

    @MainActor
    func configure(engine: AutoClaimEngine, settings: SettingsStore) {
        self.engine = engine
        self.settings = settings
    }

    /// 必须在 App 启动完成前注册
    func registerTasks() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.taskIdentifier, using: nil) { [weak self] task in
            guard let self, let refresh = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            self.handle(refresh)
        }
    }

    @MainActor
    func scheduleNextRefresh() {
        guard settings?.autoClaimEnabled == true else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.taskIdentifier)
        let minutes = max(15, settings?.autoCheckIntervalMinutes ?? 60)
        request.earliestBeginDate = Date(timeIntervalSinceNow: TimeInterval(minutes * 60))
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            // 系统可能拒绝调度 (低电量模式等), 属正常现象, 不影响前台功能
        }
    }

    private func handle(_ task: BGAppRefreshTask) {
        Task { @MainActor in
            self.scheduleNextRefresh() // 先预约下一次

            guard let engine = self.engine, self.settings?.autoClaimEnabled == true else {
                task.setTaskCompleted(success: true)
                return
            }
            let work = Task { @MainActor in
                await engine.runOnce(source: .background)
                task.setTaskCompleted(success: true)
            }
            task.expirationHandler = {
                work.cancel()
                task.setTaskCompleted(success: false)
            }
        }
    }
}
