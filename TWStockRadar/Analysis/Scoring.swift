import Foundation

/// 單一計分項目
struct ScoreItem: Equatable, Hashable {
    let points: Double
    let text: String

    /// 顯示用分數字串，例如 +1、−0.5
    var pointsLabel: String {
        let sign = points > 0 ? "+" : (points < 0 ? "−" : "±")
        let v = abs(points)
        let num = v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v)
        return sign + num
    }
}

/// 綜合評估報告
struct ScoreReport: Equatable {
    let technicalItems: [ScoreItem]
    let chipItems: [ScoreItem]
    let newsItems: [ScoreItem]
    let support: Double?
    let resistance: Double?
    let close: Double

    /// 技術線型容易被「畫」出來，技術面打 6 折
    static let technicalWeight = 0.6

    var technicalRaw: Double { technicalItems.map(\.points).reduce(0, +) }
    var chipScore: Double { chipItems.map(\.points).reduce(0, +) }
    var newsScore: Double { newsItems.map(\.points).reduce(0, +) }

    var total: Int {
        Int((technicalRaw * Self.technicalWeight + chipScore + newsScore).rounded())
    }

    var verdict: Verdict { Verdict.from(total: total) }

    enum Verdict: String {
        case bullish = "偏多"
        case neutral = "中性觀望"
        case bearish = "偏空"

        static func from(total: Int) -> Verdict {
            if total >= 3 { return .bullish }
            if total <= -3 { return .bearish }
            return .neutral
        }
    }

    /// 一句話總結（對應參考圖 3）
    var headline: String {
        func n(_ v: Double) -> String {
            let s = v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v)
            return v > 0 ? "+\(s)" : s
        }
        var text = "技術面 \(n(technicalRaw))（×0.6）、籌碼面 \(n(chipScore))、消息面 \(n(newsScore))，合計 \(total) →「\(verdict.rawValue)」。"
        if let s = support, let r = resistance {
            text += "近期支撐約 \(Fmt.price(s))、壓力約 \(Fmt.price(r))。"
        }
        return text
    }
}

enum Scoring {

    /// 技術面計分
    static func technicalItems(_ candles: [Candle]) -> [ScoreItem] {
        guard candles.count >= 30, let last = candles.last else { return [] }
        let closes = candles.map(\.close)
        let ma5 = Indicators.sma(closes, period: 5)
        let ma10 = Indicators.sma(closes, period: 10)
        let ma20 = Indicators.sma(closes, period: 20)
        let ma60 = Indicators.sma(closes, period: 60)
        let n = candles.count - 1
        var items: [ScoreItem] = []

        // 月線
        if let m20 = ma20[n] {
            if last.close >= m20 {
                items.append(.init(points: 1, text: "收盤 \(Fmt.price(last.close)) 站上月線（MA20 \(Fmt.price(m20))）"))
            } else {
                items.append(.init(points: -1, text: "收盤 \(Fmt.price(last.close)) 跌破月線（MA20 \(Fmt.price(m20))）"))
            }
            if n >= 5, let prev = ma20[n - 5] {
                if m20 > prev { items.append(.init(points: 1, text: "月線上揚")) }
                if m20 < prev { items.append(.init(points: -1, text: "月線下彎")) }
            }
        }
        // 季線
        if let m60 = ma60[n] {
            if last.close >= m60 {
                items.append(.init(points: 1, text: "在季線（MA60 \(Fmt.price(m60))）之上，中期趨勢偏強"))
            } else {
                items.append(.init(points: -1, text: "在季線（MA60 \(Fmt.price(m60))）之下，中期趨勢偏弱"))
            }
        }
        // 均線排列
        if let a = ma5[n], let b = ma10[n], let c = ma20[n], let d = ma60[n] {
            if a > b && b > c && c > d { items.append(.init(points: 2, text: "均線多頭排列（5>10>20>60）")) }
            if a < b && b < c && c < d { items.append(.init(points: -2, text: "均線空頭排列（5<10<20<60）")) }
        }
        // 黃金／死亡交叉（MA5 與 MA20，近 3 日內）
        if let cross = recentCross(ma5, ma20, within: 3) {
            items.append(cross > 0
                         ? .init(points: 1, text: "MA5 上穿 MA20 黃金交叉")
                         : .init(points: -1, text: "MA5 下穿 MA20 死亡交叉"))
        }
        // KD
        let kd = Indicators.kd(candles)
        if let cur = kd[n], let prev = kd[n - 1] {
            if prev.k <= prev.d && cur.k > cur.d && cur.k < 30 {
                items.append(.init(points: 1, text: String(format: "KD 低檔黃金交叉（K %.1f）", cur.k)))
            } else if prev.k >= prev.d && cur.k < cur.d && cur.k > 70 {
                items.append(.init(points: -1, text: String(format: "KD 高檔死亡交叉（K %.1f）", cur.k)))
            }
        }
        // MACD 柱狀體翻正／翻負（近 3 日）
        let macd = Indicators.macd(closes)
        if let flip = histogramFlip(macd, within: 3) {
            items.append(flip > 0
                         ? .init(points: 2, text: "MACD 柱狀體翻正")
                         : .init(points: -2, text: "MACD 柱狀體翻負"))
        }
        // RSI
        if let r = Indicators.rsi(closes).last ?? nil {
            if r >= 80 { items.append(.init(points: -1, text: String(format: "RSI %.1f 過熱，追高風險", r))) }
            if r <= 20 { items.append(.init(points: 1, text: String(format: "RSI %.1f 超賣，留意反彈", r))) }
        }
        // 爆量
        let vols = candles.map(\.volume)
        if let avg20 = Indicators.sma(Array(vols.dropLast()), period: 20).last ?? nil, avg20 > 0,
           last.volume >= avg20 * 2 {
            let up = last.close >= candles[n - 1].close
            items.append(up
                         ? .init(points: 1, text: String(format: "爆量上漲（%.1f 倍均量）", last.volume / avg20))
                         : .init(points: -1, text: String(format: "爆量下跌（%.1f 倍均量）", last.volume / avg20)))
        }
        return items
    }

