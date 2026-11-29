import Foundation

/// 🌡️ 市場信心溫度計：把人氣面指標合成 0～100 的溫度
struct ThermometerReading: Equatable {
    struct Component: Equatable, Identifiable {
        var id: String { name }
        let name: String
        let temperature: Double
        let detail: String
        var level: String { Thermometer.componentLevel(temperature) }
    }

    let components: [Component]

    var temperature: Double {
        guard !components.isEmpty else { return 50 }
        return components.map(\.temperature).reduce(0, +) / Double(components.count)
    }
    var level: String { Thermometer.overallLevel(temperature) }
}

enum Thermometer {

    static func clamp(_ v: Double) -> Double { min(100, max(0, v)) }

    /// 整體五級：冷清／偏冷／正常／偏熱／過熱
    static func overallLevel(_ t: Double) -> String {
        switch t {
        case ..<20: return "冷清"
        case ..<40: return "偏冷"
        case ..<60: return "正常"
        case ..<80: return "偏熱"
        default: return "過熱"
        }
    }

    /// 單項五級：很冷／偏冷／正常／偏熱／很熱
    static func componentLevel(_ t: Double) -> String {
        switch t {
        case ..<20: return "很冷"
        case ..<40: return "偏冷"
        case ..<60: return "正常"
        case ..<80: return "偏熱"
        default: return "很熱"
        }
    }

    /// 成交量熱度：近 5 日均量 ÷ 20 日均量，今日爆量加溫
    static func volumeHeat(_ candles: [Candle]) -> ThermometerReading.Component? {
        guard candles.count >= 21, let last = candles.last else { return nil }
        let vols = candles.map(\.volume)
        let avg5 = vols.suffix(5).reduce(0, +) / 5
        let avg20 = vols.suffix(20).reduce(0, +) / 20
        guard avg20 > 0 else { return nil }
        let ratio = avg5 / avg20
        let spike = last.volume >= avg20 * 2
        let t = clamp(50 + (ratio - 1) * 60 + (spike ? 15 : 0))
        return .init(name: "成交量熱度", temperature: t,
                     detail: String(format: "5 日均量為 20 日均量 %.2f 倍%@", ratio, spike ? "，今日爆量" : ""))
    }

    /// 法人信心：外資、投信連買連賣天數（投信權重較高）
    static func institutionalHeat(_ chip: ChipSummary) -> ThermometerReading.Component {
        let t = clamp(50 + Double(chip.foreignStreak) * 4 + Double(chip.trustStreak) * 7)
        func s(_ v: Int) -> String { v > 0 ? "連買 \(v) 天" : (v < 0 ? "連賣 \(-v) 天" : "無連續") }
        return .init(name: "法人信心", temperature: t,
                     detail: "外資\(s(chip.foreignStreak))、投信\(s(chip.trustStreak))")
    }

    /// 散戶熱度：融資 20 日增減、券資比
    static func retailHeat(_ chip: ChipSummary) -> ThermometerReading.Component {
        let t = clamp(50 + chip.marginChange20Percent * 3 + (chip.shortMarginRatio > 20 ? 8 : 0))
        return .init(name: "散戶熱度", temperature: t,
                     detail: String(format: "融資 20 日 %@%.1f%%、券資比 %.1f%%",
                                    chip.marginChange20Percent >= 0 ? "+" : "", chip.marginChange20Percent,
                                    chip.shortMarginRatio))
    }

    /// 新聞風向：近 7 天利多比例，近 3 天轉熱或降溫（傳聞與未證實減半）
    static func newsHeat(_ news: [NewsItem], now: Date = Date()) -> ThermometerReading.Component? {
        let week = news.filter { $0.date >= now.addingTimeInterval(-7 * 86400) && $0.sentiment != .neutral }
        guard !week.isEmpty else { return nil }
        func ratio(_ arr: [NewsItem]) -> Double? {
            let bull = arr.filter { $0.sentiment == .bullish }.map(\.tag.scoreWeight).reduce(0, +)
            let bear = arr.filter { $0.sentiment == .bearish }.map(\.tag.scoreWeight).reduce(0, +)
            return bull + bear == 0 ? nil : bull / (bull + bear)
        }
        let r7 = ratio(week) ?? 0.5
        let r3 = ratio(week.filter { $0.date >= now.addingTimeInterval(-3 * 86400) })
        let trend = r3.map { ($0 - r7) * 40 } ?? 0
        let t = clamp(r7 * 100 + trend)
        var detail = String(format: "近 7 天利多比例 %.0f%%", r7 * 100)
        if let r3 { detail += r3 > r7 + 0.1 ? "，近 3 天轉熱" : (r3 < r7 - 0.1 ? "，近 3 天降溫" : "，近 3 天持平") }
        return .init(name: "新聞風向", temperature: t, detail: detail)
    }

    /// 價格情緒：RSI14
    static func priceHeat(_ candles: [Candle]) -> ThermometerReading.Component? {
        guard let r = Indicators.rsi(candles.map(\.close)).last ?? nil else { return nil }
        let mood = r >= 70 ? "追價情緒" : (r <= 30 ? "恐慌賣壓" : "情緒平穩")
        return .init(name: "價格情緒", temperature: r, detail: String(format: "RSI14 = %.1f（%@）", r, mood))
    }

    static func reading(candles: [Candle], chip: ChipSummary?, news: [NewsItem], now: Date = Date()) -> ThermometerReading {
        var comps: [ThermometerReading.Component] = []
        if let v = volumeHeat(candles) { comps.append(v) }
        if let chip {
            comps.append(institutionalHeat(chip))
            comps.append(retailHeat(chip))
        }
        if let n = newsHeat(news, now: now) { comps.append(n) }
        if let p = priceHeat(candles) { comps.append(p) }
        return ThermometerReading(components: comps)
    }
}
