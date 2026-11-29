import SwiftUI
import Charts

// MARK: - 🧮 籌碼分析

struct ChipCard: View {
    let chip: ChipSummary

    var body: some View {
        Card("🧮 籌碼分析") {
            Text("三大法人").font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 4) {
                GridRow {
                    Text("").gridColumnAlignment(.leading)
                    Text("5 日").foregroundColor(Theme.secondary)
                    Text("20 日").foregroundColor(Theme.secondary)
                    Text("連買／連賣").foregroundColor(Theme.secondary)
                }
                row("外資", chip.foreign5, chip.foreign20, chip.foreignStreak)
                row("投信", chip.trust5, chip.trust20, chip.trustStreak)
                row("自營商", chip.dealer5, chip.dealer20, chip.dealerStreak)
            }
            .font(.callout.monospacedDigit())
            if !chip.recent10.isEmpty {
                Text("近 10 日外資＋投信買賣超（張）").font(.caption).foregroundColor(Theme.secondary)
                Chart(chip.recent10, id: \.date) { d in
                    BarMark(x: .value("日期", String(d.date.suffix(5))), y: .value("張", d.value))
                        .foregroundStyle(d.value >= 0 ? Theme.up : Theme.down)
                }
                .frame(height: 130)
            }
            Divider()
            Text("融資融券").font(.headline)
            KVRow(key: "融資餘額", value: Fmt.lots(chip.marginBalance))
            KVRow(key: "融資 5 日／20 日增減", value: "\(Fmt.lots(chip.marginChange5))／\(Fmt.lots(chip.marginChange20))（\(Fmt.signedPct(chip.marginChange20Percent))）")
            KVRow(key: "融券餘額", value: Fmt.lots(chip.shortBalance))
            KVRow(key: "券資比", value: Fmt.pct(chip.shortMarginRatio))
            Divider()
            if let r = chip.foreignRatio {
                KVRow(key: "外資持股比例", value: "\(Fmt.pct(r, digits: 2))（20 日 \(chip.foreignRatioChange20.map { String(format: "%+.2f", $0) } ?? "-")）")
            }
            if let m = chip.latestMajor {
                KVRow(key: "集保 400 張以上大戶", value: Fmt.pct(m.over400, digits: 2))
                KVRow(key: "集保 1000 張以上大戶", value: "\(Fmt.pct(m.over1000, digits: 2))\(chip.majorTrend1000.map { String(format: "（累積變化 %+.2f）", $0) } ?? "（每週記錄，累積後可看趨勢）")")
            }
            Text("技術線型容易被主力「畫」出來，綜合評分中技術面打 6 折，籌碼面與消息面權重較高。")
                .font(.caption).foregroundColor(Theme.secondary)
        }
        .accessibilityIdentifier("chipCard")
    }

    private func row(_ name: String, _ v5: Double, _ v20: Double, _ streak: Int) -> some View {
        GridRow {
            Text(name)
            Text(Fmt.lots(v5)).foregroundColor(Theme.change(v5))
            Text(Fmt.lots(v20)).foregroundColor(Theme.change(v20))
            Text(streak > 0 ? "連買 \(streak) 天" : (streak < 0 ? "連賣 \(-streak) 天" : "—")).foregroundColor(Theme.change(Double(streak)))
        }
    }
}

// MARK: - 📊 財報分析與獲利預估

struct FinancialCard: View {
    @EnvironmentObject var store: AppStore
    let detail: StockDetailData
    let bundle: FundamentalBundle

