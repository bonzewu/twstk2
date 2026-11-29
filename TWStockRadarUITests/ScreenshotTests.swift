import XCTest

/// 產生 README 用截圖（預設略過）。執行：TEST_RUNNER_CAPTURE_SCREENSHOTS=1 xcodebuild test ... -only-testing:TWStockRadarUITests/ScreenshotTests
/// 截圖存放於 UI 測試執行器的暫存資料夾，路徑會印在測試輸出中。
final class ScreenshotTests: XCTestCase {

    func save(_ app: XCUIApplication, _ name: String) {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("\(name).png")
        try? app.windows.firstMatch.screenshot().pngRepresentation.write(to: url)
        print("SCREENSHOT \(url.path)")
    }

    func testCaptureScreens() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["CAPTURE_SCREENSHOTS"] == "1")
        let app = XCUIApplication()
        app.launchArguments = ["-uiTest"]
        app.launch()
        XCTAssertTrue(app.staticTexts["自選股（3）"].waitForExistence(timeout: 10))
        sleep(2)
        save(app, "01-watchlist")
        app.descendants(matching: .any)["kline-2330"].firstMatch.click()
        XCTAssertTrue(app.descendants(matching: .any)["klineChart"].firstMatch.waitForExistence(timeout: 15))
        sleep(1)
        save(app, "02a-detail-chart")
        app.buttons["evaluateButton"].firstMatch.click()
        XCTAssertTrue(app.descendants(matching: .any)["verdictText"].firstMatch.waitForExistence(timeout: 20))
        sleep(1)
        save(app, "02-detail-top")
        for i in 3...8 {
            for _ in 0..<6 { app.scrollViews["detailScroll"].firstMatch.scroll(byDeltaX: 0, deltaY: -150) }
            sleep(1)
            save(app, String(format: "%02d-detail-scroll", i))
        }
        app.descendants(matching: .any)["tab-AI 選股"].firstMatch.click()
        let start = app.buttons["startScreening"].firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        start.click()
        sleep(5)
        save(app, "07-screener")
        app.descendants(matching: .any)["tab-情報"].firstMatch.click()
        sleep(2)
        save(app, "08-news")
        app.descendants(matching: .any)["tab-設定"].firstMatch.click()
        sleep(1)
        save(app, "09-settings")
    }
}
