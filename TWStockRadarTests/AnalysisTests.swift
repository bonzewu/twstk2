import XCTest
@testable import TWStockRadar

/// 測試用 K 線產生器
enum TestData {
    static func candles(_ closes: [Double], volume: Double = 1000) -> [Candle] {
        closes.enumerated().map { i, c in
            Candle(date: String(format: "2026-01-%02d", (i % 28) + 1), open: c, high: c * 1.01, low: c * 0.99,
                   close: c, volume: volume)
        }
    }

    static func rising(_ n: Int, from: Double = 100, step: Double = 1) -> [Candle] {
        candles((0..<n).map { from + Double($0) * step })
    }

    static func falling(_ n: Int, from: Double = 200, step: Double = 1) -> [Candle] {
        candles((0..<n).map { from - Double($0) * step })
    }
}

final class IndicatorTests: XCTestCase {

    func testSMA() {
        let r = Indicators.sma([1, 2, 3, 4, 5], period: 3)
        XCTAssertNil(r[0]); XCTAssertNil(r[1])
        XCTAssertEqual(r[2], 2); XCTAssertEqual(r[3], 3); XCTAssertEqual(r[4], 4)
    }

    func testSMAInvalidPeriod() {
        XCTAssertTrue(Indicators.sma([1, 2], period: 0).allSatisfy { $0 == nil })
    }

    func testEMAStartsWithSMA() {
        let r = Indicators.ema([2, 4, 6, 8], period: 2)
        XCTAssertEqual(r[1], 3)
        XCTAssertEqual(r[2]!, 6 * (2.0 / 3) + 3 * (1.0 / 3), accuracy: 1e-9)
    }

    func testEMATooShort() {
        XCTAssertTrue(Indicators.ema([1, 2], period: 5).allSatisfy { $0 == nil })
    }

    func testRSIAllGainsIs100() {
        let r = Indicators.rsi((1...20).map(Double.init), period: 14)
        XCTAssertEqual(r.last!!, 100)
        XCTAssertNil(r[13])
    }

    func testRSIAllLossesNearZero() {
        let r = Indicators.rsi((1...20).reversed().map(Double.init), period: 14)
        XCTAssertEqual(r.last!!, 0, accuracy: 1e-9)
    }

    func testKDRisingAbove50() {
        let kd = Indicators.kd(TestData.rising(30))
        XCTAssertNil(kd[7])
        XCTAssertGreaterThan(kd.last!!.k, 70)
        XCTAssertGreaterThan(kd.last!!.d, 70)
    }

    func testMACDPositiveInUptrend() {
        let m = Indicators.macd(TestData.rising(60).map(\.close))
        XCTAssertNotNil(m.last!)
        XCTAssertGreaterThan(m.last!!.dif, 0)
        XCTAssertNil(m[10])
    }

    func testSupportResistanceBelowMA20() {
        let sr = Indicators.supportResistance(TestData.falling(40))!
        XCTAssertLessThan(sr.support, sr.resistance)
    }

    func testSupportResistanceEmpty() {
        XCTAssertNil(Indicators.supportResistance([]))
    }
}

final class ScoringTests: XCTestCase {

    func testUptrendIsBullishTechnicals() {
        let items = Scoring.technicalItems(TestData.rising(80))
        let total = items.map(\.points).reduce(0, +)
        XCTAssertGreaterThan(total, 0)
        XCTAssertTrue(items.contains { $0.text.contains("多頭排列") })
        XCTAssertTrue(items.contains { $0.text.contains("站上月線") })
    }

    func testDowntrendIsBearishTechnicals() {
        let items = Scoring.technicalItems(TestData.falling(80, from: 300))
        XCTAssertLessThan(items.map(\.points).reduce(0, +), 0)
        XCTAssertTrue(items.contains { $0.text.contains("月線下彎") })
    }

    func testTooFewCandlesNoItems() {
        XCTAssertTrue(Scoring.technicalItems(TestData.rising(10)).isEmpty)
    }

    func testVolumeSpikeDetected() {
        var c = TestData.rising(40)
        let last = c.removeLast()
        c.append(Candle(date: last.date, open: last.open, high: last.high, low: last.low, close: last.close + 5, volume: 5000))
        XCTAssertTrue(Scoring.technicalItems(c).contains { $0.text.contains("爆量上漲") })
    }

    func testVerdictThresholds() {
        XCTAssertEqual(ScoreReport.Verdict.from(total: 3), .bullish)
        XCTAssertEqual(ScoreReport.Verdict.from(total: 2), .neutral)
        XCTAssertEqual(ScoreReport.Verdict.from(total: -2), .neutral)
        XCTAssertEqual(ScoreReport.Verdict.from(total: -3), .bearish)
    }

