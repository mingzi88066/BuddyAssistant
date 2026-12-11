import SwiftUI

struct RootTabView: View {
    @EnvironmentObject var engine: AutoClaimEngine
    @EnvironmentObject var app: AppModel
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView {
            HomeView()
                .tabItem { Label("首页", systemImage: "house.fill") }
            AccountsView()
                .tabItem { Label("账号", systemImage: "person.2.fill") }
            HistoryView()
                .tabItem { Label("记录", systemImage: "clock.arrow.circlepath") }
            SettingsView()
                .tabItem { Label("设置", systemImage: "gearshape.fill") }
        }
        .task { await app.bootstrap() }
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                engine.updateAutoTimer() // 回到前台恢复定时器
            }
        }
    }
}