    var body: some View {
        let price = store.quotes[detail.info.code]?.price ?? detail.candles.last?.close
        Card("📊 財報分析與獲利預估") {
            Text("估值").font(.headline)
            KVRow(key: "本益比（PER）", value: bundle.valuation.per.map { Fmt.num($0) } ?? "-")
            KVRow(key: "股價淨值比（PBR）", value: bundle.valuation.pbr.map { Fmt.num($0) } ?? "-")
            KVRow(key: "殖利率", value: bundle.valuation.dividendYield.map { Fmt.pct($0) } ?? "-")
            KVRow(key: "近四季 EPS", value: EarningsForecast.trailingEPS(bundle.quarters).map { Fmt.num($0) } ?? "-")
            KVRow(key: "ROE（近四季）", value: EarningsForecast.roe(bundle.quarters, equity: bundle.health.equity).map { Fmt.pct($0) } ?? "-", color: Theme.up)

            if !bundle.quarters.isEmpty {
                Text("近 8 季 EPS").font(.headline).padding(.top, 6)
                Chart(bundle.quarters) { q in
                    BarMark(x: .value("季", q.shortLabel), y: .value("EPS", q.eps))
                        .foregroundStyle(q.eps >= 0 ? Theme.up : Theme.down)
                        .annotation(position: .top) { Text(Fmt.num(q.eps)).font(.caption2) }
                }
                .frame(height: 180)
                .accessibilityIdentifier("epsChart")

                Grid(alignment: .trailing, horizontalSpacing: 16, verticalSpacing: 3) {
                    GridRow {
                        Text("季別").gridColumnAlignment(.leading)
                        Text("營收"); Text("毛利率"); Text("營益率"); Text("EPS")
                    }.foregroundColor(Theme.secondary)
                    ForEach(bundle.quarters.reversed()) { q in
                        GridRow {
                            Text(q.quarter).gridColumnAlignment(.leading)
                            Text(Fmt.bigMoney(q.revenue)); Text(Fmt.pct(q.grossMargin))
                            Text(Fmt.pct(q.operatingMargin)); Text(Fmt.num(q.eps))
                        }
                    }
                }
                .font(.callout.monospacedDigit())
                if !bundle.annualEPS.isEmpty {
                    Text("年度 EPS：" + bundle.annualEPS.keys.sorted().map { "\($0) \(Fmt.num(bundle.annualEPS[$0]!))" }.joined(separator: "、"))
                        .foregroundColor(Theme.secondary)
                }
            }

            if !bundle.monthRevenues.isEmpty {
                Text("近 6 個月營收").font(.headline).padding(.top, 6)
                ForEach(bundle.monthRevenues.suffix(6).reversed()) { m in
                    HStack {
                        Text("\(String(m.year))/\(m.month)").foregroundColor(Theme.secondary)
                        Spacer()
                        Text(Fmt.bigMoney(m.revenue)).foregroundColor(Theme.change(m.yoy))
                        Text("年增 \(Fmt.signedPct(m.yoy))").foregroundColor(Theme.change(m.yoy)).frame(width: 130, alignment: .trailing)
                    }
                    .monospacedDigit()
                }
            }

            Text("財務體質").font(.headline).padding(.top, 6)
            KVRow(key: "負債比", value: bundle.health.debtRatio.map { Fmt.pct($0) } ?? "-")
            KVRow(key: "流動比", value: bundle.health.currentRatio.map { Fmt.pct($0) } ?? "-")
            KVRow(key: "現金", value: bundle.health.cash.map { Fmt.bigMoney($0) } ?? "-")
            KVRow(key: "自由現金流", value: bundle.health.freeCashFlow.map { Fmt.bigMoney($0) } ?? "-")

            let forecasts = EarningsForecast.forecast(quarters: bundle.quarters, revenues: bundle.monthRevenues, price: price)
            if !forecasts.isEmpty {
                Text("未來獲利預估（規則推算）").font(.headline).padding(.top, 6)
                ForEach(forecasts, id: \.label) { f in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(f.label).foregroundColor(Theme.secondary)
                        Text("EPS 約 \(Fmt.num(f.low)) ～ \(Fmt.num(f.high))（中值 \(Fmt.num(f.mid))）").font(.title3.bold().monospacedDigit())
                        Text(f.note).font(.callout).foregroundColor(Theme.secondary)
                    }
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Theme.inner))
                }
                .accessibilityIdentifier("forecastBox")
            }

            HStack {
                Text("AI 財報解讀").font(.headline)
                Spacer()
                Button("AI 解讀財報＋查法說與法人預估") { store.interpretFinancials(detail: detail) }
            }
            .padding(.top, 6)
            if let text = store.state.financialAI[detail.info.code] {
                MarkdownText(text: text)
            }
            Text("「預估」不是實際獲利，會因景氣、匯率、一次性損益等因素產生落差。ETF、新上市或金融等特殊行業可能沒有完整資料。")
                .font(.caption).foregroundColor(Theme.secondary)
        }
    }
}

// MARK: - 🔔 價格提醒

struct PriceAlertCard: View {
    @EnvironmentObject var store: AppStore
    let code: String
    @State private var tp = ""
    @State private var sl = ""

