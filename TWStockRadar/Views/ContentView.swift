import SwiftUI

/// 分頁
enum AppTab: String, CaseIterable, Identifiable {
    case news = "情報", briefing = "簡報", watchlist = "自選股", screener = "AI 選股", settings = "設定"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .news: return "newspaper"
        case .briefing: return "doc.text.magnifyingglass"
        case .watchlist: return "star"
        case .screener: return "sparkles"
        case .settings: return "gearshape"
        }
    }
}

/// 導覽目的地
enum Route: Hashable {
    case stock(String)
    case news(String)
    case newsFor(String)
}

struct ContentView: View {
    @EnvironmentObject var store: AppStore
    @State private var tab: AppTab? = .watchlist

    var body: some View {
        NavigationSplitView {
            List(AppTab.allCases, selection: $tab) { t in
                Label(t.rawValue, systemImage: t.icon).tag(t)
                    .accessibilityIdentifier("tab-\(t.rawValue)")
            }
            .navigationSplitViewColumnWidth(min: 160, ideal: 180)
            .safeAreaInset(edge: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    if store.state.settings.demoMode { Text("示範資料模式").foregroundColor(Theme.gold) }
                    Text("僅整理公開資訊，不構成投資建議").foregroundColor(Theme.secondary)
                }
                .font(.caption2).padding(10)
            }
        } detail: {
            // 每個分頁各自的導覽堆疊；切換分頁時重建，避免停在上一頁的個股頁
            TabStack(tab: tab ?? .watchlist).id(tab ?? .watchlist)
        }
        .background(Theme.bg)
        .overlay(alignment: .bottom) { ProgressBanner() }
        .overlay(alignment: .top) {
            if let toast = store.toast {
                Text(toast)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(Capsule().fill(Color.black.opacity(0.85)))
                    .overlay(Capsule().stroke(Theme.stroke))
                    .padding(.top, 12)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .accessibilityIdentifier("toast")
            }
        }
        .animation(.easeInOut, value: store.toast)
    }
}

/// 單一分頁的導覽堆疊
struct TabStack: View {
    let tab: AppTab
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            root
                .navigationDestination(for: Route.self) { route in
                    switch route {
                    case .stock(let code): StockDetailView(code: code)
                    case .news(let id): NewsDetailView(newsID: id)
                    case .newsFor(let code): NewsListView(filterCode: code)
                    }
                }
        }
    }

    @ViewBuilder
    private var root: some View {
        switch tab {
        case .news: NewsListView(filterCode: nil)
        case .briefing: BriefingView()
        case .watchlist: WatchlistView()
        case .screener: ScreenerView()
        case .settings: SettingsView()
        }
    }
}

/// AI 等待不卡住：顯示已等秒數與目前步驟，點擊可取消
struct ProgressBanner: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        if let p = store.progress {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                Button { store.cancelTask() } label: {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("\(p.title)｜已等 \(Int(ctx.date.timeIntervalSince(p.start))) 秒｜\(p.step)")
                        Text("（點此取消）").foregroundColor(Theme.secondary)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(Capsule().fill(Color.black.opacity(0.9)))
                    .overlay(Capsule().stroke(Theme.accent.opacity(0.6)))
                }
                .buttonStyle(.plain)
                .padding(.bottom, 16)
                .accessibilityIdentifier("progressBanner")
            }
        }
    }
}
