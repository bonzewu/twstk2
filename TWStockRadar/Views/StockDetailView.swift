import SwiftUI

/// 個股頁：溫度計、K 線、適不適合買、綜合評估、籌碼、財報、價格提醒、問 AI、近期情報
struct StockDetailView: View {
    @EnvironmentObject var store: AppStore
    let code: String
    @State private var detail: StockDetailData?
    @State private var loading = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                if loading && detail == nil {
                    ProgressView("載入 K 線、籌碼與財報…").frame(maxWidth: .infinity).padding(40)
                }
                if let d = detail {
                    if !d.errors.isEmpty {
                        Card {
                            ForEach(d.errors, id: \.self) { Text("⚠️ \($0)").foregroundColor(Theme.gold).font(.callout) }
                        }
                    }
                    let news = store.newsFor(code: code)
                    let thermo = Thermometer.reading(candles: d.candles, chip: d.chip, news: news)
                    ThermometerCard(reading: thermo)
                    Card { KLineChartView(candles: d.candles) }
                    EvaluationCard(detail: d)
                    if let report = Scoring.report(candles: d.candles, news: news, chip: d.chip) {
                        ScoreCard(report: report)
                    }
                    if let chip = d.chip { ChipCard(chip: chip) }
                    if let f = d.fundamentals { FinancialCard(detail: d, bundle: f) }
                    PriceAlertCard(code: code)
                    ChatCard(detail: d)
                    RecentNewsCard(code: code)
                }
            }
            .padding(20)
        }
        .accessibilityIdentifier("detailScroll")
        .background(Theme.bg)
        .navigationTitle("\(store.info(for: code).name) \(code)")
        .toolbar {
            if !store.isWatched(code) {
                Button("＋自選") { store.addWatch(store.info(for: code)) }
            }
            Button { Task { await reload() } } label: { Label("重新整理", systemImage: "arrow.clockwise") }
        }
        .task { await reload() }
    }

    private func reload() async {
        loading = true
        detail = await store.loadDetail(code: code)
        loading = false
    }

    private var header: some View {
        let info = store.info(for: code)
        let q = store.quotes[code] ?? detail?.quote
        return HStack(alignment: .firstTextBaseline) {
            Text("\(info.name)  \(code)").font(.largeTitle.bold())
            Text("\(info.market.displayName)・\(info.industry)").foregroundColor(Theme.secondary)
            Spacer()
            if let q {
                Text("\(Fmt.price(q.price)) \(q.change >= 0 ? "▲" : "▼")\(Fmt.pct(abs(q.changePercent), digits: 2))")
                    .font(.title.monospacedDigit()).foregroundColor(Theme.change(q.change))
                    .accessibilityIdentifier("headerPrice")
            }
        }
    }
}

// MARK: - 🌡️ 市場信心溫度計

struct ThermometerCard: View {
    let reading: ThermometerReading

    var body: some View {
        Card("🌡️ 市場信心溫度計") {
            HStack(alignment: .center, spacing: 16) {
                Text("\(Int(reading.temperature))°").font(.system(size: 44, weight: .bold).monospacedDigit())
                    .foregroundColor(color(reading.temperature))
                VStack(alignment: .leading) {
                    Text(reading.level).font(.title2.bold()).foregroundColor(color(reading.temperature))
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(LinearGradient(colors: [Theme.accent, Theme.down, Theme.gold, Theme.up],
                                                          startPoint: .leading, endPoint: .trailing)).opacity(0.35)
                            Circle().fill(.white).frame(width: 12, height: 12)
                                .offset(x: g.size.width * CGFloat(reading.temperature / 100) - 6)
                        }
                    }
                    .frame(height: 12)
                }
            }
            ForEach(reading.components) { c in
                HStack {
                    Text(c.name).frame(width: 90, alignment: .leading)
                    Text(c.level).foregroundColor(color(c.temperature)).frame(width: 44, alignment: .leading)
                    Text(c.detail).foregroundColor(Theme.secondary)
                    Spacer()
                    Text("\(Int(c.temperature))°").monospacedDigit()
                }
                .font(.callout)
            }
            Text("溫度只描述「大家現在熱不熱」，不預測漲跌。過熱＝追價的人多，也最容易買在高點；偏冷＝關注度低。")
                .font(.caption).foregroundColor(Theme.secondary)
        }
        .accessibilityIdentifier("thermometerCard")
    }

    private func color(_ t: Double) -> Color {
        t >= 80 ? Theme.up : (t >= 60 ? Theme.gold : (t >= 40 ? .white : Theme.accent))
    }
}

// MARK: - 現在適不適合買？

struct EvaluationCard: View {
    @EnvironmentObject var store: AppStore
    let detail: StockDetailData

