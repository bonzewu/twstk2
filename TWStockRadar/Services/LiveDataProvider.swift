import Foundation

/// 正式資料來源
/// - FinMind 開放資料（證交所／櫃買中心）：K 線、法人、融資券、外資持股、財報、月營收、新聞
/// - 證交所 MIS：盤中即時報價
/// - 證交所／櫃買 OpenAPI：全市場快照（AI 選股）
/// - 集保結算所開放資料：股權分散（大戶持股）
/// - Google 新聞 RSS：多方報導比對
final class LiveDataProvider: MarketDataProvider, @unchecked Sendable {
    private let tokenProvider: @Sendable () -> String?
    private let cache: DailyCache
    private let quotaGuard = QuotaGuard()

    init(cache: DailyCache = .shared, token: @escaping @Sendable () -> String?) {
        self.cache = cache
        self.tokenProvider = token
    }

    // MARK: FinMind 基礎

    private func finmind(_ dataset: String, id: String? = nil, start: Date, end: Date? = nil,
                         cacheable: Bool = true) async throws -> [[String: Any]] {
        if let until = await quotaGuard.blockedUntil, until > Date() { throw AppError.finMindBlocked(until: until) }
        var comps = URLComponents(string: "https://api.finmindtrade.com/api/v4/data")!
        var items = [URLQueryItem(name: "dataset", value: dataset),
                     URLQueryItem(name: "start_date", value: Fmt.ymd.string(from: start))]
        if let id { items.append(URLQueryItem(name: "data_id", value: id)) }
        if let end { items.append(URLQueryItem(name: "end_date", value: Fmt.ymd.string(from: end))) }
        let cacheKey = "fm_\(dataset)_\(id ?? "all")_\(Fmt.ymd.string(from: start))"
        if cacheable, let data = await cache.get(cacheKey), let rows = try? Self.rows(data) { return rows }
        if let token = tokenProvider(), !token.isEmpty { items.append(URLQueryItem(name: "token", value: token)) }
        comps.queryItems = items
        let data: Data
        do {
            data = try await HTTP.get(comps.url!)
        } catch AppError.http(let code, _) where code == 402 || code == 429 {
            await quotaGuard.block()
            throw AppError.finMindQuota
        }
        let rows = try Self.rows(data)
        if cacheable { await cache.set(cacheKey, data: data) }
        return rows
    }

