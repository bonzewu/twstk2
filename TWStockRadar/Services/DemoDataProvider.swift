import Foundation

/// 示範資料：不需網路即可完整操作（也供 UI 測試使用）。數值為依代號產生的模擬資料，非真實行情。
final class DemoDataProvider: MarketDataProvider, @unchecked Sendable {

    static let stocks: [StockInfo] = [
        .init(code: "2330", name: "台積電", industry: "半導體業", market: .twse),
        .init(code: "2317", name: "鴻海", industry: "其他電子業", market: .twse),
        .init(code: "2454", name: "聯發科", industry: "半導體業", market: .twse),
        .init(code: "2404", name: "漢唐", industry: "其他電子業", market: .twse),
        .init(code: "6669", name: "緯穎", industry: "電腦及週邊設備業", market: .twse),
        .init(code: "2382", name: "廣達", industry: "電腦及週邊設備業", market: .twse),
        .init(code: "3008", name: "大立光", industry: "光電業", market: .twse),
        .init(code: "2412", name: "中華電", industry: "通信網路業", market: .twse),
        .init(code: "2308", name: "台達電", industry: "電子零組件業", market: .twse),
        .init(code: "2881", name: "富邦金", industry: "金融保險業", market: .twse),
        .init(code: "2603", name: "長榮", industry: "航運業", market: .twse),
        .init(code: "1101", name: "台泥", industry: "水泥工業", market: .twse),
        .init(code: "6488", name: "環球晶", industry: "半導體業", market: .tpex),
        .init(code: "4743", name: "合一", industry: "生技醫療業", market: .tpex),
        .init(code: "6806", name: "森崴能源", industry: "綠能環保", market: .twse),
    ]

