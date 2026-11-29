import SwiftUI

/// AI 選股：選類股、期間、檔數 → 開始 AI 選股（上市＋上櫃）
struct ScreenerView: View {
    @EnvironmentObject var store: AppStore
    @State private var sector: SectorFilter = .electronicsAll
    @State private var period: ScreenPeriod = .long

    var body: some View {
        let result = store.state.screenResults[PersistedState.screenKey(sector, period)]
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Card("AI 選股（上市＋上櫃）") {
                    HStack {
                        Picker("類股", selection: $sector) {
                            ForEach(SectorFilter.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .frame(width: 260)
                        .accessibilityIdentifier("sectorPicker")
                        Picker("檔數", selection: Binding(get: { store.state.settings.screenCount },
                                                         set: { v in store.update { $0.settings.screenCount = v } })) {
                            ForEach([3, 5, 8, 10], id: \.self) { Text("\($0) 檔").tag($0) }
                        }
                        .frame(width: 140)
                    }
                    HStack {
                        Text("期間：").foregroundColor(Theme.secondary)
                        ForEach(ScreenPeriod.allCases) { p in
                            Pill(text: p.detail, selected: period == p) { period = p }
                                .accessibilityIdentifier("period-\(p.rawValue)")
                        }
                        Spacer()
                        Button {
                            store.startScreening(sector: sector, period: period, count: store.state.settings.screenCount)
                        } label: { Label("開始 AI 選股", systemImage: "sparkles") }
                            .buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("startScreening")
                    }
                    Text(periodHelp).font(.caption).foregroundColor(Theme.secondary)
                    Text("成交太少的冷門股會先排除；第一次要下載全市場資料，長期選股還會逐檔讀財報，約需 1～3 分鐘。選股是研究參考，不保證獲利。")
                        .font(.caption).foregroundColor(Theme.secondary)
                }

                if let r = result {
                    Card {
                        Text("\(r.sector.rawValue)・\(r.period.detail)").font(.title3.bold())
                        Text("選股時間：\(Fmt.shortTime(r.createdAt))").font(.caption).foregroundColor(Theme.secondary)
                        Text(r.overview)
                    }
                    ForEach(r.picks) { PickCard(pick: $0) }
                } else {
                    Text("這個類股／期間還沒有選股結果。").foregroundColor(Theme.secondary)
                }
            }
            .padding(20)
        }
        .background(Theme.bg)
        .navigationTitle("AI 選股")
    }

    private var periodHelp: String {
        switch period {
        case .long: return "長期：ROE（PBR÷PER 推算）、合理本益比、殖利率、累計營收成長 → 前段班再讀近 5 年 EPS、負債比、毛利率，虧損年度大幅扣分"
        case .mid: return "中期：月營收與累計營收年增、獲利能力、本益比 → 前段班再看 K 線，季線之下扣分"
        case .short: return "短期：成交值、當日強弱、營收 → 前段班再看均線、KD、MACD、量能與近期消息，列出支撐壓力"
        }
    }
}

struct PickCard: View {
    @EnvironmentObject var store: AppStore
    let pick: ScreenPick

    var body: some View {
        Card {
            HStack {
                Text("\(pick.rank). \(pick.name)  \(pick.code)").font(.title3.bold())
                Spacer()
                Badge(text: pick.position)
            }
            Text(pick.industry).font(.caption).foregroundColor(Theme.secondary)
            Text("📌 \(pick.reason)")
            Text("⚠️ 風險：\(pick.risk)").foregroundColor(Theme.gold)
            Text("👀 \(pick.watch)").foregroundColor(Theme.accent)
            Text(pick.keyData).font(.caption).foregroundColor(Theme.secondary)
            HStack(spacing: 12) {
                NavigationLink(value: Route.stock(pick.code)) {
                    Text("K線分析").frame(maxWidth: .infinity).padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.inner))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.stroke))
                }
                .buttonStyle(.plain)
                ActionButton(text: store.isWatched(pick.code) ? "已在自選" : "＋自選", primary: true) {
                    store.addWatch(StockInfo(code: pick.code, name: pick.name, industry: pick.industry, market: store.info(for: pick.code).market))
                }
                .accessibilityIdentifier("addPick-\(pick.code)")
            }
        }
        .textSelection(.enabled)
    }
}
