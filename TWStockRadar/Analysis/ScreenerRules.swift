import Foundation

/// 全市場單檔快照（證交所／櫃買中心開放資料）
struct MarketRow: Codable, Equatable, Identifiable {
    var id: String { code }
    let code: String
    var name: String
    var industry: String = ""
    var market: StockInfo.Market
    var close: Double = 0
    var changePercent: Double = 0
    /// 成交值（元）
    var tradeValue: Double = 0
    var volume: Double = 0
    var per: Double?
    var pbr: Double?
    var dividendYield: Double?
    var revenueYoY: Double?
    var cumRevenueYoY: Double?

    /// ROE 推算 = PBR ÷ PER
    var impliedROE: Double? {
        guard let per, let pbr, per > 0 else { return nil }
        return pbr / per * 100
    }
}

/// 第二階段（前段班）深入資料
struct DeepData: Equatable {
    var annualEPS: [Double] = []
    var debtRatio: Double?
    var grossMargin: Double?
    var candles: [Candle] = []
    var newsTitles: [String] = []
}

enum ScreenerRules {

    /// 成交太少的冷門股排除（成交值 < 2000 萬）與非普通股
    static func liquid(_ rows: [MarketRow]) -> [MarketRow] {
        rows.filter { $0.tradeValue >= 20_000_000 && $0.code.count == 4 && $0.close > 0 }
    }

    /// 第一階段粗篩分數
    static func firstStageScore(_ r: MarketRow, period: ScreenPeriod) -> Double {
        switch period {
        case .long:
            var s = 0.0
            if let roe = r.impliedROE { s += min(roe, 40) / 4 }
            if let per = r.per, per > 0 { s += per < 12 ? 4 : (per < 20 ? 3 : (per < 30 ? 1 : -2)) }
            if let y = r.dividendYield { s += min(y, 8) / 2 }
            if let c = r.cumRevenueYoY { s += max(min(c, 50), -30) / 10 }
            return s
        case .mid:
            var s = 0.0
            if let y = r.revenueYoY { s += max(min(y, 80), -40) / 10 }
            if let c = r.cumRevenueYoY { s += max(min(c, 80), -40) / 10 }
            if let roe = r.impliedROE { s += min(roe, 30) / 6 }
            if let per = r.per, per > 0 { s += per < 15 ? 2 : (per < 25 ? 1 : -1) }
            return s
        case .short:
            var s = log10(max(r.tradeValue, 1)) - 7
            s += max(min(r.changePercent, 10), -10) / 2
            if let y = r.revenueYoY { s += max(min(y, 50), -30) / 20 }
            return s
        }
    }

    /// 第二階段（前段班）調整分數，並產生理由文字
    static func secondStageAdjust(_ r: MarketRow, deep: DeepData, period: ScreenPeriod) -> (delta: Double, notes: [String]) {
        var d = 0.0
        var notes: [String] = []
        switch period {
        case .long:
            let losses = deep.annualEPS.filter { $0 < 0 }.count
            if losses > 0 { d -= Double(losses) * 4; notes.append("近 5 年有 \(losses) 年虧損") }
            if deep.annualEPS.count >= 2, let f = deep.annualEPS.first, let l = deep.annualEPS.last, l > f {
                d += 2; notes.append("EPS 長期成長")
            }
            if let debt = deep.debtRatio, debt > 70 { d -= 1; notes.append(String(format: "負債比偏高 %.0f%%", debt)) }
            if let gm = deep.grossMargin, gm > 30 { d += 1; notes.append(String(format: "毛利率 %.1f%%", gm)) }
        case .mid:
            let closes = deep.candles.map(\.close)
            if let ma60 = Indicators.sma(closes, period: 60).last ?? nil, let c = closes.last, c < ma60 {
                d -= 3; notes.append("股價在季線之下")
            }
        case .short:
            let items = Scoring.technicalItems(deep.candles)
            d += items.map(\.points).reduce(0, +) * 0.6
            notes.append(contentsOf: items.prefix(3).map(\.text))
            if let sr = Indicators.supportResistance(deep.candles) {
                notes.append("支撐 \(Fmt.price(sr.support)) / 壓力 \(Fmt.price(sr.resistance))")
            }
        }
        return (d, notes)
    }

    /// 關鍵數據文字（對應參考圖 6 底部灰字）
    static func keyData(_ r: MarketRow, deep: DeepData?) -> String {
        var parts = ["\(r.market.displayName)・\(r.industry)・收盤 \(Fmt.num(r.close, digits: 1))"]
        if let per = r.per { parts.append("本益比 \(Fmt.num(per))") }
        if let roe = r.impliedROE { parts.append("ROE≈\(Fmt.pct(roe))") }
        if let y = r.dividendYield { parts.append("殖利率 \(Fmt.pct(y, digits: 2))") }
        if let y = r.revenueYoY { parts.append("月營收年增 \(Fmt.pct(y))") }
        if let y = r.cumRevenueYoY { parts.append("累計營收年增 \(Fmt.pct(y))") }
        if let eps = deep?.annualEPS, !eps.isEmpty {
            parts.append("近 \(eps.count) 年 EPS：" + eps.map { Fmt.num($0) }.joined(separator: "/"))
        }
        if let debt = deep?.debtRatio { parts.append("負債比 \(Fmt.pct(debt, digits: 0))") }
        if let gm = deep?.grossMargin { parts.append("毛利率 \(Fmt.pct(gm))") }
        return parts.joined(separator: "，")
    }
}
