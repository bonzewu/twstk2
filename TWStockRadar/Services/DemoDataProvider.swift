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

    func fundamentals(code: String) async throws -> FundamentalBundle {
        var r = SeededRandom(code + "q")
        var b = FundamentalBundle()
        let price = Self.basePrice(code)
        let labels = ["24Q4", "25Q1", "25Q2", "25Q3", "25Q4", "26Q1", "26Q2", "26Q3"]
        var eps = price / r.range(60, 120)
        let shares = r.range(1e9, 2.6e10)
        for l in labels {
            eps *= 1 + r.range(-0.05, 0.14)
            let net = eps * shares
            let margin = r.range(0.12, 0.5)
            let rev = net / margin
            b.quarters.append(QuarterReport(quarter: "20" + l, revenue: rev, grossProfit: rev * r.range(margin + 0.05, 0.62),
                                            operatingIncome: rev * (margin + 0.04), netIncome: net, eps: (eps * 100).rounded() / 100))
        }
        b.annualEPS = [2025: b.quarters[1...4].map(\.eps).reduce(0, +)]
        let qRev = b.quarters.last!.revenue / 3
        let now = Fmt.calendar.dateComponents([.year, .month], from: Date())
        var y = now.year!, m = now.month! - 1
        var months: [MonthRevenue] = []
        for _ in 0..<14 {
            if m == 0 { m = 12; y -= 1 }
            months.append(MonthRevenue(year: y, month: m, revenue: qRev * r.range(0.9, 1.25), yoy: r.range(-10, 65)))
            m -= 1
        }
        b.monthRevenues = months.reversed()
        let trailing = b.quarters.suffix(4).map(\.eps).reduce(0, +)
        b.valuation = Valuation(per: price / trailing, pbr: r.range(1.2, 8), dividendYield: r.range(0.8, 6))
        b.health = FinancialHealth(debtRatio: r.range(20, 75), currentRatio: r.range(110, 300),
                                   cash: shares * r.range(5, 60), freeCashFlow: shares * r.range(-2, 15),
                                   equity: b.quarters.suffix(4).map(\.netIncome).reduce(0, +) / r.range(0.12, 0.4))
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
            row.per = r.range(8, 35)
            row.pbr = r.range(0.9, 9)
            row.dividendYield = r.range(0.5, 7)
            row.revenueYoY = r.range(-20, 80)
            row.cumRevenueYoY = r.range(-15, 70)
            return row
        }
    }

    func quota() async throws -> (used: Int, limit: Int) { (42, 600) }
}