    private static func rows(_ data: Data) throws -> [[String: Any]] {
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AppError.parse("FinMind 回傳格式不正確")
        }
        if let status = obj["status"] as? Int, status == 402 { throw AppError.finMindQuota }
        if let status = obj["status"] as? Int, status != 200 {
            throw AppError.http(status, obj["msg"] as? String ?? "")
        }
        return obj["data"] as? [[String: Any]] ?? []
    }

    private func daysAgo(_ n: Int) -> Date { Date().addingTimeInterval(-Double(n) * 86400) }

    // MARK: 協定實作

    func stockList() async throws -> [StockInfo] {
        let rows = try await finmind("TaiwanStockInfo", start: daysAgo(3650))
        var seen = Set<String>()
        return rows.compactMap { r -> StockInfo? in
            guard let code = r.string("stock_id"), let name = r.string("stock_name"),
                  !seen.contains(code) else { return nil }
            seen.insert(code)
            let market: StockInfo.Market = (r.string("type") ?? "twse") == "tpex" ? .tpex : .twse
            return StockInfo(code: code, name: name, industry: r.string("industry_category") ?? "", market: market)
        }
    }

    func candles(code: String, days: Int) async throws -> [Candle] {
        let rows = try await finmind("TaiwanStockPrice", id: code, start: daysAgo(days))
        return rows.compactMap { r in
            guard let date = r.string("date"), let o = r.double("open"), let h = r.double("max"),
                  let l = r.double("min"), let c = r.double("close"), c > 0 else { return nil }
            return Candle(date: date, open: o, high: h, low: l, close: c,
                          volume: (r.double("Trading_Volume") ?? 0) / 1000)
        }
    }

    /// 盤中即時報價（證交所 MIS，上市 tse／上櫃 otc）
    func quotes(_ stocks: [StockInfo]) async throws -> [String: Quote] {
        guard !stocks.isEmpty else { return [:] }
        let ch = stocks.map { "\($0.market == .tpex ? "otc" : "tse")_\($0.code).tw" }.joined(separator: "|")
        var comps = URLComponents(string: "https://mis.twse.com.tw/stock/api/getStockInfo.jsp")!
        comps.queryItems = [URLQueryItem(name: "ex_ch", value: ch), URLQueryItem(name: "json", value: "1"),
                            URLQueryItem(name: "delay", value: "0")]
        let data = try await HTTP.get(comps.url!, headers: ["Referer": "https://mis.twse.com.tw/stock/index.jsp"])
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let arr = obj["msgArray"] as? [[String: Any]] else { throw AppError.parse("即時報價格式不正確") }
        var result: [String: Quote] = [:]
        for r in arr {
            guard let code = r.string("c"), let prev = r.double("y") else { continue }
            // 尚未成交時 z 為 "-"，改用最佳買價
            var price = r.double("z")
            if price == nil, let bids = r.string("b")?.split(separator: "_").first { price = Double(bids) }
            guard let p = price ?? Optional(prev) else { continue }
            let ts = (r.double("tlong") ?? Date().timeIntervalSince1970 * 1000) / 1000
            result[code] = Quote(code: code, price: p, previousClose: prev, volume: r.double("v") ?? 0,
                                 time: Date(timeIntervalSince1970: ts))
        }
        return result
    }

    func institutional(code: String) async throws -> [InstitutionalDay] {
        let rows = try await finmind("TaiwanStockInstitutionalInvestorsBuySell", id: code, start: daysAgo(45))
        var byDate: [String: (Double, Double, Double)] = [:]
        for r in rows {
            guard let date = r.string("date"), let name = r.string("name") else { continue }
            let net = ((r.double("buy") ?? 0) - (r.double("sell") ?? 0)) / 1000
            var cur = byDate[date] ?? (0, 0, 0)
            if name.hasPrefix("Foreign") { cur.0 += net } else if name == "Investment_Trust" { cur.1 += net } else if name.hasPrefix("Dealer") { cur.2 += net }
            byDate[date] = cur
        }
        return byDate.keys.sorted().map { d in
            let v = byDate[d]!
            return InstitutionalDay(date: d, foreign: v.0, trust: v.1, dealer: v.2)
        }
    }

    func margin(code: String) async throws -> [MarginDay] {
        let rows = try await finmind("TaiwanStockMarginPurchaseShortSale", id: code, start: daysAgo(45))
        return rows.compactMap { r in
            guard let d = r.string("date") else { return nil }
            return MarginDay(date: d, marginBalance: r.double("MarginPurchaseTodayBalance") ?? 0,
                             shortBalance: r.double("ShortSaleTodayBalance") ?? 0)
        }.sorted { $0.date < $1.date }
    }

    func foreignHolding(code: String) async throws -> [ForeignHoldingDay] {
        let rows = try await finmind("TaiwanStockShareholding", id: code, start: daysAgo(45))
        return rows.compactMap { r in
            guard let d = r.string("date"), let ratio = r.double("ForeignInvestmentSharesRatio") else { return nil }
            return ForeignHoldingDay(date: d, ratio: ratio)
        }.sorted { $0.date < $1.date }
    }

    /// 集保股權分散表（每週更新，全市場 CSV）：級距 12～15 為 400 張以上，15 為 1000 張以上
    func majorHolders(codes: [String]) async throws -> [String: MajorHolderSnapshot] {
        let key = "tdcc_1-5"
        let data: Data
        if let cached = await cache.get(key) { data = cached } else {
            data = try await HTTP.get(URL(string: "https://opendata.tdcc.com.tw/getOD.ashx?id=1-5")!)
            await cache.set(key, data: data)
        }
        guard let text = String(data: data, encoding: .utf8) else { throw AppError.parse("集保資料編碼錯誤") }
        return Self.parseTDCC(text, codes: Set(codes))
    }

    static func parseTDCC(_ csv: String, codes: Set<String>) -> [String: MajorHolderSnapshot] {
        var acc: [String: (date: String, o400: Double, o1000: Double)] = [:]
        for line in csv.split(whereSeparator: \.isNewline).dropFirst() {
            let cols = line.split(separator: ",").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\" ")) }
            guard cols.count >= 6, codes.contains(cols[1]), let level = Int(cols[2]),
                  let pct = Double(cols[5]) else { continue }
            var cur = acc[cols[1]] ?? (cols[0], 0, 0)
            if (12...15).contains(level) { cur.o400 += pct }
            if level == 15 { cur.o1000 += pct }
            acc[cols[1]] = cur
        }
        return acc.mapValues { MajorHolderSnapshot(date: $0.date, over400: $0.o400, over1000: $0.o1000) }
    }

    func fundamentals(code: String) async throws -> FundamentalBundle {
        var bundle = FundamentalBundle()
        // 損益表：近 3 年（含年度 EPS）
        let income = try await finmind("TaiwanStockFinancialStatements", id: code, start: daysAgo(365 * 6))
        bundle.quarters = Self.parseQuarters(income)
        bundle.annualEPS = Self.annualEPS(bundle.quarters)
        bundle.quarters = Array(bundle.quarters.suffix(8))

        let rev = try await finmind("TaiwanStockMonthRevenue", id: code, start: daysAgo(500))
        bundle.monthRevenues = Self.parseMonthRevenue(rev)

        let per = try await finmind("TaiwanStockPER", id: code, start: daysAgo(10))
        if let last = per.last {
            bundle.valuation = Valuation(per: last.double("PER"), pbr: last.double("PBR"),
                                         dividendYield: last.double("dividend_yield"))
        }
        // 資產負債表與現金流（失敗不影響其他部分）
        if let bs = try? await finmind("TaiwanStockBalanceSheet", id: code, start: daysAgo(200)) {
            bundle.health = Self.parseHealth(balance: bs, cashflow: (try? await finmind("TaiwanStockCashFlowsStatement", id: code, start: daysAgo(400))) ?? [])
        }
        return bundle
    }

    static func quarterLabel(_ date: String) -> String? {
        // 財報日期為季末，例如 2026-09-30 → 2026Q3
        let p = date.split(separator: "-")
        guard p.count >= 2, let y = Int(p[0]), let m = Int(p[1]) else { return nil }
        return "\(y)Q\((m - 1) / 3 + 1)"
    }

    static func parseQuarters(_ rows: [[String: Any]]) -> [QuarterReport] {
        var map: [String: [String: Double]] = [:]
        for r in rows {
            guard let d = r.string("date"), let q = quarterLabel(d), let t = r.string("type"),
                  let v = r.double("value") else { continue }
            map[q, default: [:]][t] = v
        }
        return map.keys.sorted().compactMap { q in
            let v = map[q]!
            guard let eps = v["EPS"] else { return nil }
            let net = v["EquityAttributableToOwnersOfParent"] ?? v["IncomeAfterTaxes"] ?? v["NetIncome"] ?? 0
            return QuarterReport(quarter: q, revenue: v["Revenue"] ?? 0, grossProfit: v["GrossProfit"] ?? 0,
                                 operatingIncome: v["OperatingIncome"] ?? 0, netIncome: net, eps: eps)
        }
    }

    static func annualEPS(_ quarters: [QuarterReport]) -> [Int: Double] {
        var result: [Int: (Double, Int)] = [:]
        for q in quarters {
            guard let p = EarningsForecast.parseQuarter(q.quarter) else { continue }
            let cur = result[p.year] ?? (0, 0)
            result[p.year] = (cur.0 + q.eps, cur.1 + 1)
        }
        // 只保留四季齊全的年度
        return result.filter { $0.value.1 == 4 }.mapValues(\.0)
    }

    static func parseMonthRevenue(_ rows: [[String: Any]]) -> [MonthRevenue] {
        let raw: [(Int, Int, Double)] = rows.compactMap { r in
            guard let y = r.double("revenue_year"), let m = r.double("revenue_month"),
                  let v = r.double("revenue") else { return nil }
            return (Int(y), Int(m), v)
        }
        let lookup = Dictionary(raw.map { ("\($0.0)-\($0.1)", $0.2) }, uniquingKeysWith: { a, _ in a })
        return raw.sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map { y, m, v in
            let prev = lookup["\(y - 1)-\(m)"]
            let yoy = prev.map { $0 == 0 ? 0 : (v - $0) / $0 * 100 } ?? 0
            return MonthRevenue(year: y, month: m, revenue: v, yoy: yoy)
        }
    }

    static func parseHealth(balance: [[String: Any]], cashflow: [[String: Any]]) -> FinancialHealth {
        let latestDate = balance.compactMap { $0.string("date") }.max()
        var b: [String: Double] = [:]
        for r in balance where r.string("date") == latestDate {
            if let t = r.string("type"), let v = r.double("value") { b[t] = v }
        }
        var h = FinancialHealth()
        if let liab = b["Liabilities"], let assets = b["TotalAssets"], assets > 0 { h.debtRatio = liab / assets * 100 }
        if let ca = b["CurrentAssets"], let cl = b["CurrentLiabilities"], cl > 0 { h.currentRatio = ca / cl * 100 }
        h.cash = b["CashAndCashEquivalents"]
        h.equity = b["EquityAttributableToOwnersOfParent"] ?? b["Equity"]
        // 自由現金流 = 營業現金流 + 取得不動產廠房設備（負值）
        let cfDate = cashflow.compactMap { $0.string("date") }.max()
        var c: [String: Double] = [:]
        for r in cashflow where r.string("date") == cfDate {
            if let t = r.string("type"), let v = r.double("value") { c[t] = v }
        }
        if let op = c["CashFlowsFromOperatingActivities"] ?? c["NetCashInflowFromOperatingActivities"] {
            let capex = c["PropertyAndPlantAndEquipment"] ?? c["AcquisitionOfPropertyPlantAndEquipment"] ?? 0
            h.freeCashFlow = op + (capex > 0 ? -capex : capex)
        }
        return h
    }

    // MARK: 新聞

    func news(stock: StockInfo, days: Int) async throws -> [NewsItem] {
        // FinMind 新聞資料量大，一次只回傳一天（不可帶 end_date），故只抓今天與昨天；更早的由 Google 新聞補足
        async let fmToday = try? finmind("TaiwanStockNews", id: stock.code, start: Date(), cacheable: false)
        async let fmYesterday = try? finmind("TaiwanStockNews", id: stock.code, start: daysAgo(1))
        async let gn = try? googleNews(query: "\(stock.name) \(stock.code)", code: stock.code)
        var items: [NewsItem] = []
        let fmRows = ((await fmToday) ?? []) + ((await fmYesterday) ?? [])
        for r in fmRows {
            guard let title = r.string("title"), let ds = r.string("date") else { continue }
            let link = r.string("link") ?? ""
            let date = Self.parseFMDate(ds) ?? Date()
            items.append(NewsItem(id: Self.newsID(link: link, title: title), stockCode: stock.code, title: title,
                                  source: r.string("source") ?? "FinMind", link: link, date: date))
        }
        items.append(contentsOf: (await gn) ?? [])
        let cutoff = daysAgo(days)
        return Dictionary(grouping: items.filter { $0.date >= cutoff }, by: \.id).compactMap { $0.value.first }
    }

    func generalNews() async throws -> [NewsItem] {
        try await googleNews(query: "台股 OR 證交所 OR 外資 OR 半導體", code: "")
    }

    static func parseFMDate(_ s: String) -> Date? {
        let f = Fmt.dateFormatter("yyyy-MM-dd HH:mm:ss")
        return f.date(from: s) ?? Fmt.ymd.date(from: String(s.prefix(10)))
    }

    static func newsID(link: String, title: String) -> String {
        let base = link.isEmpty ? title : link
        var hash: UInt64 = 1469598103934665603
        for b in base.utf8 { hash = (hash ^ UInt64(b)) &* 1099511628211 }
        return String(hash, radix: 36)
    }

    func googleNews(query: String, code: String) async throws -> [NewsItem] {
        var comps = URLComponents(string: "https://news.google.com/rss/search")!
        comps.queryItems = [URLQueryItem(name: "q", value: query + " when:7d"), URLQueryItem(name: "hl", value: "zh-TW"),
                            URLQueryItem(name: "gl", value: "TW"), URLQueryItem(name: "ceid", value: "TW:zh-Hant")]
        let data = try await HTTP.get(comps.url!)
        return RSSParser.parse(data).map { e in
            NewsItem(id: Self.newsID(link: e.link, title: e.title), stockCode: code, title: e.title,
                     source: e.source, link: e.link, date: e.date)
        }
    }

    // MARK: 全市場快照（AI 選股第一階段）

    func marketSnapshot() async throws -> [MarketRow] {
        let infoList = (try? await stockList()) ?? []
        let industry = Dictionary(infoList.map { ($0.code, $0.industry) }, uniquingKeysWith: { a, _ in a })

        async let twseDay = openData("https://openapi.twse.com.tw/v1/exchangeReport/STOCK_DAY_ALL")
        async let twsePE = openData("https://openapi.twse.com.tw/v1/exchangeReport/BWIBBU_ALL")
        async let twseRev = openData("https://openapi.twse.com.tw/v1/opendata/t187ap05_L")
        async let tpexDay = openData("https://www.tpex.org.tw/openapi/v1/tpex_mainboard_daily_close_quotes")
        async let tpexPE = openData("https://www.tpex.org.tw/openapi/v1/tpex_mainboard_peratio_analysis")
        async let tpexRev = openData("https://www.tpex.org.tw/openapi/v1/mopsfin_t187ap05_O")

        var rows: [String: MarketRow] = [:]
        for r in (try? await twseDay) ?? [] {
            guard let code = r.string("Code"), let name = r.string("Name") else { continue }
            var row = MarketRow(code: code, name: name, market: .twse)
            row.close = r.double("ClosingPrice") ?? 0
            let change = r.double("Change") ?? 0
            row.changePercent = row.close - change > 0 ? change / (row.close - change) * 100 : 0
            row.tradeValue = r.double("TradeValue") ?? 0
            row.volume = (r.double("TradeVolume") ?? 0) / 1000
            rows[code] = row
        }
        for r in (try? await tpexDay) ?? [] {
            guard let code = r.string("SecuritiesCompanyCode"), let name = r.string("CompanyName") else { continue }
            var row = MarketRow(code: code, name: name, market: .tpex)
            row.close = r.double("Close") ?? 0
            let change = r.double("Change") ?? 0
            row.changePercent = row.close - change > 0 ? change / (row.close - change) * 100 : 0
            row.tradeValue = r.double("TransactionAmount", "TradingAmount") ?? 0
            row.volume = (r.double("TradingShares", "TradeVolume") ?? 0) / 1000
            rows[code] = row
        }
        for r in ((try? await twsePE) ?? []) + ((try? await tpexPE) ?? []) {
            guard let code = r.string("Code", "SecuritiesCompanyCode"), var row = rows[code] else { continue }
            row.per = r.double("PEratio", "PriceEarningRatio")
            row.pbr = r.double("PBratio", "PriceBookRatio")
            row.dividendYield = r.double("DividendYield", "YieldRatio")
            rows[code] = row
        }
        for r in ((try? await twseRev) ?? []) + ((try? await tpexRev) ?? []) {
            guard let code = r.string("公司代號"), var row = rows[code] else { continue }
            row.revenueYoY = r.double("營業收入-去年同月增減(%)")
            row.cumRevenueYoY = r.double("累計營業收入-前期比較增減(%)")
            if row.industry.isEmpty { row.industry = r.string("產業別") ?? "" }
            rows[code] = row
        }
        for (code, var row) in rows {
            if let ind = industry[code], !ind.isEmpty { row.industry = ind }
            rows[code] = row
        }
        guard !rows.isEmpty else { throw AppError.noData("無法取得全市場資料") }
        return Array(rows.values)
    }

    private func openData(_ url: String) async throws -> [[String: Any]] {
        let key = "od_" + url
        let data: Data
        if let cached = await cache.get(key) { data = cached } else {
            data = try await HTTP.get(URL(string: url)!)
            await cache.set(key, data: data)
        }
        return (try JSONSerialization.jsonObject(with: data) as? [[String: Any]]) ?? []
    }

    // MARK: 額度

    func quota() async throws -> (used: Int, limit: Int) {
        guard let token = tokenProvider(), !token.isEmpty else { throw AppError.noData("尚未設定 FinMind token") }
        var comps = URLComponents(string: "https://api.web.finmindtrade.com/v2/user_info")!
        comps.queryItems = [URLQueryItem(name: "token", value: token)]
        let data = try await HTTP.get(comps.url!)
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AppError.parse("額度資訊格式不正確")
        }
        return (Int(obj.double("user_count") ?? 0), Int(obj.double("api_request_limit") ?? 0))
    }
}

