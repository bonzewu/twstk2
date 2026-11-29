import Foundation

// MARK: - 基本行情資料

/// 單日 K 棒（日 K）
struct Candle: Codable, Equatable, Identifiable {
    var id: String { date }
    /// 日期字串，格式 yyyy-MM-dd
    let date: String
    let open: Double
    let high: Double
    let low: Double
    let close: Double
    /// 成交量（張）
    let volume: Double
}

/// 股票基本資料
struct StockInfo: Codable, Equatable, Hashable, Identifiable {
    var id: String { code }
    let code: String
    let name: String
    /// 產業別，例如「半導體業」
    let industry: String
    /// 市場別：上市（twse）或上櫃（tpex）
    let market: Market

    enum Market: String, Codable {
        case twse, tpex
        var displayName: String { self == .twse ? "上市" : "上櫃" }
    }
}

/// 即時（或最近一次）報價
struct Quote: Codable, Equatable {
    let code: String
    let price: Double
    let previousClose: Double
    /// 今日累計成交量（張）
    let volume: Double
    let time: Date

    var change: Double { price - previousClose }
    var changePercent: Double { previousClose == 0 ? 0 : change / previousClose * 100 }
}

// MARK: - 情報（新聞）

/// 情報的查證標籤
enum VerifyTag: String, Codable, CaseIterable {
    case official = "官方"
    case multiSource = "多方報導"
    case unverified = "未證實"
    case rumor = "傳聞"

    /// 傳聞與未證實在計分時減半
    var scoreWeight: Double {
        switch self {
        case .official, .multiSource: return 1.0
        case .unverified, .rumor: return 0.5
        }
    }
}

enum Sentiment: String, Codable {
    case bullish = "利多"
    case bearish = "利空"
    case neutral = "中性"

    var sign: Double {
        switch self {
        case .bullish: return 1
        case .bearish: return -1
        case .neutral: return 0
        }
    }
}

enum Importance: String, Codable, Comparable {
    case low = "低", medium = "中", high = "高"

    private var rank: Int { self == .low ? 0 : (self == .medium ? 1 : 2) }
    static func < (lhs: Importance, rhs: Importance) -> Bool { lhs.rank < rhs.rank }
}

/// 單則新聞
struct NewsItem: Codable, Equatable, Identifiable, Hashable {
    let id: String
    let stockCode: String
    let title: String
    let source: String
    let link: String
    let date: Date
    var importance: Importance = .low
    var sentiment: Sentiment = .neutral
    var tag: VerifyTag = .unverified
    /// 同一事件的其他報導數量
    var duplicateCount: Int = 0
    /// 事件鍵：同一事件只算一次分數
    var eventKey: String = ""
    /// AI 是否已分析過
    var aiAnalyzed: Bool = false
    /// AI 一句話摘要
    var summary: String?
    /// 單則深入分析結果
    var deepAnalysis: String?
}

// MARK: - 籌碼

/// 三大法人單日買賣超（張）
struct InstitutionalDay: Codable, Equatable {
    let date: String
    let foreign: Double
    let trust: Double
    let dealer: Double
}

/// 融資融券單日資料（張）
struct MarginDay: Codable, Equatable {
    let date: String
    let marginBalance: Double
    let shortBalance: Double
}

/// 外資持股比例
struct ForeignHoldingDay: Codable, Equatable {
    let date: String
    let ratio: Double
}

/// 集保大戶持股快照（每週）
struct MajorHolderSnapshot: Codable, Equatable {
    let date: String
    /// 400 張以上持股比例 %
    let over400: Double
    /// 1000 張以上持股比例 %
    let over1000: Double
}

// MARK: - 財報

/// 單季財報
struct QuarterReport: Codable, Equatable, Identifiable {
    var id: String { quarter }
    /// 例如 2026Q3
    let quarter: String
    let revenue: Double
    let grossProfit: Double
    let operatingIncome: Double
    let netIncome: Double
    let eps: Double

    var grossMargin: Double { revenue == 0 ? 0 : grossProfit / revenue * 100 }
    var operatingMargin: Double { revenue == 0 ? 0 : operatingIncome / revenue * 100 }
    var netMargin: Double { revenue == 0 ? 0 : netIncome / revenue * 100 }
    /// 短標籤，例如 26Q3
    var shortLabel: String { String(quarter.dropFirst(2)) }
}

/// 月營收
struct MonthRevenue: Codable, Equatable, Identifiable {
    var id: String { "\(year)/\(month)" }
    let year: Int
    let month: Int
    /// 營收（元）
    let revenue: Double
    /// 年增率 %
    let yoy: Double
}

/// 估值
struct Valuation: Codable, Equatable {
    var per: Double?
    var pbr: Double?
    var dividendYield: Double?
}

/// 財務體質
struct FinancialHealth: Codable, Equatable {
    var debtRatio: Double?
    var currentRatio: Double?
    var cash: Double?
    var freeCashFlow: Double?
    /// 股東權益（用於 ROE）
    var equity: Double?
}