    func testTechnicalDiscountedTo60Percent() {
        let r = ScoreReport(technicalItems: [.init(points: -1, text: "a")], chipItems: [],
                            newsItems: [.init(points: 1, text: "b")], support: 1970, resistance: 2213, close: 2180)
        // -1 × 0.6 + 1 = 0.4 → 0
        XCTAssertEqual(r.total, 0)
        XCTAssertEqual(r.verdict, .neutral)
        XCTAssertTrue(r.headline.contains("中性觀望"))
        XCTAssertTrue(r.headline.contains("1970.00"))
    }

    func testNewsRumorHalvedAndEventCountedOnce() {
        let now = Date()
        var a = NewsItem(id: "1", stockCode: "2330", title: "A", source: "x", link: "", date: now)
        a.sentiment = .bullish; a.tag = .official; a.eventKey = "e1"
        var b = a; b = NewsItem(id: "2", stockCode: "2330", title: "A2", source: "y", link: "", date: now)
        b.sentiment = .bullish; b.tag = .official; b.eventKey = "e1"
        var c = NewsItem(id: "3", stockCode: "2330", title: "傳聞", source: "z", link: "", date: now)
        c.sentiment = .bearish; c.tag = .rumor; c.eventKey = "e2"
        let items = Scoring.newsItems([a, b, c], now: now)
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items.map(\.points).reduce(0, +), 0.5, accuracy: 1e-9)
        XCTAssertTrue(items.contains { $0.text.contains("（傳聞）") })
    }

    func testOldNewsIgnored() {
        var a = NewsItem(id: "1", stockCode: "2330", title: "A", source: "x", link: "", date: Date().addingTimeInterval(-10 * 86400))
        a.sentiment = .bullish
        XCTAssertTrue(Scoring.newsItems([a]).isEmpty)
    }

    func testPointsLabel() {
        XCTAssertEqual(ScoreItem(points: 1, text: "").pointsLabel, "+1")
        XCTAssertEqual(ScoreItem(points: -0.5, text: "").pointsLabel, "−0.5")
        XCTAssertEqual(ScoreItem(points: 0, text: "").pointsLabel, "±0")
    }

    func testCrossDetection() {
        let a: [Double?] = [1, 1, 3]
        let b: [Double?] = [2, 2, 2]
        XCTAssertEqual(Scoring.recentCross(a, b, within: 2), 1)
        XCTAssertEqual(Scoring.recentCross(b, a, within: 2), -1)
        XCTAssertNil(Scoring.recentCross([1, 1, 1], [2, 2, 2], within: 2))
    }

    func testReportNilWithoutCandles() {
        XCTAssertNil(Scoring.report(candles: [], news: [], chip: nil))
    }
}

final class ChipTests: XCTestCase {

    func testStreak() {
        XCTAssertEqual(ChipAnalysis.streak([1, -1, 2, 3, 4]), 3)
        XCTAssertEqual(ChipAnalysis.streak([1, -1, -2]), -2)
        XCTAssertEqual(ChipAnalysis.streak([1, 0]), 0)
        XCTAssertEqual(ChipAnalysis.streak([]), 0)
    }

    func testSummarize() {
        let inst = (1...10).map { InstitutionalDay(date: "d\($0)", foreign: 100, trust: Double($0 > 7 ? 50 : -10), dealer: 0) }
        let margin = (1...25).map { MarginDay(date: "d\($0)", marginBalance: Double(1000 + $0 * 10), shortBalance: 100) }
        let s = ChipAnalysis.summarize(institutional: inst, margin: margin, foreignHolding: [], majorHistory: [])
        XCTAssertEqual(s.foreign5, 500)
        XCTAssertEqual(s.foreignStreak, 10)
        XCTAssertEqual(s.trustStreak, 3)
        XCTAssertEqual(s.recent10.count, 10)
        XCTAssertEqual(s.marginChange5, 50)
        XCTAssertEqual(s.shortMarginRatio, 100.0 / 1250 * 100, accuracy: 1e-9)
    }

    func testRetailCatchingKnifePenalty() {
        var s = ChipSummary()
        s.marginChange5 = 300
        let items = ChipAnalysis.scoreItems(s, priceChange5: -10)
        XCTAssertTrue(items.contains { $0.text.contains("散戶接刀") && $0.points == -1 })
    }

    func testConcentrationBonus() {
        var s = ChipSummary()
        s.marginChange5 = -300
        s.trustStreak = 4
        let items = ChipAnalysis.scoreItems(s, priceChange5: 10)
        XCTAssertTrue(items.contains { $0.text.contains("籌碼集中") })
        XCTAssertTrue(items.contains { $0.text.contains("投信連買 4 天") })
    }

