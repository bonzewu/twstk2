import XCTest
@testable import TWStockRadar

final class AlertRuleTests: XCTestCase {

    /// 以台北時間建立日期
    func taipei(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int) -> Date {
        Fmt.calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    func testTradingTime() {
        XCTAssertTrue(AlertRules.isTradingTime(taipei(2026, 11, 30, 9, 0)))   // 週一
        XCTAssertTrue(AlertRules.isTradingTime(taipei(2026, 11, 30, 13, 35)))
        XCTAssertFalse(AlertRules.isTradingTime(taipei(2026, 11, 30, 13, 36)))
        XCTAssertFalse(AlertRules.isTradingTime(taipei(2026, 11, 30, 8, 59)))
        XCTAssertFalse(AlertRules.isTradingTime(taipei(2026, 11, 29, 10, 0)))  // 週日
    }

    func testSmartRefreshInterval() {
        XCTAssertEqual(AlertRules.refreshInterval(setting: 15, at: taipei(2026, 11, 30, 10, 0)), 15)
        XCTAssertEqual(AlertRules.refreshInterval(setting: 15, at: taipei(2026, 11, 30, 3, 0)), 90)
        XCTAssertEqual(AlertRules.refreshInterval(setting: 15, at: taipei(2026, 11, 29, 10, 0)), 90)
    }

    func testSessionFraction() {
        XCTAssertEqual(AlertRules.sessionFraction(taipei(2026, 11, 30, 11, 15)), 0.5, accuracy: 1e-9)
        XCTAssertEqual(AlertRules.sessionFraction(taipei(2026, 11, 30, 8, 0)), 0.05, accuracy: 1e-9)
    }

    func quote(_ price: Double, prev: Double = 100, vol: Double = 0) -> Quote {
        Quote(code: "2330", price: price, previousClose: prev, volume: vol, time: Date())
    }

    func testTakeProfitAndStopLoss() {
        var item = WatchItem(code: "2330", name: "台積電")
        item.alert.takeProfit = 110
        item.alert.stopLoss = 90
        XCTAssertEqual(AlertRules.priceEvents(item: item, quote: quote(111), evaluation: nil).map(\.kind), [.takeProfit])
        XCTAssertEqual(AlertRules.priceEvents(item: item, quote: quote(89), evaluation: nil).map(\.kind), [.stopLoss])
        XCTAssertTrue(AlertRules.priceEvents(item: item, quote: quote(100), evaluation: nil).isEmpty)
    }

    func evaluation(target: Double, stop: Double) -> AIEvaluation {
        AIEvaluation(verdict: "續抱", confidence: "中", horizon: "波段", summary: "", buyLow: nil, buyHigh: nil,
                     stopLoss: stop, target: target, technical: "", news: "", reasons: [], risks: [],
                     changeConditions: "", holding: .holding, evaluatedAt: Date(), priceAtEvaluation: 100)
    }

    func testUseAIPrices() {
        var item = WatchItem(code: "2330", name: "台積電")
        item.alert.useAIPrices = true
        let e = evaluation(target: 120, stop: 95)
        XCTAssertEqual(AlertRules.priceEvents(item: item, quote: quote(121), evaluation: e).map(\.kind), [.takeProfit])
        XCTAssertEqual(AlertRules.priceEvents(item: item, quote: quote(94), evaluation: e).map(\.kind), [.stopLoss])
    }

    func testNearAITarget() {
        var item = WatchItem(code: "2330", name: "台積電")
        item.alert.takeProfit = 150
        let e = evaluation(target: 120, stop: 95)
        XCTAssertEqual(AlertRules.priceEvents(item: item, quote: quote(118), evaluation: e).map(\.kind), [.nearTarget])
    }

    func testMoveEventsOnlyForHolding() {
        var item = WatchItem(code: "2330", name: "台積電")
        let now = taipei(2026, 11, 30, 11, 15)
        XCTAssertTrue(AlertRules.moveEvents(item: item, quote: quote(104), threshold: 3, avgVolume20: nil, now: now).isEmpty)
        item.holding = .holding
        XCTAssertEqual(AlertRules.moveEvents(item: item, quote: quote(96.8), threshold: 3, avgVolume20: nil, now: now).map(\.kind), [.moveFirst])
        XCTAssertEqual(AlertRules.moveEvents(item: item, quote: quote(107), threshold: 3, avgVolume20: nil, now: now).map(\.kind), [.moveDouble])
        // 半天已成交 1100 張、20 日均量 1000 → 預估 2.2 倍
        let spike = AlertRules.moveEvents(item: item, quote: quote(101.5, vol: 1100), threshold: 3, avgVolume20: 1000, now: now)
        XCTAssertEqual(spike.map(\.kind), [.volumeSpike])
        XCTAssertTrue(spike[0].message.contains("預估量 2.2 倍"))
    }

    func testFilterFiredOncePerDayAndMax3Moves() {
        let day = "2026-11-30"
        let e = AlertEvent(kind: .takeProfit, code: "2330", name: "台積電", price: 1, message: "")
        XCTAssertTrue(AlertRules.filterFired([e], fired: [e.key(day: day)], day: day).isEmpty)
        XCTAssertEqual(AlertRules.filterFired([e], fired: [], day: day).count, 1)

        let fired = ["\(day)|2330|moveFirst", "\(day)|2330|moveDouble"]
        let spike = AlertEvent(kind: .volumeSpike, code: "2330", name: "", price: 1, message: "")
        XCTAssertEqual(AlertRules.filterFired([spike], fired: fired, day: day).count, 1)
        let fired3 = fired + ["\(day)|2330|volumeSpike"]
        let another = AlertEvent(kind: .moveFirst, code: "2330", name: "", price: 1, message: "")
        XCTAssertTrue(AlertRules.filterFired([another], fired: fired3, day: day).isEmpty)
    }

    func testRelatedNewsLine() {
        let now = Date()
        XCTAssertTrue(AlertRules.relatedNewsLine([], code: "2330", now: now).contains("大盤或產業連動"))
        var n = NewsItem(id: "1", stockCode: "2330", title: "美國擴大出口管制", source: "s", link: "", date: now)
        n.tag = .rumor; n.sentiment = .bearish
        XCTAssertEqual(AlertRules.relatedNewsLine([n], code: "2330", now: now), "相關：美國擴大出口管制【傳聞・利空】")
    }
}

final class BackupTests: XCTestCase {

