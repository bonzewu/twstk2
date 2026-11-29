import Foundation

/// 籌碼分析結果（由原始資料以純函式算出）
struct ChipSummary: Equatable {
    var foreign5: Double = 0
    var foreign20: Double = 0
    var trust5: Double = 0
    var trust20: Double = 0
    var dealer5: Double = 0
    var dealer20: Double = 0
    /// 連買為正、連賣為負的天數
    var foreignStreak: Int = 0
    var trustStreak: Int = 0
    var dealerStreak: Int = 0
    var marginBalance: Double = 0
    var marginChange5: Double = 0
    var marginChange20: Double = 0
    /// 融資 20 日增減百分比
    var marginChange20Percent: Double = 0
    var shortBalance: Double = 0
    /// 券資比 %
    var shortMarginRatio: Double = 0
    var foreignRatio: Double?
    var foreignRatioChange20: Double?
    var latestMajor: MajorHolderSnapshot?
    var majorTrend1000: Double?
    /// 近 10 日（日期, 外資＋投信）
    var recent10: [(date: String, value: Double)] = []

    static func == (lhs: ChipSummary, rhs: ChipSummary) -> Bool {
        lhs.foreign5 == rhs.foreign5 && lhs.trust5 == rhs.trust5 && lhs.marginBalance == rhs.marginBalance
            && lhs.foreignStreak == rhs.foreignStreak && lhs.trustStreak == rhs.trustStreak
    }
}

enum ChipAnalysis {

    /// 計算連買／連賣天數：從最新一天往回數同號天數
    static func streak(_ values: [Double]) -> Int {
        guard let last = values.last, last != 0 else { return 0 }
        let positive = last > 0
        var count = 0
        for v in values.reversed() {
            if (positive && v > 0) || (!positive && v < 0) { count += 1 } else { break }
        }
        return positive ? count : -count
    }

    static func summarize(institutional: [InstitutionalDay],
                          margin: [MarginDay],
                          foreignHolding: [ForeignHoldingDay],
                          majorHistory: [MajorHolderSnapshot]) -> ChipSummary {
        var s = ChipSummary()
        let sum: ([Double], Int) -> Double = { arr, n in arr.suffix(n).reduce(0, +) }
        let f = institutional.map(\.foreign)
        let t = institutional.map(\.trust)
        let d = institutional.map(\.dealer)
        s.foreign5 = sum(f, 5); s.foreign20 = sum(f, 20)
        s.trust5 = sum(t, 5); s.trust20 = sum(t, 20)
        s.dealer5 = sum(d, 5); s.dealer20 = sum(d, 20)
        s.foreignStreak = streak(f)
        s.trustStreak = streak(t)
        s.dealerStreak = streak(d)
        s.recent10 = institutional.suffix(10).map { ($0.date, $0.foreign + $0.trust) }

        if let last = margin.last {
            s.marginBalance = last.marginBalance
            s.shortBalance = last.shortBalance
            s.shortMarginRatio = last.marginBalance == 0 ? 0 : last.shortBalance / last.marginBalance * 100
            let ago5 = margin.dropLast(5).last ?? margin.first!
            let ago20 = margin.dropLast(20).last ?? margin.first!
            s.marginChange5 = last.marginBalance - ago5.marginBalance
            s.marginChange20 = last.marginBalance - ago20.marginBalance
            s.marginChange20Percent = ago20.marginBalance == 0 ? 0 : s.marginChange20 / ago20.marginBalance * 100
        }
        if let last = foreignHolding.last {
            s.foreignRatio = last.ratio
            let ago = foreignHolding.dropLast(20).last ?? foreignHolding.first!
            s.foreignRatioChange20 = last.ratio - ago.ratio
        }
        let sortedMajor = majorHistory.sorted { $0.date < $1.date }
        s.latestMajor = sortedMajor.last
        if sortedMajor.count >= 2, let first = sortedMajor.first, let last = sortedMajor.last {
            s.majorTrend1000 = last.over1000 - first.over1000
        }
        return s
    }

    /// 籌碼面計分項目
    static func scoreItems(_ s: ChipSummary, priceChange5: Double) -> [ScoreItem] {
        var items: [ScoreItem] = []
        if s.foreign5 > 0 { items.append(.init(points: 1, text: "外資近 5 日買超 \(Fmt.lots(s.foreign5))")) }
        if s.foreign5 < 0 { items.append(.init(points: -1, text: "外資近 5 日賣超 \(Fmt.lots(-s.foreign5))")) }
        if s.trustStreak >= 3 { items.append(.init(points: 1, text: "投信連買 \(s.trustStreak) 天")) }
        if s.trustStreak <= -3 { items.append(.init(points: -1, text: "投信連賣 \(-s.trustStreak) 天")) }
        if priceChange5 < 0 && s.marginChange5 > 0 {
            items.append(.init(points: -1, text: "股價跌但融資增加 \(Fmt.lots(s.marginChange5))（散戶接刀）"))
        }
        if priceChange5 > 0 && s.marginChange5 < 0 {
            items.append(.init(points: 1, text: "股價漲但融資減少 \(Fmt.lots(-s.marginChange5))（籌碼集中）"))
        }
        if let c = s.foreignRatioChange20, c >= 0.5 {
            items.append(.init(points: 1, text: String(format: "外資持股 20 日增加 %.2f 個百分點", c)))
        }
        if let c = s.foreignRatioChange20, c <= -0.5 {
            items.append(.init(points: -1, text: String(format: "外資持股 20 日減少 %.2f 個百分點", -c)))
        }
        if let m = s.majorTrend1000, m >= 0.3 {
            items.append(.init(points: 1, text: String(format: "千張大戶持股增加 %.2f 個百分點", m)))
        }
        if let m = s.majorTrend1000, m <= -0.3 {
            items.append(.init(points: -1, text: String(format: "千張大戶持股減少 %.2f 個百分點", -m)))
        }
        return items
    }
}