    func testMajorTrend() {
        let hist = [MajorHolderSnapshot(date: "2026-01-01", over400: 60, over1000: 50),
                    MajorHolderSnapshot(date: "2026-01-08", over400: 61, over1000: 51)]
        let s = ChipAnalysis.summarize(institutional: [], margin: [], foreignHolding: [], majorHistory: hist)
        XCTAssertEqual(s.majorTrend1000, 1)
        XCTAssertEqual(s.latestMajor?.date, "2026-01-08")
    }
}

final class ThermometerTests: XCTestCase {

    func testLevels() {
        XCTAssertEqual(Thermometer.overallLevel(10), "冷清")
        XCTAssertEqual(Thermometer.overallLevel(50), "正常")
        XCTAssertEqual(Thermometer.overallLevel(95), "過熱")
        XCTAssertEqual(Thermometer.componentLevel(85), "很熱")
        XCTAssertEqual(Thermometer.componentLevel(30), "偏冷")
    }

    func testClamp() {
        XCTAssertEqual(Thermometer.clamp(150), 100)
        XCTAssertEqual(Thermometer.clamp(-5), 0)
    }

    func testVolumeHeatSpike() {
        var c = TestData.rising(30)
        let l = c.removeLast()
        c.append(Candle(date: l.date, open: l.open, high: l.high, low: l.low, close: l.close, volume: 10000))
        let v = Thermometer.volumeHeat(c)!
        XCTAssertGreaterThan(v.temperature, 60)
        XCTAssertTrue(v.detail.contains("爆量"))
    }

    func testInstitutionalHeatTrustWeighted() {
        var a = ChipSummary(); a.trustStreak = 3
        var b = ChipSummary(); b.foreignStreak = 3
        XCTAssertGreaterThan(Thermometer.institutionalHeat(a).temperature, Thermometer.institutionalHeat(b).temperature)
    }

    func testNewsHeat() {
        let now = Date()
        let items = (0..<4).map { i -> NewsItem in
            var n = NewsItem(id: "\(i)", stockCode: "1", title: "t", source: "s", link: "", date: now.addingTimeInterval(-3600))
            n.sentiment = .bullish; n.tag = .official
            return n
        }
        let h = Thermometer.newsHeat(items, now: now)!
        XCTAssertEqual(h.temperature, 100, accuracy: 1e-6)
        XCTAssertNil(Thermometer.newsHeat([], now: now))
    }

    func testReadingAverages() {
        let r = Thermometer.reading(candles: TestData.rising(40), chip: ChipSummary(), news: [])
        XCTAssertFalse(r.components.isEmpty)
        XCTAssertTrue((0...100).contains(r.temperature))
        XCTAssertEqual(ThermometerReading(components: []).temperature, 50)
    }
}

final class ForecastTests: XCTestCase {

    let quarters = [
        QuarterReport(quarter: "2026Q1", revenue: 1000, grossProfit: 500, operatingIncome: 400, netIncome: 300, eps: 3),
        QuarterReport(quarter: "2026Q2", revenue: 1100, grossProfit: 550, operatingIncome: 440, netIncome: 330, eps: 3.3),
        QuarterReport(quarter: "2026Q3", revenue: 1200, grossProfit: 600, operatingIncome: 480, netIncome: 360, eps: 3.6),
        QuarterReport(quarter: "2025Q4", revenue: 900, grossProfit: 450, operatingIncome: 360, netIncome: 270, eps: 2.7),
    ]

    func testParseQuarter() {
        XCTAssertEqual(EarningsForecast.parseQuarter("2026Q3")?.year, 2026)
        XCTAssertEqual(EarningsForecast.parseQuarter("2026Q3")?.q, 3)
        XCTAssertNil(EarningsForecast.parseQuarter("bad"))
        XCTAssertTrue(EarningsForecast.next(2026, 4) == (2027, 1))
    }

    func testEstimateQuarterRevenueUsesPublishedAndAverage() {
        let rev = [MonthRevenue(year: 2026, month: 9, revenue: 400, yoy: 0),
                   MonthRevenue(year: 2026, month: 10, revenue: 500, yoy: 0)]
        let est = EarningsForecast.estimateQuarterRevenue(year: 2026, quarter: 4, revenues: rev)
        XCTAssertEqual(est.published, [10])
        XCTAssertEqual(est.value, 500 + 450 + 450, accuracy: 1e-9)
    }

    func testForecastNextQuarterAndYear() {
        let rev = [MonthRevenue(year: 2026, month: 10, revenue: 400, yoy: 50)]
        let f = EarningsForecast.forecast(quarters: quarters, revenues: rev, price: 100)
        XCTAssertEqual(f.count, 2)
        XCTAssertEqual(f[0].label, "2026Q4（下一季財報）")
        // 淨利率皆 30%、股數 100 → 1200 × 0.3 / 100 = 3.6
        XCTAssertEqual(f[0].mid, 3.6, accuracy: 1e-9)
        XCTAssertEqual(f[0].low, f[0].high, accuracy: 1e-9)
        XCTAssertEqual(f[1].mid, 3 + 3.3 + 3.6 + 3.6, accuracy: 1e-9)
        XCTAssertTrue(f[1].note.contains("預估本益比"))
    }

