import UserNotifications

final class NotificationService {
    static let shared = NotificationService()
    private init() {}

    func requestAuthorization() async -> Bool {
        await withCheckedContinuation { cont in
            UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .sound, .badge]) { ok, _ in
                    cont.resume(returning: ok)
                }
        }
    }

    func postClaimResult(account: String, outcome: ClaimOutcome, message: String?) async {
        let content = UNMutableNotificationContent()
        content.title = outcome.isSuccessful ? "✅ \(account) 领取成功" : "⚠️ \(account) \(outcome.label)"
        content.body = message ?? outcome.label
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        try? await UNUserNotificationCenter.current().add(request)
    }
}
