import SwiftUI

/// 自選股：即時報價、24 小時情報數、綜合評估與支撐壓力
struct WatchlistView: View {
    @EnvironmentObject var store: AppStore
    @State private var query = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                StockSearchField(query: $query)
                Text("自選股（\(store.state.watchlist.count)）").font(.title2.bold())
                ForEach(store.state.watchlist) { item in
                    WatchRow(item: item)
                }
                if store.state.watchlist.isEmpty {
                    Text("尚無自選股，請在上方搜尋代號或名稱加入。").foregroundColor(Theme.secondary)
                }
            }
            .padding(20)
        }
        .background(Theme.bg)
        .navigationTitle("自選股")
        .toolbar {
            Button { Task { await store.refreshQuotes(); await store.refreshScores() } } label: {
                Label("更新", systemImage: "arrow.clockwise")
            }
        }
    }
}

/// 搜尋股票並加入自選或開啟個股頁
struct StockSearchField: View {
    @EnvironmentObject var store: AppStore
    @Binding var query: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("輸入代號或名稱（例如 2330、台積電）", text: $query)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("stockSearch")
            ForEach(store.searchStocks(query)) { s in
                HStack {
                    Text("\(s.name)  \(s.code)").font(.body.monospacedDigit())
                    Text("\(s.market.displayName)・\(s.industry)").foregroundColor(Theme.secondary).font(.caption)
                    Spacer()
                    NavigationLink("K線分析", value: Route.stock(s.code))
                    Button("＋自選") { store.addWatch(s); query = "" }
                        .accessibilityIdentifier("add-\(s.code)")
                }
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 8).fill(Theme.inner))
            }
        }
    }
}

struct WatchRow: View {
    @EnvironmentObject var store: AppStore
    let item: WatchItem

    var body: some View {
        let q = store.quotes[item.code]
        let change = q?.change ?? 0
        let news24 = store.newsFor(code: item.code).filter { $0.date >= Date().addingTimeInterval(-86400) }
        let high = news24.filter { $0.importance == .high }.count
        let score = store.scoreCache[item.code]

        Card {
            HStack {
                Text("\(item.name)  \(item.code)").font(.title2)
                if item.holding == .holding { Badge(text: "已持有", color: Theme.accent) }
                Spacer()
                Text(q.map { Fmt.price($0.price) } ?? "—").font(.title.monospacedDigit()).foregroundColor(Theme.change(change))
            }
            HStack(spacing: 4) {
                if let q {
                    Text("\(change >= 0 ? "▲" : "▼") \(Fmt.price(abs(q.change)))（\(Fmt.pct(abs(q.changePercent), digits: 2))）")
                }
                Text("・24 小時情報 \(news24.count) 則\(high > 0 ? "（高重要 \(high)）" : "")")
            }
            .foregroundColor(Theme.change(change))
            if let score {
                Text("綜合評估：\(score.verdict.rawValue)（\(score.total)）・支撐 \(score.support.map(Fmt.price) ?? "-") / 壓力 \(score.resistance.map(Fmt.price) ?? "-")")
                    .foregroundColor(Theme.verdict(score.verdict.rawValue))
            } else {
                Text("綜合評估計算中…").foregroundColor(Theme.secondary)
            }
            HStack(spacing: 12) {
                NavigationLink(value: Route.stock(item.code)) {
                    Text("K線分析").frame(maxWidth: .infinity).padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.accent))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("kline-\(item.code)")
                NavigationLink(value: Route.newsFor(item.code)) {
                    Text("看情報").frame(maxWidth: .infinity).padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.inner))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.stroke))
                }
                .buttonStyle(.plain)
                ActionButton(text: "移除") { store.removeWatch(item.code) }
                    .accessibilityIdentifier("remove-\(item.code)")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("watch-\(item.code)")
    }
}