    func testForecastEmptyWithoutRevenue() {
        XCTAssertTrue(EarningsForecast.forecast(quarters: quarters, revenues: [], price: nil).isEmpty)
    }

    func testTrailingEPSAndROE() {
        XCTAssertEqual(EarningsForecast.trailingEPS(quarters)!, 12.6, accuracy: 1e-9)
        XCTAssertEqual(EarningsForecast.roe(quarters, equity: 6300)!, 20, accuracy: 1e-9)
        XCTAssertNil(EarningsForecast.roe(quarters, equity: nil))
        XCTAssertNil(EarningsForecast.trailingEPS(Array(quarters.prefix(2))))
    }

    func testQuarterMargins() {
        let q = quarters[0]
        XCTAssertEqual(q.grossMargin, 50)
        XCTAssertEqual(q.operatingMargin, 40)
        XCTAssertEqual(q.netMargin, 30)
        XCTAssertEqual(q.shortLabel, "26Q1")
    }
}

final class NewsAnalysisTests: XCTestCase {

    func testNormalizeDropsSourceSuffix() {
        XCTAssertEqual(NewsAnalysis.normalize("台積電大漲 - 經濟日報"), "台積電大漲")
    }

    func testSimilarityAndCluster() {
        let a = NewsItem(id: "a", stockCode: "2330", title: "台積電第三季獲利創新高 法人上調目標價", source: "經濟日報", link: "", date: Date())
        let b = NewsItem(id: "b", stockCode: "2330", title: "台積電第三季獲利創新高，法人上調目標價", source: "工商時報", link: "", date: Date())
        let c = NewsItem(id: "c", stockCode: "2330", title: "美國出口管制升級", source: "自由財經", link: "", date: Date())
        XCTAssertGreaterThan(NewsAnalysis.similarity(a.title, b.title), 0.6)
        let out = NewsAnalysis.cluster([a, b, c])
        XCTAssertEqual(out[0].eventKey, out[1].eventKey)
        XCTAssertNotEqual(out[0].eventKey, out[2].eventKey)
        XCTAssertEqual(out[0].duplicateCount, 1)
        XCTAssertEqual(out[0].tag, .multiSource)
        XCTAssertEqual(out[2].tag, .unverified)
    }

    func testVerifyTag() {
        XCTAssertEqual(NewsAnalysis.verifyTag(title: "x", source: "公開資訊觀測站", sourceCount: 1), .official)
        XCTAssertEqual(NewsAnalysis.verifyTag(title: "傳出擴產", source: "媒體", sourceCount: 3), .rumor)
        XCTAssertEqual(NewsAnalysis.verifyTag(title: "一般", source: "媒體", sourceCount: 1), .unverified)
    }

    func testSentimentAndImportance() {
        XCTAssertEqual(NewsAnalysis.sentiment("獲利創新高 法人看好"), .bullish)
        XCTAssertEqual(NewsAnalysis.sentiment("外資賣超 股價重挫"), .bearish)
        XCTAssertEqual(NewsAnalysis.sentiment("今日天氣晴"), .neutral)
        XCTAssertEqual(NewsAnalysis.importance("公布財報"), .high)
        XCTAssertEqual(NewsAnalysis.importance("外資動向"), .medium)
        XCTAssertEqual(NewsAnalysis.importance("閒聊"), .low)
    }

    func testAIAnalyzedNotOverwritten() {
        var n = NewsItem(id: "a", stockCode: "1", title: "獲利創新高", source: "s", link: "", date: Date())
        n.aiAnalyzed = true; n.sentiment = .bearish; n.tag = .official
        let out = NewsAnalysis.applyRules([n])
        XCTAssertEqual(out[0].sentiment, .bearish)
        XCTAssertEqual(out[0].tag, .official)
    }

    func testFilterBlockedAndLabel() {
        var n = NewsItem(id: "a", stockCode: "1", title: "t", source: "某八卦網", link: "", date: Date())
        XCTAssertTrue(NewsAnalysis.filterBlocked([n], blocked: ["八卦"]).isEmpty)
        XCTAssertEqual(NewsAnalysis.filterBlocked([n], blocked: [""]).count, 1)
        n.importance = .medium; n.tag = .unverified; n.sentiment = .bearish
        XCTAssertEqual(NewsAnalysis.label(n), "[中｜未證實｜利空]")
    }
}