    var body: some View {
        Card("🔔 價格提醒") {
            if let item = store.watchItem(code) {
                HStack {
                    TextField("停利價（高點）", text: $tp).textFieldStyle(.roundedBorder).accessibilityIdentifier("takeProfitField")
                    TextField("停損價", text: $sl).textFieldStyle(.roundedBorder).accessibilityIdentifier("stopLossField")
                    Button("儲存") {
                        store.updateWatch(code) {
                            $0.alert.takeProfit = Double(tp)
                            $0.alert.stopLoss = Double(sl)
                        }
                        store.showToast("已儲存價格提醒")
                    }
                }
                HStack {
                    Button("把 AI 價位填入停利／停損") {
                        guard let e = store.state.evaluations[code] else {
                            store.showToast("請先按「AI 分析並評估」"); return
                        }
                        tp = e.target.map { Fmt.price($0) } ?? ""
                        sl = e.stopLoss.map { Fmt.price($0) } ?? ""
                        store.updateWatch(code) { $0.alert.takeProfit = e.target; $0.alert.stopLoss = e.stopLoss }
                        store.showToast("已填入 AI 價位")
                    }
                    .accessibilityIdentifier("fillAIPrices")
                    Toggle("用 AI 評估的目標價／停損價", isOn: Binding(
                        get: { item.alert.useAIPrices },
                        set: { v in store.updateWatch(code) { $0.alert.useAIPrices = v } }))
                }
                Text("盤中（09:00～13:35）每 5 分鐘查價：到停利價一定響鈴並附 AI「已持有」判斷；接近 AI 目標價時 AI 判斷減碼／出場才響鈴；跌破停損價響鈴。同一檔同一種提醒一天只響一次。")
                    .font(.caption).foregroundColor(Theme.secondary)
                    .onAppear {
                        tp = item.alert.takeProfit.map { Fmt.price($0) } ?? ""
                        sl = item.alert.stopLoss.map { Fmt.price($0) } ?? ""
                    }
            } else {
                Text("股票要在自選股裡才會監控。").foregroundColor(Theme.secondary)
                Button("＋加入自選") { store.addWatch(store.info(for: code)) }
            }
        }
    }
}

// MARK: - 💬 問 AI

struct ChatCard: View {
    @EnvironmentObject var store: AppStore
    let detail: StockDetailData
    @State private var input = ""

    static let suggestions = ["現在可以加碼嗎？", "停損該設多少？", "最近為什麼跌？", "本益比這樣算貴嗎？"]

    var body: some View {
        let code = detail.info.code
        let messages = store.state.chats[code] ?? []
        Card {
            HStack {
                Text("💬 問 AI").font(.title3.bold())
                Spacer()
                Button("清除") { store.clearChat(code) }.disabled(messages.isEmpty)
            }
            Text("AI 每次回答都會參考最新 K 線與技術指標、綜合評分、財報與獲利預估、近 7 天消息，以及你先前的評估與持有狀態；資料沒有的會上網查並註明來源。每問一次算一次 AI 用量。")
                .font(.caption).foregroundColor(Theme.secondary)
            ForEach(messages) { m in
                HStack {
                    if m.role == .user { Spacer(minLength: 80) }
                    VStack(alignment: .leading) {
                        if m.role == .model { MarkdownText(text: m.text) } else { Text(m.text) }
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 12).fill(m.role == .user ? Theme.accent.opacity(0.35) : Theme.inner))
                    if m.role == .model { Spacer(minLength: 80) }
                }
            }
            HStack {
                ForEach(Self.suggestions, id: \.self) { s in
                    Button(s) { store.ask(detail: detail, question: s) }.buttonStyle(.bordered)
                }
            }
            HStack {
                TextField("輸入問題，例如「現在可以加碼嗎？」", text: $input)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(send)
                    .accessibilityIdentifier("chatInput")
                Button("送出", action: send).buttonStyle(.borderedProminent)
            }
        }
    }

    private func send() {
        store.ask(detail: detail, question: input)
        input = ""
    }
}

// MARK: - 近期情報

struct RecentNewsCard: View {
    @EnvironmentObject var store: AppStore
    let code: String

    var body: some View {
        let items = store.newsFor(code: code).filter { $0.date >= Date().addingTimeInterval(-7 * 86400) }
        let events = Set(items.map { $0.eventKey.isEmpty ? $0.id : $0.eventKey }).count
        Card("近 7 天情報（\(events) 件事，共 \(items.count) 則報導）") {
            ForEach(items.prefix(20)) { n in NewsLine(item: n) }
            if items.count > 20 { NavigationLink("看全部情報", value: Route.newsFor(code)) }
        }
    }
}