    func payload() -> BackupPayload {
        var s = PersistedState()
        s.watchlist.append(WatchItem(code: "6669", name: "緯穎"))
        s.chats["2330"] = [ChatMessage(role: .user, text: "現在可以加碼嗎？")]
        return BackupPayload(state: s, geminiKey: "k-123", finMindToken: nil)
    }

    func testPlainRoundTrip() throws {
        let data = try BackupService.encode(payload(), password: nil)
        XCTAssertFalse(BackupService.isEncrypted(data))
        let back = try BackupService.decode(data, password: nil)
        XCTAssertEqual(back.state.watchlist.count, 4)
        XCTAssertEqual(back.geminiKey, "k-123")
        XCTAssertEqual(back.state.chats["2330"]?.first?.text, "現在可以加碼嗎？")
    }

    func testEncryptedRoundTrip() throws {
        let data = try BackupService.encode(payload(), password: "p@ss")
        XCTAssertTrue(BackupService.isEncrypted(data))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("k-123"))
        XCTAssertEqual(try BackupService.decode(data, password: "p@ss").geminiKey, "k-123")
    }

    func testWrongPasswordFails() throws {
        let data = try BackupService.encode(payload(), password: "right")
        XCTAssertThrowsError(try BackupService.decode(data, password: "wrong"))
        XCTAssertThrowsError(try BackupService.decode(data, password: nil))
    }

    func testInvalidFile() {
        XCTAssertThrowsError(try BackupService.decode(Data("hello".utf8), password: nil))
    }

    func testAutoBackupKeepsLatestThree() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        for i in 0..<5 {
            try BackupService.writeAutoBackup(Data("x".utf8), directory: dir, keep: 3, now: Date().addingTimeInterval(Double(i)))
        }
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertEqual(files.count, 3)
    }
}

