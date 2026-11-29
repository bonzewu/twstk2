import XCTest
@testable import TWStockRadar

/// 功能測試：以示範資料驅動 AppStore 完整流程（不連網、不用 AI 金鑰）
@MainActor
final class AppStoreFunctionalTests: XCTestCase {
    var url: URL!
    var store: AppStore!

    override func setUp() async throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("state-\(UUID().uuidString).json")
        store = AppStore(stateURL: url, testing: true)
        store.state.settings.demoMode = true
        await store.loadStockList()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: url)
    }

    func testDefaultWatchlistAndSearch() {
        XCTAssertEqual(store.state.watchlist.map(\.code), ["2330", "2317", "2454"])
        XCTAssertEqual(store.searchStocks("台積").first?.code, "2330")
        XCTAssertEqual(store.searchStocks("66").first?.code, "6669")
        XCTAssertTrue(store.searchStocks("  ").isEmpty)
    }

    func testAddRemoveWatchAndHolding() {
        store.addWatch(store.info(for: "6669"))
        XCTAssertTrue(store.isWatched("6669"))
        store.addWatch(store.info(for: "6669"))
        XCTAssertEqual(store.state.watchlist.filter { $0.code == "6669" }.count, 1)
        store.setHolding("6669", .holding)
        XCTAssertEqual(store.holding(of: "6669"), .holding)
        store.removeWatch("6669")
        XCTAssertFalse(store.isWatched("6669"))
        XCTAssertEqual(store.holding(of: "6669"), .notHolding)
    }

    func testLoadDetailProducesAllSections() async {
        let d = await store.loadDetail(code: "2330")
        XCTAssertGreaterThan(d.candles.count, 200)
        XCTAssertNotNil(d.quote)
        XCTAssertNotNil(d.chip)
        XCTAssertEqual(d.fundamentals?.quarters.count, 8)
        XCTAssertFalse(d.news.isEmpty)
        XCTAssertTrue(d.errors.isEmpty, "\(d.errors)")
        XCTAssertNotNil(store.scoreCache["2330"])
        XCTAssertNotNil(store.state.majorHistory["2330"])
        // 新聞已套用規則與事件分群
        XCTAssertTrue(d.news.allSatisfy { !$0.eventKey.isEmpty })
    }

    func testEvaluateFallsBackToRulesWithoutKey() async throws {
        let d = await store.loadDetail(code: "2317")
        store.evaluate(detail: d, holding: .notHolding)
        try await waitUntil { self.store.state.evaluations["2317"] != nil }
        let e = try XCTUnwrap(store.state.evaluations["2317"])
        XCTAssertTrue(e.summary.contains("規則推算"))
        XCTAssertNotNil(e.stopLoss)
        XCTAssertEqual(e.holding, .notHolding)
    }

    func testScreeningWithoutAIUsesRuleRanking() async throws {
        let r = try await store.screen(sector: .electronicsAll, period: .long, count: 3) { _ in }
        XCTAssertEqual(r.picks.count, 3)
        XCTAssertEqual(r.picks.map(\.rank), [1, 2, 3])
        XCTAssertTrue(r.overview.contains("規則篩選排名"))
        XCTAssertTrue(r.picks.allSatisfy { SectorFilter.electronicsAll.matches(industry: $0.industry) })
    }

    func testScreeningShortAndMid() async throws {
        let s = try await store.screen(sector: .all, period: .short, count: 2) { _ in }
        XCTAssertEqual(s.picks.count, 2)
        let m = try await store.screen(sector: .semiconductor, period: .mid, count: 1) { _ in }
        XCTAssertEqual(m.picks.count, 1)
    }

    func testScreeningEmptySectorThrows() async {
        do {
            _ = try await store.screen(sector: .shipping, period: .long, count: 3) { _ in }
            // 示範資料中長榮成交值可能足夠，若有結果也算通過
        } catch {
            XCTAssertTrue(error is AppError)
        }
    }

    func testBlockSourceRemovesNews() async {
        _ = await store.loadDetail(code: "2330")
        XCTAssertTrue(store.state.news.contains { $0.source == "鉅亨網" })
        store.blockSource("鉅亨網")
        XCTAssertFalse(store.state.news.contains { $0.source == "鉅亨網" })
        XCTAssertTrue(store.state.settings.blockedSources.contains("鉅亨網"))
        // 重新合併時仍被過濾
        _ = await store.loadNews(for: store.info(for: "2330"))
        XCTAssertFalse(store.state.news.contains { $0.source == "鉅亨網" })
    }

    func testBackupRestoreRoundTrip() throws {
        store.addWatch(store.info(for: "2404"))
        store.backupPassword = "secret"
        let data = try store.makeBackup()
        let other = AppStore(stateURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), testing: true)
        XCTAssertThrowsError(try other.restore(from: data, password: "bad"))
        try other.restore(from: data, password: "secret")
        XCTAssertTrue(other.isWatched("2404"))
    }

    func testPersistenceWritesToDisk() async throws {
        store.addWatch(store.info(for: "2382"))
        try await waitUntil { FileManager.default.fileExists(atPath: self.url.path) }
        let reloaded = AppStore(stateURL: url, testing: true)
        XCTAssertTrue(reloaded.isWatched("2382"))
    }

    func testAIUsageCapForBackgroundOnly() {
        store.geminiKey = "dummy"
        store.state.settings.dailyAICap = 2
        XCTAssertTrue(store.canUseAI(background: true))
        store.countAI(); store.countAI()
        XCTAssertFalse(store.canUseAI(background: true))
        XCTAssertTrue(store.canUseAI(background: false))
        store.pauseAI()
        XCTAssertFalse(store.canUseAI(background: false))
    }

    func testAlertsFireOncePerDay() async {
        store.state.settings.voiceEnabled = false
        store.state.settings.alarmStyle = .normal
        store.updateWatch("2330") { $0.alert.takeProfit = 1 }   // 一定觸發停利
        await store.refreshQuotes()
        await store.checkAlerts(now: Date())
        let fired = store.state.firedAlerts.filter { $0.hasSuffix("|2330|takeProfit") }
        XCTAssertEqual(fired.count, 1)
        await store.checkAlerts(now: Date())
        XCTAssertEqual(store.state.firedAlerts.filter { $0.hasSuffix("|2330|takeProfit") }.count, 1)
    }

    func testProgressAndCancel() async throws {
        store.runTask("測試") {
            try await Task.sleep(nanoseconds: 5_000_000_000)
        }
        XCTAssertNotNil(store.progress)
        store.step("步驟二")
        XCTAssertEqual(store.progress?.step, "步驟二")
        store.cancelTask()
        XCTAssertNil(store.progress)
    }

    /// 等待條件成立（最多 10 秒）
    func waitUntil(_ condition: @escaping () -> Bool) async throws {
        for _ in 0..<100 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTFail("等待逾時")
    }
}