    /// 線性同餘亂數，確保同一代號每次產生相同資料
    struct SeededRandom {
        var state: UInt64
        init(_ seed: String) {
            state = seed.utf8.reduce(1469598103934665603) { ($0 ^ UInt64($1)) &* 1099511628211 }
        }
        mutating func next() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 11) / Double(1 << 53)
        }
        mutating func range(_ lo: Double, _ hi: Double) -> Double { lo + (hi - lo) * next() }
    }

    static func basePrice(_ code: String) -> Double {
        switch code {
        case "2330": return 2180
        case "2317": return 219
        case "2454": return 3680
        case "2404": return 928
        case "6669": return 1670
        default:
            var r = SeededRandom(code)
            return (r.range(30, 900)).rounded()
        }
    }

    /// 交易日（略過週末）
    static func tradingDates(count: Int, endingAt end: Date = Date()) -> [String] {
        var dates: [String] = []
        var d = end
        let cal = Fmt.calendar
        while dates.count < count {
            let wd = cal.component(.weekday, from: d)
            if wd != 1 && wd != 7 { dates.append(Fmt.ymd.string(from: d)) }
            d = cal.date(byAdding: .day, value: -1, to: d)!
        }
        return dates.reversed()
    }

    func stockList() async throws -> [StockInfo] { Self.stocks }

    func candles(code: String, days: Int) async throws -> [Candle] { Self.makeCandles(code: code, count: 260) }

    static func makeCandles(code: String, count: Int) -> [Candle] {
        var r = SeededRandom(code + "k")
        let dates = tradingDates(count: count)
        let target = basePrice(code)
        // 先產生報酬序列再回推，使最後收盤接近基準價
        var closes: [Double] = [1]
        for _ in 1..<count {
            let drift = r.range(-0.024, 0.026)
            closes.append(closes.last! * (1 + drift))
        }
        let scale = target / closes.last!
        var result: [Candle] = []
        for i in 0..<count {
            let c = closes[i] * scale
            let o = (i == 0 ? c : result[i - 1].close) * (1 + r.range(-0.01, 0.01))
            let h = max(o, c) * (1 + r.range(0, 0.015))
            let l = min(o, c) * (1 - r.range(0, 0.015))
            let tick = c > 1000 ? 5.0 : (c > 500 ? 1 : (c > 100 ? 0.5 : 0.05))
            func rd(_ x: Double) -> Double { (x / tick).rounded() * tick }
            let vol = r.range(15000, 60000) * (abs(c - o) / c > 0.02 ? 2.2 : 1)
            result.append(Candle(date: dates[i], open: rd(o), high: rd(h), low: rd(l), close: rd(c), volume: vol.rounded()))
        }
        return result
    }

    func quotes(_ stocks: [StockInfo]) async throws -> [String: Quote] {
        var map: [String: Quote] = [:]
        for s in stocks {
            let k = Self.makeCandles(code: s.code, count: 260)
            guard let last = k.last else { continue }
            let prev = k[k.count - 2].close
            map[s.code] = Quote(code: s.code, price: last.close, previousClose: prev, volume: last.volume, time: Date())
        }
        return map
    }

    func institutional(code: String) async throws -> [InstitutionalDay] {
        var r = SeededRandom(code + "i")
        return Self.tradingDates(count: 30).map {
            InstitutionalDay(date: $0, foreign: r.range(-8000, 7000).rounded(), trust: r.range(-1500, 1800).rounded(),
                             dealer: r.range(-800, 800).rounded())
        }
    }

    func margin(code: String) async throws -> [MarginDay] {
        var r = SeededRandom(code + "m")
        var bal = r.range(5000, 40000)
        return Self.tradingDates(count: 30).map {
            bal *= 1 + r.range(-0.03, 0.032)
            return MarginDay(date: $0, marginBalance: bal.rounded(), shortBalance: (bal * r.range(0.02, 0.12)).rounded())
        }
    }

    func foreignHolding(code: String) async throws -> [ForeignHoldingDay] {
        var r = SeededRandom(code + "f")
        var ratio = r.range(20, 75)
        return Self.tradingDates(count: 30).map {
            ratio += r.range(-0.15, 0.15)
            return ForeignHoldingDay(date: $0, ratio: ratio)
        }
    }

    func majorHolders(codes: [String]) async throws -> [String: MajorHolderSnapshot] {
        Dictionary(uniqueKeysWithValues: codes.map { code in
            var r = SeededRandom(code + "h")
            let o1000 = r.range(40, 85)
            return (code, MajorHolderSnapshot(date: Fmt.ymd.string(from: Date()), over400: o1000 + r.range(2, 8), over1000: o1000))
        })
    }

    func fundamentals(code: String) async throws -> FundamentalBundle { Self.makeFundamentals(code: code) }

    // MARK: 示範財報（擬真且前後一致）

    /// 公司財務輪廓：股數、目標本益比、毛利率、費用率、季成長率、ROE、配息率
    struct FinancialProfile: Equatable {
        let shares: Double
        let per: Double
        let grossMargin: Double
        let opexRatio: Double
        let quarterlyGrowth: Double
        let roe: Double
        let payout: Double
        let debtRatio: Double
    }

    static func profile(_ code: String) -> FinancialProfile {
        switch code {
        // 知名個股採接近真實的輪廓（數值仍為模擬）
        case "2330": return .init(shares: 2.593e10, per: 22, grossMargin: 0.58, opexRatio: 0.10, quarterlyGrowth: 0.06, roe: 0.30, payout: 0.35, debtRatio: 32)
        case "2317": return .init(shares: 1.39e10, per: 14, grossMargin: 0.063, opexRatio: 0.032, quarterlyGrowth: 0.03, roe: 0.11, payout: 0.55, debtRatio: 58)
        case "2454": return .init(shares: 1.6e9, per: 20, grossMargin: 0.48, opexRatio: 0.30, quarterlyGrowth: 0.04, roe: 0.22, payout: 0.85, debtRatio: 35)
        default:
            var r = SeededRandom(code + "profile")
            let gm = r.range(0.12, 0.50)
            return .init(shares: r.range(2e8, 3e9), per: r.range(10, 28), grossMargin: gm,
                         opexRatio: r.range(0.04, gm * 0.6), quarterlyGrowth: r.range(-0.01, 0.05),
                         roe: r.range(0.08, 0.30), payout: r.range(0.4, 0.85), debtRatio: r.range(20, 65))
        }
    }

    /// 月營收季節性（2 月工作天少、年底旺季）
    static let seasonality: [Double] = [0.96, 0.84, 1.0, 0.98, 1.0, 1.02, 1.0, 1.02, 1.03, 1.05, 1.03, 1.07]

    /// 最近已公布財報的季別：Q1～Q3 季末後 45 天、Q4（年報）隔年 3/31
    static func latestReportedQuarter(now: Date) -> (year: Int, quarter: Int) {
        let cal = Fmt.calendar
        var y = cal.component(.year, from: now)
        var q = (cal.component(.month, from: now) - 1) / 3 + 1
        while true {
            (y, q) = q == 1 ? (y - 1, 4) : (y, q - 1)
            let endMonth = q * 3
            let quarterEnd = cal.date(from: DateComponents(year: y, month: endMonth + 1, day: 1))!
            let deadline = cal.date(byAdding: .day, value: q == 4 ? 90 : 45, to: quarterEnd)!
            if now >= deadline { return (y, q) }
        }
    }

    /// 最近已公布的月營收月份：每月 10 日前公布上月營收
    static func latestPublishedMonth(now: Date) -> (year: Int, month: Int) {
        let cal = Fmt.calendar
        let back = cal.component(.day, from: now) >= 10 ? 1 : 2
        let d = cal.date(byAdding: .month, value: -back, to: now)!
        return (cal.component(.year, from: d), cal.component(.month, from: d))
    }

    /// 由月營收序列計算最新月與累計年增率
    static func revenueGrowth(_ months: [MonthRevenue]) -> (latest: Double?, cumulative: Double?) {
        guard let last = months.last else { return (nil, nil) }
        let lookup = Dictionary(months.map { ("\($0.year)-\($0.month)", $0.revenue) }, uniquingKeysWith: { a, _ in a })
        let thisYear = (1...last.month).compactMap { lookup["\(last.year)-\($0)"] }
        let lastYear = (1...last.month).compactMap { lookup["\(last.year - 1)-\($0)"] }
        let cum: Double? = thisYear.count == last.month && lastYear.count == last.month
            ? (thisYear.reduce(0, +) / lastYear.reduce(0, +) - 1) * 100 : nil
        return (last.yoy, cum)
    }

    /// 產生示範財報：先產生月營收，再加總成季營收，確保月／季／年數字一致；
    /// 並以「近四季 EPS × 目標本益比 ≈ 股價」縮放，讓估值與股價對得上。
    static func makeFundamentals(code: String, now: Date = Date()) -> FundamentalBundle {
        var r = SeededRandom(code + "q")
        let p = profile(code)
        let price = basePrice(code)
        let (ry, rq) = latestReportedQuarter(now: now)
        let (my, mm) = latestPublishedMonth(now: now)
        let startYear = ry - 6

        // 1. 月營收（未縮放）
        var raw: [(y: Int, m: Int, v: Double)] = []
        var i = 0
        var y = startYear, m = 1
        while (y, m) <= (my, mm) {
            let trend = pow(1 + p.quarterlyGrowth, Double(i) / 3)
            raw.append((y, m, trend * seasonality[m - 1] * (1 + r.range(-0.06, 0.06))))
            i += 1
            (y, m) = m == 12 ? (y + 1, 1) : (y, m + 1)
        }
        let monthValue = Dictionary(raw.map { ("\($0.y)-\($0.m)", $0.v) }, uniquingKeysWith: { a, _ in a })

        // 2. 季財報（未縮放）：毛利率、營益率穩定，只有小幅波動
        struct RawQ { let y: Int; let q: Int; let rev: Double; let gross: Double; let op: Double; let net: Double }
        var rawQ: [RawQ] = []
        y = startYear
        var q = 1
        while (y, q) <= (ry, rq) {
            let rev = (1...3).map { monthValue["\(y)-\((q - 1) * 3 + $0)"] ?? 0 }.reduce(0, +)
            let gm = p.grossMargin + r.range(-0.015, 0.015)
            let om = max(gm - p.opexRatio + r.range(-0.01, 0.01), 0.005)
            let nm = om * 0.82 + r.range(-0.004, 0.006)   // 稅後並含少量業外
            rawQ.append(RawQ(y: y, q: q, rev: rev, gross: rev * gm, op: rev * om, net: rev * nm))
            (y, q) = q == 4 ? (y + 1, 1) : (y, q + 1)
        }

        // 3. 縮放：近四季淨利 = 股價 ÷ 目標本益比 × 股數
        let trailingRawNet = rawQ.suffix(4).map(\.net).reduce(0, +)
        let scale = price / p.per * p.shares / max(trailingRawNet, 1e-9)
        func eps(_ net: Double) -> Double { (net * scale / p.shares * 100).rounded() / 100 }

        var b = FundamentalBundle()
        let allQuarters = rawQ.map {
            QuarterReport(quarter: "\($0.y)Q\($0.q)", revenue: $0.rev * scale, grossProfit: $0.gross * scale,
                          operatingIncome: $0.op * scale, netIncome: $0.net * scale, eps: eps($0.net))
        }
        b.quarters = Array(allQuarters.suffix(8))
        for year in Set(rawQ.map(\.y)) {
            let qs = allQuarters.filter { $0.quarter.hasPrefix("\(year)Q") }
            if qs.count == 4 { b.annualEPS[year] = (qs.map(\.eps).reduce(0, +) * 100).rounded() / 100 }
        }

        // 4. 月營收（縮放＋年增率）
        let months = raw.map { e -> MonthRevenue in
            let prev = monthValue["\(e.y - 1)-\(e.m)"]
            return MonthRevenue(year: e.y, month: e.m, revenue: e.v * scale,
                                yoy: prev.map { (e.v / $0 - 1) * 100 } ?? 0)
        }
        b.monthRevenues = Array(months.suffix(24))   // 兩年，足以計算累計年增率

        // 5. 估值與財務體質
        let trailing4 = allQuarters.suffix(4)
        let trailingEPS = trailing4.map(\.eps).reduce(0, +)
        let trailingNet = trailing4.map(\.netIncome).reduce(0, +)
        let trailingRev = trailing4.map(\.revenue).reduce(0, +)
        let equity = trailingNet / p.roe
        let lastYearEPS = b.annualEPS[b.annualEPS.keys.max() ?? 0] ?? trailingEPS
        b.valuation = Valuation(per: trailingEPS > 0 ? price / trailingEPS : nil,
                                pbr: price * p.shares / equity,
                                dividendYield: max(lastYearEPS, 0) * p.payout / price * 100)
        b.health = FinancialHealth(debtRatio: p.debtRatio, currentRatio: r.range(120, 280),
                                   cash: trailingRev * r.range(0.15, 0.6),
                                   freeCashFlow: trailingNet * r.range(0.6, 1.3), equity: equity)
        return b
    }

    static let sampleHeadlines: [(String, String)] = [
        ("%@ 第三季獲利創新高，法人上調目標價", "經濟日報"),
        ("外資連續賣超 %@，籌碼面轉弱", "工商時報"),
        ("傳出 %@ 擴大海外擴產計畫，供應鏈受惠", "鉅亨網"),
        ("%@ 公告 10 月營收年增 35%%", "公開資訊觀測站"),
        ("美國出口管制升級，%@ 短線承壓", "自由財經"),
        ("%@ 法說會：明年資本支出維持高檔", "中央社"),
        ("%@ 第三季獲利創新高 法人看好後市", "Yahoo股市"),
    ]

    func news(stock: StockInfo, days: Int) async throws -> [NewsItem] {
        var r = SeededRandom(stock.code + "n")
        return Self.sampleHeadlines.enumerated().map { i, h in
            let title = String(format: h.0, stock.name)
            return NewsItem(id: "demo-\(stock.code)-\(i)", stockCode: stock.code, title: title, source: h.1,
                            link: "", date: Date().addingTimeInterval(-r.range(600, Double(days) * 86400 * 0.8)))
        }
    }

    func generalNews() async throws -> [NewsItem] {
        [NewsItem(id: "demo-g1", stockCode: "", title: "美國 Q3 GDP 上修，市場升息預期再起", source: "中央社", link: "", date: Date().addingTimeInterval(-3600)),
         NewsItem(id: "demo-g2", stockCode: "", title: "多家上市櫃公司公告實施庫藏股", source: "公開資訊觀測站", link: "", date: Date().addingTimeInterval(-7200))]
    }

    func marketSnapshot() async throws -> [MarketRow] {
        Self.stocks.map { s in
            var r = SeededRandom(s.code + "s")
            let close = Self.basePrice(s.code)
            var row = MarketRow(code: s.code, name: s.name, industry: s.industry, market: s.market)
            row.close = close
            row.changePercent = r.range(-4, 5)
            row.tradeValue = r.range(5e7, 3e10)
            row.volume = row.tradeValue / close / 1000
            // 估值與營收成長取自示範財報，和個股頁數字一致
            let f = Self.makeFundamentals(code: s.code)
            let growth = Self.revenueGrowth(f.monthRevenues)
            row.per = f.valuation.per
            row.pbr = f.valuation.pbr
            row.dividendYield = f.valuation.dividendYield
            row.revenueYoY = growth.latest
            row.cumRevenueYoY = growth.cumulative
            return row
        }
    }

    func quota() async throws -> (used: Int, limit: Int) { (42, 600) }
}
