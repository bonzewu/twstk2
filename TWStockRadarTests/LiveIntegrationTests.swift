import XCTest
@testable import TWStockRadar

/// 真實網路整合測試（預設略過）。執行方式：
/// TEST_RUNNER_RUN_LIVE_TESTS=1 xcodebuild test -scheme TWStockRadar -only-testing:TWStockRadarTests/LiveIntegrationTests
final class LiveIntegrationTests: XCTestCase {
    var provider: LiveDataProvider!

    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["RUN_LIVE_TESTS"] == "1", "未開啟真實網路測試")
        let cache = DailyCache(directory: FileManager.default.temporaryDirectory.appendingPathComponent("live-\(UUID().uuidString)"))
        provider = LiveDataProvider(cache: cache, token: { ProcessInfo.processInfo.environment["FINMIND_TOKEN"] })
    }

    func testCandles() async throws {
        let c = try await provider.candles(code: "2330", days: 60)
        XCTAssertGreaterThan(c.count, 20)
        XCTAssertGreaterThan(c.last!.close, 0)
    }

    func testQuote() async throws {
        let q = try await provider.quotes([StockInfo(code: "2330", name: "台積電", industry: "", market: .twse)])
        XCTAssertGreaterThan(q["2330"]?.price ?? 0, 0)
    }

    func testChips() async throws {
        let inst = try await provider.institutional(code: "2330")
        let margin = try await provider.margin(code: "2330")
        XCTAssertFalse(inst.isEmpty)
        XCTAssertFalse(margin.isEmpty)
    }

    func testFundamentals() async throws {
        let f = try await provider.fundamentals(code: "2330")
        XCTAssertFalse(f.quarters.isEmpty)
        XCTAssertFalse(f.monthRevenues.isEmpty)
    }

    func testNews() async throws {
        let n = try await provider.news(stock: StockInfo(code: "2330", name: "台積電", industry: "", market: .twse), days: 7)
        XCTAssertFalse(n.isEmpty)
    }

    func testMarketSnapshot() async throws {
        let rows = try await provider.marketSnapshot()
        XCTAssertGreaterThan(rows.count, 1000)
        let tsmc = try XCTUnwrap(rows.first { $0.code == "2330" })
        XCTAssertNotNil(tsmc.per)
        XCTAssertNotNil(tsmc.revenueYoY)
        XCTAssertTrue(rows.contains { $0.market == .tpex })
    }

    func testMajorHolders() async throws {
        let m = try await provider.majorHolders(codes: ["2330"])
        XCTAssertGreaterThan(m["2330"]?.over1000 ?? 0, 50)
    }
}