    /// 偵測 a 與 b 近 within 日內的交叉：+1 黃金、-1 死亡
    static func recentCross(_ a: [Double?], _ b: [Double?], within: Int) -> Int? {
        let n = a.count - 1
        guard n >= within else { return nil }
        for i in stride(from: n, to: n - within, by: -1) {
            guard let a0 = a[i - 1], let b0 = b[i - 1], let a1 = a[i], let b1 = b[i] else { continue }
            if a0 <= b0 && a1 > b1 { return 1 }
            if a0 >= b0 && a1 < b1 { return -1 }
        }
        return nil
    }

    static func histogramFlip(_ macd: [Indicators.MACD?], within: Int) -> Int? {
        let n = macd.count - 1
        guard n >= within else { return nil }
        for i in stride(from: n, to: n - within, by: -1) {
            guard let p = macd[i - 1], let c = macd[i] else { continue }
            if p.histogram <= 0 && c.histogram > 0 { return 1 }
            if p.histogram >= 0 && c.histogram < 0 { return -1 }
        }
        return nil
    }

    /// 消息面計分：近 7 天、同一事件只算一次、傳聞與未證實減半
    static func newsItems(_ news: [NewsItem], now: Date = Date()) -> [ScoreItem] {
        let cutoff = now.addingTimeInterval(-7 * 86400)
        let recent = news.filter { $0.date >= cutoff && $0.sentiment != .neutral }
        var seen = Set<String>()
        var items: [ScoreItem] = []
        for item in recent.sorted(by: { $0.importance > $1.importance || ($0.importance == $1.importance && $0.date > $1.date) }) {
            let key = item.eventKey.isEmpty ? item.id : item.eventKey
            guard !seen.contains(key) else { continue }
            seen.insert(key)
            let pts = item.sentiment.sign * item.tag.scoreWeight
            let suffix = (item.tag == .rumor || item.tag == .unverified) ? "（\(item.tag.rawValue)）" : ""
            items.append(.init(points: pts, text: "\(item.sentiment.rawValue)｜\(item.title)\(suffix)"))
        }
        return items
    }

    /// 組合完整報告
    static func report(candles: [Candle], news: [NewsItem], chip: ChipSummary?, now: Date = Date()) -> ScoreReport? {
        guard let last = candles.last else { return nil }
        let sr = Indicators.supportResistance(candles)
        let change5 = candles.count > 5 ? last.close - candles[candles.count - 6].close : 0
        return ScoreReport(
            technicalItems: technicalItems(candles),
            chipItems: chip.map { ChipAnalysis.scoreItems($0, priceChange5: change5) } ?? [],
            newsItems: newsItems(news, now: now),
            support: sr?.support,
            resistance: sr?.resistance,
            close: last.close
        )
    }
}