final class ParserTests: XCTestCase {

    func testGeminiParse() throws {
        let json = """
        {"candidates":[{"content":{"parts":[{"text":"你好"},{"text":"世界"}]},
          "groundingMetadata":{"groundingChunks":[{"web":{"uri":"https://a.tw","title":"A"}}]}}]}
        """
        let r = try GeminiClient.parse(Data(json.utf8))
        XCTAssertEqual(r.text, "你好世界")
        XCTAssertEqual(r.sources.first?.url, "https://a.tw")
    }

    func testGeminiErrors() {
        XCTAssertThrowsError(try GeminiClient.parse(Data(#"{"error":{"message":"bad key"}}"#.utf8)))
        XCTAssertThrowsError(try GeminiClient.parse(Data(#"{"promptFeedback":{"blockReason":"SAFETY"}}"#.utf8)))
    }

    func testExtractJSON() {
        let obj = GeminiClient.extractJSON("說明\n```json\n{\"verdict\":\"觀望\"}\n```") as? [String: Any]
        XCTAssertEqual(obj?["verdict"] as? String, "觀望")
        let arr = GeminiClient.extractJSON("結果：[{\"id\":\"1\"}] 完") as? [[String: Any]]
        XCTAssertEqual(arr?.count, 1)
        XCTAssertNil(GeminiClient.extractJSON("沒有 JSON"))
    }

    func testTDCCParse() {
        let csv = """
        資料日期,證券代號,持股分級,人數,股數,占集保庫存數比例%
        20261127,2330,11,100,1,5.00
        20261127,2330,12,100,1,2.00
        20261127,2330,15,100,1,70.50
        20261127,2317,15,100,1,40.00
        """
        let r = LiveDataProvider.parseTDCC(csv, codes: ["2330"])
        XCTAssertEqual(r["2330"]?.over400, 72.5)
        XCTAssertEqual(r["2330"]?.over1000, 70.5)
        XCTAssertNil(r["2317"])
    }

    func testFinMindQuarterParse() {
        let rows: [[String: Any]] = [
            ["date": "2026-09-30", "type": "EPS", "value": 29.43],
            ["date": "2026-09-30", "type": "Revenue", "value": 1000.0],
            ["date": "2026-09-30", "type": "IncomeAfterTaxes", "value": 400.0],
            ["date": "2026-06-30", "type": "Revenue", "value": 900.0],
        ]
        let q = LiveDataProvider.parseQuarters(rows)
        XCTAssertEqual(q.count, 1)
        XCTAssertEqual(q[0].quarter, "2026Q3")
        XCTAssertEqual(q[0].netIncome, 400)
        XCTAssertEqual(LiveDataProvider.quarterLabel("2026-03-31"), "2026Q1")
    }

    func testAnnualEPSOnlyFullYears() {
        let q = (1...4).map { QuarterReport(quarter: "2025Q\($0)", revenue: 1, grossProfit: 1, operatingIncome: 1, netIncome: 1, eps: 1) }
            + [QuarterReport(quarter: "2026Q1", revenue: 1, grossProfit: 1, operatingIncome: 1, netIncome: 1, eps: 2)]
        XCTAssertEqual(LiveDataProvider.annualEPS(q), [2025: 4])
    }

    func testMonthRevenueYoY() {
        let rows: [[String: Any]] = [
            ["revenue_year": 2025, "revenue_month": 10, "revenue": 100.0],
            ["revenue_year": 2026, "revenue_month": 10, "revenue": "159.7"],
        ]
        let m = LiveDataProvider.parseMonthRevenue(rows)
        XCTAssertEqual(m.last?.yoy ?? 0, 59.7, accuracy: 1e-9)
    }

    func testHealthParse() {
        let bs: [[String: Any]] = [
            ["date": "2026-09-30", "type": "Liabilities", "value": 40.0],
            ["date": "2026-09-30", "type": "TotalAssets", "value": 100.0],
            ["date": "2026-09-30", "type": "CurrentAssets", "value": 60.0],
            ["date": "2026-09-30", "type": "CurrentLiabilities", "value": 30.0],
        ]
        let cf: [[String: Any]] = [
            ["date": "2026-09-30", "type": "CashFlowsFromOperatingActivities", "value": 50.0],
            ["date": "2026-09-30", "type": "PropertyAndPlantAndEquipment", "value": -20.0],
        ]
        let h = LiveDataProvider.parseHealth(balance: bs, cashflow: cf)
        XCTAssertEqual(h.debtRatio, 40)
        XCTAssertEqual(h.currentRatio, 200)
        XCTAssertEqual(h.freeCashFlow, 30)
    }

    func testRSSParse() {
        let xml = """
        <rss><channel><item><title>台積電大漲 - 經濟日報</title><link>https://x</link>
        <pubDate>Sat, 28 Nov 2026 12:00:00 GMT</pubDate><source url="https://money.udn.com">經濟日報</source></item></channel></rss>
        """
        let e = RSSParser.parse(Data(xml.utf8))
        XCTAssertEqual(e.count, 1)
        XCTAssertEqual(e[0].title, "台積電大漲")
        XCTAssertEqual(e[0].source, "經濟日報")
    }

    func testDictionaryLenientReads() {
        let d: [String: Any] = ["a": "1,234.5", "b": 3, "c": "x"]
        XCTAssertEqual(d.double("a"), 1234.5)
        XCTAssertEqual(d.double("zz", "b"), 3)
        XCTAssertNil(d.double("c"))
        XCTAssertEqual(d.string("b"), "3")
    }

    func testNewsIDStable() {
        XCTAssertEqual(LiveDataProvider.newsID(link: "https://a", title: "x"), LiveDataProvider.newsID(link: "https://a", title: "y"))
        XCTAssertNotEqual(LiveDataProvider.newsID(link: "", title: "x"), LiveDataProvider.newsID(link: "", title: "y"))
    }
}

final class ModelTests: XCTestCase {

    func testRiskReward() {
        // 參考圖：現價 2180、停損 1950、目標 2213 → 約 0.1 倍，不划算
        let r = RiskReward.ratio(price: 2180, stopLoss: 1950, target: 2213)!
        XCTAssertEqual(r, 33.0 / 230.0, accuracy: 1e-9)
        XCTAssertFalse(RiskReward.isWorthIt(r))
        XCTAssertTrue(RiskReward.isWorthIt(RiskReward.ratio(price: 100, stopLoss: 90, target: 120)))
        XCTAssertNil(RiskReward.ratio(price: 100, stopLoss: 110, target: 120))
        XCTAssertNil(RiskReward.ratio(price: 100, stopLoss: nil, target: 120))
    }

    func testQuoteChange() {
        let q = Quote(code: "2330", price: 2180, previousClose: 2145, volume: 0, time: Date())
        XCTAssertEqual(q.change, 35)
        XCTAssertEqual(q.changePercent, 35 / 2145 * 100, accuracy: 1e-9)
    }

    func testSectorFilter() {
        XCTAssertTrue(SectorFilter.semiconductor.matches(industry: "半導體業"))
        XCTAssertTrue(SectorFilter.electronicsAll.matches(industry: "電腦及週邊設備業"))
        XCTAssertFalse(SectorFilter.finance.matches(industry: "半導體業"))
        XCTAssertTrue(SectorFilter.traditional.matches(industry: "水泥工業"))
        XCTAssertFalse(SectorFilter.traditional.matches(industry: "半導體業"))
        XCTAssertTrue(SectorFilter.all.matches(industry: "任何"))
    }

    func testBuyThreshold() {
        XCTAssertTrue(AppSettings.BuyThreshold.strict.accepts("適合買進"))
        XCTAssertFalse(AppSettings.BuyThreshold.strict.accepts("可分批布局"))
        XCTAssertTrue(AppSettings.BuyThreshold.normal.accepts("可分批布局"))
        XCTAssertTrue(AppSettings.BuyThreshold.loose.accepts("等回檔再買"))
        XCTAssertFalse(AppSettings.BuyThreshold.loose.accepts("觀望"))
    }

    func testImportanceOrder() {
        XCTAssertLessThan(Importance.low, Importance.high)
        XCTAssertGreaterThanOrEqual(Importance.medium, Importance.medium)
    }

    func testVerifyWeights() {
        XCTAssertEqual(VerifyTag.rumor.scoreWeight, 0.5)
        XCTAssertEqual(VerifyTag.official.scoreWeight, 1)
    }

    func testFmt() {
        XCTAssertEqual(Fmt.bigMoney(5_868.9e8), "5,868.9億")
        XCTAssertEqual(Fmt.bigMoney(1.76e12), "1.76兆")
        XCTAssertEqual(Fmt.signedPct(1.63), "+1.63%")
        XCTAssertEqual(Fmt.lots(97177), "97,177 張")
    }
}

final class ScreenerRuleTests: XCTestCase {

    func row(_ code: String, value: Double = 1e9, per: Double? = 12, pbr: Double? = 3) -> MarketRow {
        var r = MarketRow(code: code, name: code, industry: "半導體業", market: .twse)
        r.close = 100; r.tradeValue = value; r.per = per; r.pbr = pbr; r.dividendYield = 4
        r.revenueYoY = 30; r.cumRevenueYoY = 25; r.changePercent = 2
        return r
    }

    func testLiquidFilter() {
        let rows = [row("2330"), row("1234", value: 1e6), row("00878")]
        XCTAssertEqual(ScreenerRules.liquid(rows).map(\.code), ["2330"])
    }

    func testImpliedROE() {
        XCTAssertEqual(row("1").impliedROE!, 25, accuracy: 1e-9)
        XCTAssertNil(row("1", per: nil).impliedROE)
    }

    func testFirstStageHigherForCheaper() {
        let cheap = ScreenerRules.firstStageScore(row("1", per: 10), period: .long)
        let pricey = ScreenerRules.firstStageScore(row("2", per: 40), period: .long)
        XCTAssertGreaterThan(cheap, pricey)
        XCTAssertNotEqual(ScreenerRules.firstStageScore(row("1"), period: .short), 0)
    }

    func testLossYearsPenalised() {
        let good = ScreenerRules.secondStageAdjust(row("1"), deep: DeepData(annualEPS: [1, 2, 3]), period: .long)
        let bad = ScreenerRules.secondStageAdjust(row("1"), deep: DeepData(annualEPS: [1, -2, 3]), period: .long)
        XCTAssertGreaterThan(good.delta, bad.delta)
        XCTAssertTrue(bad.notes.contains { $0.contains("虧損") })
    }

    func testMidBelowQuarterLinePenalised() {
        let adj = ScreenerRules.secondStageAdjust(row("1"), deep: DeepData(candles: TestData.falling(80, from: 300)), period: .mid)
        XCTAssertEqual(adj.delta, -3)
    }

    func testShortListsSupportResistance() {
        let adj = ScreenerRules.secondStageAdjust(row("1"), deep: DeepData(candles: TestData.rising(80)), period: .short)
        XCTAssertTrue(adj.notes.contains { $0.contains("支撐") })
    }

    func testKeyData() {
        let text = ScreenerRules.keyData(row("1"), deep: DeepData(annualEPS: [1.5, 2.5], debtRatio: 40, grossMargin: 30))
        XCTAssertTrue(text.contains("本益比 12.00"))
        XCTAssertTrue(text.contains("近 2 年 EPS：1.50/2.50"))
        XCTAssertTrue(text.contains("負債比 40%"))
    }
}

final class EvaluationTests: XCTestCase {

    func report(total tech: Double) -> ScoreReport {
        ScoreReport(technicalItems: [.init(points: tech, text: "t")], chipItems: [], newsItems: [],
                    support: 95, resistance: 120, close: 100)
    }

    func testRuleBasedVerdicts() {
        XCTAssertEqual(RuleBasedEvaluation.evaluate(report: report(total: 10), holding: .notHolding, thermometer: nil).verdict, "可分批布局")
        XCTAssertEqual(RuleBasedEvaluation.evaluate(report: report(total: 0), holding: .notHolding, thermometer: nil).verdict, "觀望")
        XCTAssertEqual(RuleBasedEvaluation.evaluate(report: report(total: -10), holding: .notHolding, thermometer: nil).verdict, "不建議買進")
        XCTAssertEqual(RuleBasedEvaluation.evaluate(report: report(total: 10), holding: .holding, thermometer: nil).verdict, "續抱")
        XCTAssertEqual(RuleBasedEvaluation.evaluate(report: report(total: -10), holding: .holding, thermometer: nil).verdict, "建議出場")
    }

    func testRuleBasedPricesAndHotWarning() {
        let hot = ThermometerReading(components: [.init(name: "x", temperature: 95, detail: "")])
        let e = RuleBasedEvaluation.evaluate(report: report(total: 0), holding: .notHolding, thermometer: hot)
        XCTAssertEqual(e.target, 120)
        XCTAssertEqual(e.buyLow, 95)
        XCTAssertLessThan(e.stopLoss!, 95)
        XCTAssertTrue(e.risks.contains { $0.contains("過熱") })
        XCTAssertTrue(e.summary.contains("規則推算"))
    }

    func testContextBuilderIncludesSections() {
        var d = StockDetailData(info: StockInfo(code: "2330", name: "台積電", industry: "半導體業", market: .twse))
        d.candles = TestData.rising(80)
        d.chip = ChipSummary()
        d.fundamentals = FundamentalBundle()
        let r = Scoring.report(candles: d.candles, news: [], chip: d.chip)
        let text = ContextBuilder.stock(detail: d, report: r, thermometer: nil, evaluation: nil, holding: .holding)
        XCTAssertTrue(text.contains("台積電（2330"))
        XCTAssertTrue(text.contains("【均線】"))
        XCTAssertTrue(text.contains("【綜合評分】"))
        XCTAssertTrue(text.contains("【籌碼】"))
        XCTAssertTrue(text.contains("已持有"))
    }

    func testBriefingContext() {
        let text = ContextBuilder.briefing(news: [], watchlist: [WatchItem(code: "2330", name: "台積電")],
                                           quotes: [:], scores: [:])
        XCTAssertTrue(text.contains("台積電（2330）"))
    }
}

final class DemoProviderTests: XCTestCase {

    func testDeterministicCandles() {
        let a = DemoDataProvider.makeCandles(code: "2330", count: 100)
        let b = DemoDataProvider.makeCandles(code: "2330", count: 100)
        XCTAssertEqual(a, b)
        XCTAssertEqual(a.last!.close, 2180, accuracy: 10)
        XCTAssertTrue(a.allSatisfy { $0.high >= max($0.open, $0.close) && $0.low <= min($0.open, $0.close) })
    }

    func testTradingDatesSkipWeekend() {
        let dates = DemoDataProvider.tradingDates(count: 10)
        XCTAssertEqual(dates.count, 10)
        for d in dates {
            let wd = Fmt.calendar.component(.weekday, from: Fmt.ymd.date(from: d)!)
            XCTAssertFalse(wd == 1 || wd == 7)
        }
    }

    func testFundamentalsShape() async throws {
        let f = try await DemoDataProvider().fundamentals(code: "2330")
        XCTAssertEqual(f.quarters.count, 8)
        XCTAssertEqual(f.monthRevenues.count, 24)
        XCTAssertFalse(EarningsForecast.forecast(quarters: f.quarters, revenues: f.monthRevenues, price: 2180).isEmpty)
    }
}

/// 示範財報擬真度與一致性
final class DemoFundamentalsTests: XCTestCase {

    func taipei(_ y: Int, _ m: Int, _ d: Int) -> Date {
        Fmt.calendar.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!
    }

    func testReportingSchedule() {
        // 11/29：Q3 已於 11/14 前公布；10 月營收已於 11/10 前公布
        XCTAssertTrue(DemoDataProvider.latestReportedQuarter(now: taipei(2026, 11, 29)) == (2026, 3))
        XCTAssertTrue(DemoDataProvider.latestReportedQuarter(now: taipei(2026, 11, 10)) == (2026, 2))
        // 3/31 前年報尚未截止 → 仍為前年 Q3
        XCTAssertTrue(DemoDataProvider.latestReportedQuarter(now: taipei(2027, 3, 20)) == (2026, 3))
        XCTAssertTrue(DemoDataProvider.latestReportedQuarter(now: taipei(2027, 4, 2)) == (2026, 4))
        XCTAssertTrue(DemoDataProvider.latestPublishedMonth(now: taipei(2026, 11, 29)) == (2026, 10))
        XCTAssertTrue(DemoDataProvider.latestPublishedMonth(now: taipei(2026, 11, 5)) == (2026, 9))
        XCTAssertTrue(DemoDataProvider.latestPublishedMonth(now: taipei(2027, 1, 12)) == (2026, 12))
    }

    func testQuartersEqualSumOfMonths() {
        let f = DemoDataProvider.makeFundamentals(code: "2330", now: taipei(2026, 11, 29))
        XCTAssertEqual(f.quarters.last?.quarter, "2026Q3")
        XCTAssertEqual(f.monthRevenues.last.map { "\($0.year)/\($0.month)" }, "2026/10")
        let q3Months = f.monthRevenues.filter { $0.year == 2026 && (7...9).contains($0.month) }.map(\.revenue).reduce(0, +)
        XCTAssertEqual(f.quarters.last!.revenue, q3Months, accuracy: q3Months * 1e-9)
    }

    func testValuationMatchesPrice() {
        for s in DemoDataProvider.stocks {
            let f = DemoDataProvider.makeFundamentals(code: s.code)
            let trailing = EarningsForecast.trailingEPS(f.quarters)!
            let per = f.valuation.per!
            XCTAssertEqual(trailing * per, DemoDataProvider.basePrice(s.code), accuracy: 0.01, s.code)
            XCTAssertEqual(per, DemoDataProvider.profile(s.code).per, accuracy: DemoDataProvider.profile(s.code).per * 0.02, s.code)
        }
    }

    func testMarginsAreStable() {
        for s in DemoDataProvider.stocks {
            let f = DemoDataProvider.makeFundamentals(code: s.code)
            let gm = f.quarters.map(\.grossMargin)
            XCTAssertLessThan(gm.max()! - gm.min()!, 3.5, "\(s.code) 毛利率波動過大")
            XCTAssertTrue(f.quarters.allSatisfy { $0.grossMargin > $0.operatingMargin && $0.operatingMargin > $0.netMargin }, s.code)
            // 季營收不應出現倍數跳動
            for (a, b) in zip(f.quarters, f.quarters.dropFirst()) {
                XCTAssertLessThan(abs(b.revenue / a.revenue - 1), 0.3, s.code)
            }
        }
    }

    func testAnnualEPSAndYoY() {
        let f = DemoDataProvider.makeFundamentals(code: "2454", now: taipei(2026, 11, 29))
        XCTAssertGreaterThanOrEqual(f.annualEPS.count, 5)
        for y in f.annualEPS.keys {
            let qs = DemoDataProvider.makeFundamentals(code: "2454", now: taipei(2026, 11, 29)).quarters
                .filter { $0.quarter.hasPrefix("\(y)Q") }
            if qs.count == 4 { XCTAssertEqual(f.annualEPS[y]!, qs.map(\.eps).reduce(0, +), accuracy: 0.011) }
        }
        let growth = DemoDataProvider.revenueGrowth(f.monthRevenues)
        XCTAssertNotNil(growth.latest)
        XCTAssertNotNil(growth.cumulative)
        // 成長型輪廓的年增率應落在合理範圍
        XCTAssertTrue((-30...60).contains(growth.latest!))
    }

    func testSnapshotConsistentWithFundamentals() async throws {
        let rows = try await DemoDataProvider().marketSnapshot()
        let tsmc = try XCTUnwrap(rows.first { $0.code == "2330" })
        let f = DemoDataProvider.makeFundamentals(code: "2330")
        XCTAssertEqual(tsmc.per, f.valuation.per)
        XCTAssertEqual(tsmc.revenueYoY, f.monthRevenues.last?.yoy)
        XCTAssertNotNil(tsmc.cumRevenueYoY)
    }

    func testDeterministic() {
        XCTAssertEqual(DemoDataProvider.makeFundamentals(code: "6669"), DemoDataProvider.makeFundamentals(code: "6669"))
    }
}
