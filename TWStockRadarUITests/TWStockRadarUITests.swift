import XCTest

/// 端對端測試：以 -uiTest 啟動（強制示範資料、不讀寫正式狀態與鑰匙圈）
final class TWStockRadarUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-uiTest"]
        app.launch()
    }

    override func tearDownWithError() throws {
        if let run = testRun, run.failureCount > 0 {
            // 失敗時輸出畫面元素樹，方便除錯
            print("UITREE-BEGIN\n\(app.debugDescription)\nUITREE-END")
        }
        app.terminate()
    }

    func testWatchlistShowsDefaultStocks() {
        XCTAssertTrue(app.staticTexts["自選股（3）"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["台積電  2330"].exists)
        XCTAssertTrue(app.staticTexts["鴻海  2317"].exists)
    }

    func testOpenStockDetailAndEvaluateWithRules() {
        let kline = app.descendants(matching: .any)["kline-2330"].firstMatch
        XCTAssertTrue(kline.waitForExistence(timeout: 10))
        kline.click()
        // K 線圖、溫度計、評估按鈕
        XCTAssertTrue(app.descendants(matching: .any)["klineChart"].firstMatch.waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["🌡️ 市場信心溫度計"].exists)
        let evaluate = app.buttons["evaluateButton"].firstMatch
        XCTAssertTrue(evaluate.exists)
        evaluate.click()
        // 無金鑰 → 規則推算結果
        XCTAssertTrue(app.descendants(matching: .any)["verdictText"].firstMatch.waitForExistence(timeout: 20))
    }

    func testSwitchSubIndicatorAndTapChart() {
        app.descendants(matching: .any)["kline-2330"].firstMatch.click()
        let chart = app.descendants(matching: .any)["klineChart"].firstMatch
        XCTAssertTrue(chart.waitForExistence(timeout: 15))
        app.buttons["sub-MACD"].firstMatch.click()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'MACD(12,26,9)' OR value BEGINSWITH 'MACD(12,26,9)'")).firstMatch.waitForExistence(timeout: 5))
        chart.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).click()
        XCTAssertTrue(app.descendants(matching: .any)["ohlcPopup"].firstMatch.waitForExistence(timeout: 5))
    }

    func testSearchAndAddToWatchlist() {
        let search = app.textFields["stockSearch"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.click()
        search.typeText("6669")
        let add = app.buttons["add-6669"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.click()
        XCTAssertTrue(app.staticTexts["自選股（4）"].waitForExistence(timeout: 5))
    }

    func testRemoveFromWatchlist() {
        let remove = app.buttons["remove-2454"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 10))
        remove.click()
        XCTAssertTrue(app.staticTexts["自選股（2）"].waitForExistence(timeout: 5))
    }

    func testScreenerRuleBasedFlow() {
        app.descendants(matching: .any)["tab-AI 選股"].firstMatch.click()
        let start = app.buttons["startScreening"].firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        start.click()
        // 示範資料＋無金鑰 → 規則排名
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '規則篩選排名' OR value CONTAINS '規則篩選排名'")).firstMatch.waitForExistence(timeout: 30))
    }

    func testSwitchTabWhileOnStockPage() {
        app.descendants(matching: .any)["kline-2330"].firstMatch.click()
        XCTAssertTrue(app.descendants(matching: .any)["klineChart"].firstMatch.waitForExistence(timeout: 15))
        app.descendants(matching: .any)["tab-設定"].firstMatch.click()
        XCTAssertTrue(app.staticTexts["① AI 設定（Gemini）"].waitForExistence(timeout: 10))
    }

    func testNewsTabAndDetail() {
        app.descendants(matching: .any)["tab-情報"].firstMatch.click()
        XCTAssertTrue(app.buttons["restoreButton"].firstMatch.waitForExistence(timeout: 10))
        // 示範新聞由背景排程載入
        let line = app.buttons.matching(NSPredicate(format: "label CONTAINS '台積電'")).firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 15))
        line.click()
        XCTAssertTrue(app.buttons["封鎖這個來源"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["AI 深入分析"].firstMatch.click()
        // 無金鑰 → 提示訊息
        XCTAssertTrue(app.descendants(matching: .any)["toast"].firstMatch.waitForExistence(timeout: 5))
    }

    func testBriefingTabWithoutKey() {
        app.descendants(matching: .any)["tab-簡報"].firstMatch.click()
        XCTAssertTrue(app.buttons["briefingButton"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "value CONTAINS '需要 Gemini 金鑰'")).firstMatch.exists)
    }

    func testSettingsTabShowsSections() {
        app.descendants(matching: .any)["tab-設定"].firstMatch.click()
        XCTAssertTrue(app.staticTexts["① AI 設定（Gemini）"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["⑥ 備份與還原"].exists)
    }
}
