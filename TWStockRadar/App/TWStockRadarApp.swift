import SwiftUI

@main
struct TWStockRadarApp: App {
    @StateObject private var store = AppStore()

    var body: some Scene {
        WindowGroup("台股 AI 雷達") {
            ContentView()
                .environmentObject(store)
                .preferredColorScheme(.dark)
                .frame(minWidth: 980, minHeight: 680)
                .onAppear {
                    // 單元測試以 App 為宿主時不啟動背景排程
                    if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil { store.start() }
                }
        }
        .defaultSize(width: 1200, height: 820)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }

        // 選單列：關閉視窗後仍持續盯盤
        MenuBarExtra("台股 AI 雷達", systemImage: "chart.line.uptrend.xyaxis") {
            ForEach(store.state.watchlist) { item in
                let q = store.quotes[item.code]
                Text("\(item.name) \(item.code)  \(q.map { Fmt.price($0.price) } ?? "-")  \(q.map { Fmt.signedPct($0.changePercent) } ?? "")")
            }
            Divider()
            Button("立刻更新報價") { Task { await store.refreshQuotes() } }
            Button("結束") { NSApplication.shared.terminate(nil) }
        }
    }
}