/// 額度用完時暫停 1 小時
actor QuotaGuard {
    private(set) var blockedUntil: Date?
    func block() { blockedUntil = Date().addingTimeInterval(3600) }
}

/// 極簡 RSS 解析（Google 新聞）
final class RSSParser: NSObject, XMLParserDelegate {
    struct Entry { var title = ""; var link = ""; var source = ""; var date = Date() }
    private var entries: [Entry] = []
    private var current: Entry?
    private var text = ""

    static func parse(_ data: Data) -> [Entry] {
        let p = RSSParser()
        let parser = XMLParser(data: data)
        parser.delegate = p
        parser.parse()
        return p.entries
    }

    private static let rfc822: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return f
    }()

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        if name == "item" { current = Entry() }
        text = ""
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        guard current != nil else { return }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch name {
        case "title": current?.title = t
        case "link": current?.link = t
        case "source": current?.source = t
        case "pubDate": current?.date = Self.rfc822.date(from: t) ?? Date()
        case "item":
            if var e = current {
                // Google 新聞標題尾端帶「 - 來源」，去除
                if !e.source.isEmpty, e.title.hasSuffix(" - " + e.source) {
                    e.title = String(e.title.dropLast(e.source.count + 3))
                }
                entries.append(e)
            }
            current = nil
        default: break
        }
    }
}