/// 個股財報整包
struct FundamentalBundle: Codable, Equatable {
    var quarters: [QuarterReport] = []
    var monthRevenues: [MonthRevenue] = []
    var valuation = Valuation()
    var health = FinancialHealth()
    /// 年度 EPS（年 → EPS）
    var annualEPS: [Int: Double] = [:]
}

// MARK: - AI 評估

enum HoldingState: String, Codable, CaseIterable {
    case notHolding = "沒有持有"
    case holding = "已持有"
}

/// AI「適不適合買」評估結果
struct AIEvaluation: Codable, Equatable {
    var verdict: String
    var confidence: String
    var horizon: String
    var summary: String
    var buyLow: Double?
    var buyHigh: Double?
    var stopLoss: Double?
    var target: Double?
    var technical: String
    var news: String
    var reasons: [String]
    var risks: [String]
    var changeConditions: String
    var holding: HoldingState
    var evaluatedAt: Date
    var priceAtEvaluation: Double

    /// 報酬／風險比（以評估當下價格）
    var rewardRiskRatio: Double? {
        RiskReward.ratio(price: priceAtEvaluation, stopLoss: stopLoss, target: target)
    }
}

/// 報酬風險計算（純函式）
enum RiskReward {
    static func ratio(price: Double, stopLoss: Double?, target: Double?) -> Double? {
        guard let stop = stopLoss, let tgt = target, price > stop else { return nil }
        let risk = price - stop
        let reward = tgt - price
        return risk <= 0 ? nil : reward / risk
    }

    /// 低於 1.5 倍標示不划算
    static func isWorthIt(_ ratio: Double?) -> Bool {
        guard let r = ratio else { return false }
        return r >= 1.5
    }
}

/// AI 對話訊息
struct ChatMessage: Codable, Equatable, Identifiable {
    var id = UUID()
    let role: Role
    let text: String
    var date = Date()

    enum Role: String, Codable { case user, model }
}

// MARK: - 選股

enum ScreenPeriod: String, Codable, CaseIterable, Identifiable {
    case long = "長期", mid = "中期", short = "短期"
    var id: String { rawValue }
    var detail: String {
        switch self {
        case .long: return "長期（1 年以上）"
        case .mid: return "中期（數月）"
        case .short: return "短期（數週）"
        }
    }
}

enum SectorFilter: String, Codable, CaseIterable, Identifiable {
    case electronicsAll = "電子（全部）"
    case semiconductor = "半導體"
    case computer = "電腦週邊"
    case optoelectronic = "光電"
    case communication = "通信網路"
    case components = "電子零組件"
    case distribution = "電子通路／資訊服務"
    case finance = "金融保險"
    case biotech = "生技醫療"
    case shipping = "航運"
    case green = "綠能環保"
    case traditional = "傳產"
    case all = "全部產業"

    var id: String { rawValue }

    /// 對應 FinMind 產業別關鍵字
    var industryKeywords: [String] {
        switch self {
        case .electronicsAll: return ["半導體", "電腦及週邊", "光電", "通信網路", "電子零組件", "電子通路", "資訊服務", "其他電子"]
        case .semiconductor: return ["半導體"]
        case .computer: return ["電腦及週邊"]
        case .optoelectronic: return ["光電"]
        case .communication: return ["通信網路"]
        case .components: return ["電子零組件"]
        case .distribution: return ["電子通路", "資訊服務"]
        case .finance: return ["金融"]
        case .biotech: return ["生技", "醫療"]
        case .shipping: return ["航運"]
        case .green: return ["綠能", "環保", "油電燃氣"]
        case .traditional: return ["水泥", "食品", "塑膠", "紡織", "電機", "電器電纜", "化學", "玻璃", "造紙", "鋼鐵", "橡膠", "汽車", "建材", "營造", "觀光", "貿易", "百貨", "其他"]
        case .all: return []
        }
    }

    func matches(industry: String) -> Bool {
        if self == .all { return true }
        if self == .traditional {
            let electronicOrSpecial = SectorFilter.electronicsAll.industryKeywords + ["金融", "生技", "醫療", "航運", "綠能", "環保"]
            return !electronicOrSpecial.contains { industry.contains($0) }
        }
        return industryKeywords.contains { industry.contains($0) }
    }
}

/// AI 選股單檔結果
struct ScreenPick: Codable, Equatable, Identifiable {
    var id: String { code }
    let rank: Int
    let code: String
    let name: String
    let industry: String
    let position: String
    let reason: String
    let risk: String
    let watch: String
    let keyData: String
}

/// AI 選股整次結果
struct ScreenResult: Codable, Equatable {
    let sector: SectorFilter
    let period: ScreenPeriod
    let createdAt: Date
    let overview: String
    let picks: [ScreenPick]
}

// MARK: - 提醒

/// 個股價格提醒設定
struct PriceAlertConfig: Codable, Equatable {
    var takeProfit: Double?
    var stopLoss: Double?
    var useAIPrices: Bool = false
}

/// 自選股項目
struct WatchItem: Codable, Equatable, Identifiable {
    var id: String { code }
    let code: String
    var name: String
    var alert = PriceAlertConfig()
    var holding: HoldingState = .notHolding
}

/// 每日 AI 簡報
struct DailyBriefing: Codable, Equatable {
    let createdAt: Date
    let content: String
}