    var body: some View {
        let code = detail.info.code
        let holding = store.holding(of: code)
        Card("現在適不適合買？") {
            Text("一個按鈕做完：AI 先分析這檔還沒看過的新聞（利多利空、是否證實），再結合 K 線、均線、KD、MACD、量能、籌碼與財報，給出結論、技術面與消息面判讀、買進區間、停損與目標價。")
                .foregroundColor(Theme.secondary).font(.callout)
            HStack(spacing: 10) {
                Text("我目前：").foregroundColor(Theme.secondary)
                ForEach(HoldingState.allCases, id: \.self) { h in
                    Pill(text: h.rawValue, selected: holding == h) {
                        if store.isWatched(code) { store.setHolding(code, h) } else { localHolding = h }
                    }
                    .accessibilityIdentifier("holding-\(h.rawValue)")
                }
                Spacer()
                Button {
                    store.evaluate(detail: detail, holding: store.isWatched(code) ? holding : localHolding)
                } label: {
                    Label("AI 分析並評估", systemImage: "sparkles").padding(.horizontal, 10).padding(.vertical, 4)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("evaluateButton")
            }
            if let e = store.state.evaluations[code] {
                EvaluationResult(e: e, currentPrice: store.quotes[code]?.price ?? detail.candles.last?.close)
            }
        }
    }

    @State private var localHolding: HoldingState = .notHolding
}

struct EvaluationResult: View {
    let e: AIEvaluation
    let currentPrice: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(e.verdict).font(.system(size: 40, weight: .bold)).foregroundColor(Theme.verdict(e.verdict))
                .accessibilityIdentifier("verdictText")
            Text("信心：\(e.confidence)　週期：\(e.horizon)　（\(Fmt.shortTime(e.evaluatedAt)) 評估・\(e.holding.rawValue)）")
                .foregroundColor(Theme.secondary)
            Text(e.summary).font(.title3)
            VStack(alignment: .leading, spacing: 6) {
                if let lo = e.buyLow, let hi = e.buyHigh {
                    Text("買進區間：\(Fmt.num(lo, digits: 1)) ～ \(Fmt.num(hi, digits: 1))")
                }
                if let s = e.stopLoss { Text("停損參考：\(Fmt.num(s, digits: 1))（跌破代表看法錯了）").foregroundColor(Theme.down) }
                if let t = e.target { Text("第一目標：\(Fmt.num(t, digits: 1))").foregroundColor(Theme.up) }
                let price = currentPrice ?? e.priceAtEvaluation
                if let ratio = RiskReward.ratio(price: price, stopLoss: e.stopLoss, target: e.target) {
                    Text("以現價 \(Fmt.num(price, digits: 1)) 計算：潛在報酬 / 風險 ≈ \(Fmt.num(ratio, digits: 1)) 倍\(RiskReward.isWorthIt(ratio) ? "" : "（偏低，不划算）")")
                        .foregroundColor(Theme.secondary)
                }
            }
            .font(.title3.monospacedDigit())
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12).fill(Theme.inner))

            DisclosureGroup("判讀細節：技術面、消息面、理由、風險") {
                VStack(alignment: .leading, spacing: 8) {
                    labeled("技術面判讀", e.technical)
                    labeled("消息面判讀", e.news)
                    labeled("支持理由", e.reasons.map { "・\($0)" }.joined(separator: "\n"))
                    labeled("風險", e.risks.map { "・\($0)" }.joined(separator: "\n"))
                    labeled("什麼情況結論會改變", e.changeConditions)
                }
                .padding(.top, 6)
            }
            Text("技術指標與 AI 判斷都可能出錯，盤整時 KD 常常假交叉。結論只供參考、不構成投資建議；進場前先想好停損，跌破就走。")
                .font(.caption).foregroundColor(Theme.secondary)
        }
        .textSelection(.enabled)
    }

    @ViewBuilder
    private func labeled(_ title: String, _ text: String) -> some View {
        if !text.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).bold()
                Text(text).foregroundColor(Theme.secondary)
            }
        }
    }
}

// MARK: - 綜合評估（規則計分）

struct ScoreCard: View {
    let report: ScoreReport

    var body: some View {
        Card {
            Text("綜合評估（規則計分）").foregroundColor(Theme.secondary)
            Text(report.verdict.rawValue).font(.system(size: 36, weight: .bold)).foregroundColor(Theme.verdict(report.verdict.rawValue))
            Text(report.headline).font(.title3)
            section("技術面（打 6 折）", report.technicalItems)
            section("籌碼面", report.chipItems)
            section("消息面（近 7 天，傳聞與未證實減半計分）", report.newsItems)
        }
        .accessibilityIdentifier("scoreCard")
    }

    @ViewBuilder
    private func section(_ title: String, _ items: [ScoreItem]) -> some View {
        Text(title).font(.headline).padding(.top, 6)
        if items.isEmpty {
            Text("（無加減分項目）").foregroundColor(Theme.secondary)
        }
        ForEach(items, id: \.self) { i in
            Text("\(i.pointsLabel) \(i.text)").foregroundColor(Theme.points(i.points))
        }
    }
}
