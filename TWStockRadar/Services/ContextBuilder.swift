import Foundation

/// 把各種資料整理成給 AI 的文字脈絡（純函式）
enum ContextBuilder {

    static func stock(detail: StockDetailData, report: ScoreReport?, thermometer: ThermometerReading?,
                      evaluation: AIEvaluation?, holding: HoldingState) -> String {
        var lines: [String] = []
        let info = detail.info
        lines.append("【個股】\(info.name)（\(info.code)，\(info.market.displayName)，\(info.industry)）；使用者\(holding.rawValue)")
        if let q = detail.quote {
            lines.append("【報價】現價 \(Fmt.price(q.price))，漲跌 \(Fmt.signedPct(q.changePercent))，量 \(Fmt.lots(q.volume))")
        }
        let candles = detail.candles
        if !candles.isEmpty {
            let closes = candles.map(\.close)
            func last(_ v: [Double?]) -> String { (v.last ?? nil).map { Fmt.price($0) } ?? "-" }
            lines.append("【均線】MA5 \(last(Indicators.sma(closes, period: 5)))、MA10 \(last(Indicators.sma(closes, period: 10)))、MA20 \(last(Indicators.sma(closes, period: 20)))、MA60 \(last(Indicators.sma(closes, period: 60)))")
            if let kd = Indicators.kd(candles).last ?? nil { lines.append(String(format: "【KD】K %.1f、D %.1f", kd.k, kd.d)) }
            if let m = Indicators.macd(closes).last ?? nil {
                lines.append(String(format: "【MACD】DIF %.2f、訊號 %.2f、柱 %.2f", m.dif, m.signal, m.histogram))
            }
            if let r = Indicators.rsi(closes).last ?? nil { lines.append(String(format: "【RSI14】%.1f", r)) }
            let recent = candles.suffix(10).map { "\($0.date) 開\(Fmt.price($0.open)) 高\(Fmt.price($0.high)) 低\(Fmt.price($0.low)) 收\(Fmt.price($0.close)) 量\(Int($0.volume))" }
            lines.append("【近 10 日 K 線】\n" + recent.joined(separator: "\n"))
        }
        if let report {
            lines.append("【綜合評分】" + report.headline)
            lines.append("技術面：" + report.technicalItems.map { "\($0.pointsLabel) \($0.text)" }.joined(separator: "；"))
            lines.append("籌碼面：" + report.chipItems.map { "\($0.pointsLabel) \($0.text)" }.joined(separator: "；"))
        }
        if let c = detail.chip {
            lines.append("【籌碼】外資 5 日 \(Fmt.lots(c.foreign5))／20 日 \(Fmt.lots(c.foreign20))（連續 \(c.foreignStreak) 天）、投信 5 日 \(Fmt.lots(c.trust5))（連續 \(c.trustStreak) 天）、融資餘額 \(Fmt.lots(c.marginBalance))（20 日 \(Fmt.signedPct(c.marginChange20Percent))）、券資比 \(Fmt.pct(c.shortMarginRatio))")
        }
        if let t = thermometer {
            lines.append("【市場信心溫度】\(Int(t.temperature))°（\(t.level)）：" + t.components.map { "\($0.name) \($0.level)（\($0.detail)）" }.joined(separator: "；"))
        }
        if let f = detail.fundamentals {
            lines.append(fundamentals(f, price: detail.quote?.price ?? candles.last?.close))
        }
        let news = detail.news.filter { $0.date >= Date().addingTimeInterval(-7 * 86400) }.prefix(15)
        if !news.isEmpty {
            lines.append("【近 7 天消息（含查證標籤）】\n" + news.map { "\(Fmt.shortTime($0.date)) \(NewsAnalysis.label($0)) \($0.title)" }.joined(separator: "\n"))
        }
        if let e = evaluation {
            lines.append("【先前 AI 評估（\(Fmt.shortTime(e.evaluatedAt))）】\(e.verdict)；\(e.summary)；買進 \(e.buyLow.map(Fmt.price) ?? "-")～\(e.buyHigh.map(Fmt.price) ?? "-")、停損 \(e.stopLoss.map(Fmt.price) ?? "-")、目標 \(e.target.map(Fmt.price) ?? "-")")
        }
        return lines.joined(separator: "\n")
    }

    static func fundamentals(_ f: FundamentalBundle, price: Double?) -> String {
        var lines = ["【財報】"]
        let v = f.valuation
        lines.append("本益比 \(v.per.map { Fmt.num($0) } ?? "-")、股價淨值比 \(v.pbr.map { Fmt.num($0) } ?? "-")、殖利率 \(v.dividendYield.map { Fmt.pct($0) } ?? "-")")
        if let eps = EarningsForecast.trailingEPS(f.quarters) { lines.append("近四季 EPS \(Fmt.num(eps))") }
        for q in f.quarters.suffix(8) {
            lines.append("\(q.quarter) 營收 \(Fmt.bigMoney(q.revenue))、毛利率 \(Fmt.pct(q.grossMargin))、營益率 \(Fmt.pct(q.operatingMargin))、EPS \(Fmt.num(q.eps))")
        }
        for m in f.monthRevenues.suffix(6) {
            lines.append("\(m.year)/\(m.month) 月營收 \(Fmt.bigMoney(m.revenue))、年增 \(Fmt.signedPct(m.yoy))")
        }
        for fc in EarningsForecast.forecast(quarters: f.quarters, revenues: f.monthRevenues, price: price) {
            lines.append("預估 \(fc.label) EPS \(Fmt.num(fc.low))～\(Fmt.num(fc.high))（中值 \(Fmt.num(fc.mid))）")
        }
        if let d = f.health.debtRatio { lines.append("負債比 \(Fmt.pct(d))") }
        return lines.joined(separator: "\n")
    }

    static func briefing(news: [NewsItem], watchlist: [WatchItem], quotes: [String: Quote], scores: [String: ScoreReport]) -> String {
        var lines: [String] = ["【自選股】"]
        for w in watchlist {
            var l = "\(w.name)（\(w.code)）"
            if let q = quotes[w.code] { l += " 現價 \(Fmt.price(q.price)) \(Fmt.signedPct(q.changePercent))" }
            if let s = scores[w.code] { l += "；綜合評估 \(s.verdict.rawValue)（\(s.total)）" }
            lines.append(l)
        }
        let recent = news.filter { $0.date >= Date().addingTimeInterval(-86400) }.prefix(60)
        lines.append("【過去 24 小時情報】")
        lines += recent.map { "\(Fmt.shortTime($0.date)) \($0.stockCode.isEmpty ? "" : "[\($0.stockCode)]") \(NewsAnalysis.label($0)) \($0.title)（\($0.source)）" }
        return lines.joined(separator: "\n")
    }
}
