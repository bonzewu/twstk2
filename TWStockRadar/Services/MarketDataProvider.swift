import Foundation

/// 市場資料來源抽象：正式（FinMind／證交所／櫃買／集保）與示範資料可互換
protocol MarketDataProvider: Sendable {
    func stockList() async throws -> [StockInfo]
    func candles(code: String, days: Int) async throws -> [Candle]
    func quotes(_ stocks: [StockInfo]) async throws -> [String: Quote]
    func institutional(code: String) async throws -> [InstitutionalDay]
    func margin(code: String) async throws -> [MarginDay]
    func foreignHolding(code: String) async throws -> [ForeignHoldingDay]
    func majorHolders(codes: [String]) async throws -> [String: MajorHolderSnapshot]
    func fundamentals(code: String) async throws -> FundamentalBundle
    func news(stock: StockInfo, days: Int) async throws -> [NewsItem]
    func generalNews() async throws -> [NewsItem]
    func marketSnapshot() async throws -> [MarketRow]
    /// FinMind 已用／上限
    func quota() async throws -> (used: Int, limit: Int)
}

/// 個股頁需要的全部資料
struct StockDetailData {
    var info: StockInfo
    var candles: [Candle] = []
    var quote: Quote?
    var chip: ChipSummary?
    var fundamentals: FundamentalBundle?
    var news: [NewsItem] = []
    var errors: [String] = []
}
