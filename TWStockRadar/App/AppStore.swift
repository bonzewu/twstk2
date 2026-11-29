import Foundation
import SwiftUI

/// App 中樞：狀態、持久化、資料載入、AI 呼叫、背景排程
@MainActor
final class AppStore: ObservableObject {
    @Published var state: PersistedState
    @Published var quotes: [String: Quote] = [:]
    @Published var stockList: [StockInfo] = []
    @Published var progress: ProgressInfo?
    @Published var toast: String?
    @Published var geminiKey: String
    @Published var finMindToken: String
    @Published var backupPassword: String
    /// 自選股綜合評估快取（代號 → 報告）
    @Published var scoreCache: [String: ScoreReport] = [:]

    struct ProgressInfo: Equatable {
        let title: String
        var step: String
        let start: Date
    }

    private let stateURL: URL
    private var currentTask: Task<Void, Never>?
    private var timer: Timer?
    private var saveWork: DispatchWorkItem?
    let isUITest: Bool

    /// - Parameter testing: 測試模式（強制示範資料、不讀寫鑰匙圈與正式狀態）
    init(stateURL: URL? = nil, testing: Bool = false) {
        let args = ProcessInfo.processInfo.arguments
        isUITest = testing || args.contains("-uiTest")
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TWStockRadar", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.stateURL = stateURL ?? dir.appendingPathComponent(isUITest ? "state-uitest.json" : "state.json")

        var loaded = PersistedState()
        if !isUITest || stateURL != nil, let data = try? Data(contentsOf: self.stateURL) {
            do { loaded = try BackupService.decoder.decode(PersistedState.self, from: data) } catch {
                Log.app.error("讀取狀態失敗，使用預設值：\(error.localizedDescription, privacy: .public)")
            }
        }
        if isUITest { loaded.settings.demoMode = true }
        state = loaded
        geminiKey = isUITest ? "" : (KeychainStore.get(.geminiKey) ?? "")
        finMindToken = isUITest ? "" : (KeychainStore.get(.finMindToken) ?? "")
        backupPassword = isUITest ? "" : (UserDefaults.standard.string(forKey: "backupPasswordHint").flatMap { _ in KeychainStoreExtra.backupPassword } ?? "")
    }

    // MARK: 相依物件

    var provider: MarketDataProvider {
        if state.settings.demoMode { return DemoDataProvider() }
        let token = finMindToken
        return LiveDataProvider(token: { token })
    }

    var ai: AIService? {
        guard !geminiKey.isEmpty else { return nil }
        return AIService(client: GeminiClient(apiKey: geminiKey, model: state.settings.geminiModel))
    }

    var today: String { Fmt.ymd.string(from: Date()) }

    // MARK: 生命週期

    func start() {
        if !isUITest { Notifier.shared.requestPermission() }
        Task { await DailyCache.shared.purgeOld() }
        Task { await loadStockList() }
        Task { await refreshQuotes() }
        Task { await refreshScores() }
        // 每分鐘檢查一次排程
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            guard let store = self else { return }
            Task { @MainActor in await store.tick() }
        }
        Task { await tick() }
    }

    /// 延遲寫入磁碟，避免頻繁 I/O
    func save() {
        saveWork?.cancel()
        let snapshot = state
        let url = stateURL
        let work = DispatchWorkItem {
            do {
                let data = try BackupService.encoder.encode(snapshot)
                try data.write(to: url, options: .atomic)
            } catch {
                Log.app.error("狀態寫入失敗：\(error.localizedDescription, privacy: .public)")
            }
        }
        saveWork = work
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    func update(_ change: (inout PersistedState) -> Void) {
        change(&state)
        save()
    }

    func saveKeys() {
        KeychainStore.set(.geminiKey, geminiKey)
        KeychainStore.set(.finMindToken, finMindToken)
        KeychainStoreExtra.backupPassword = backupPassword
        UserDefaults.standard.set(backupPassword.isEmpty ? nil : "set", forKey: "backupPasswordHint")
        showToast("已儲存金鑰")
    }

    func showToast(_ text: String) {
        toast = text
        Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if toast == text { toast = nil }
        }
    }

    // MARK: 進度與取消（AI 等待不卡住）

    /// 執行可取消的長任務，顯示已等秒數與目前步驟
    func runTask(_ title: String, _ body: @escaping () async throws -> Void) {
        currentTask?.cancel()
        progress = ProgressInfo(title: title, step: "準備中…", start: Date())
        currentTask = Task {
            do {
                try await body()
            } catch is CancellationError {
                showToast("已取消")
            } catch {
                Log.app.error("\(title, privacy: .public) 失敗：\(error.localizedDescription, privacy: .public)")
                if case AppError.aiQuota = error { pauseAI() }
                showToast(error.localizedDescription)
            }
            progress = nil
        }
    }

    func step(_ text: String) { progress?.step = text }

    func cancelTask() {
        currentTask?.cancel()
        progress = nil
    }

    // MARK: AI 用量

    /// 是否可使用 AI（背景呼叫才受每日上限限制）
    func canUseAI(background: Bool) -> Bool {
        if state.aiUsage.day != today { state.aiUsage = AIUsage(day: today, count: 0, pausedUntil: state.aiUsage.pausedUntil) }
        if let until = state.aiUsage.pausedUntil, until > Date() { return false }
        if background, state.settings.dailyAICap > 0, state.aiUsage.count >= state.settings.dailyAICap { return false }
        return ai != nil
    }

    func countAI() { update { $0.aiUsage.count += 1 } }

    func pauseAI() { update { $0.aiUsage.pausedUntil = Date().addingTimeInterval(3600) } }

    // MARK: 股票清單與報價

    func loadStockList() async {
        do { stockList = try await provider.stockList() } catch {
            Log.app.error("股票清單載入失敗：\(error.localizedDescription, privacy: .public)")
            stockList = DemoDataProvider.stocks
        }
    }

    func info(for code: String) -> StockInfo {
        stockList.first { $0.code == code }
            ?? DemoDataProvider.stocks.first { $0.code == code }
            ?? StockInfo(code: code, name: state.watchlist.first { $0.code == code }?.name ?? code, industry: "", market: .twse)
    }

    func searchStocks(_ text: String) -> [StockInfo] {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return [] }
        return Array(stockList.filter { $0.code.hasPrefix(t) || $0.name.contains(t) }.prefix(12))
    }

    func refreshQuotes() async {
        let infos = state.watchlist.map { info(for: $0.code) }
        do {
            let q = try await provider.quotes(infos)
            quotes.merge(q) { _, new in new }
        } catch {
            Log.net.error("報價更新失敗：\(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: 自選股

    func isWatched(_ code: String) -> Bool { state.watchlist.contains { $0.code == code } }

    func addWatch(_ info: StockInfo) {
        guard !isWatched(info.code) else { showToast("\(info.name) 已在自選股"); return }
        update { $0.watchlist.append(WatchItem(code: info.code, name: info.name)) }
        showToast("已加入自選：\(info.name)")
        Task { await refreshQuotes(); await refreshScore(code: info.code) }
    }

    func removeWatch(_ code: String) { update { $0.watchlist.removeAll { $0.code == code } } }

    func watchItem(_ code: String) -> WatchItem? { state.watchlist.first { $0.code == code } }

    func updateWatch(_ code: String, _ change: (inout WatchItem) -> Void) {
        update { s in
            if let i = s.watchlist.firstIndex(where: { $0.code == code }) { change(&s.watchlist[i]) }
        }
    }

    func setHolding(_ code: String, _ h: HoldingState) { updateWatch(code) { $0.holding = h } }

    func holding(of code: String) -> HoldingState { watchItem(code)?.holding ?? .notHolding }

    // MARK: 個股資料

    /// 載入個股頁所需資料（各區塊獨立，單一失敗不影響其他）
    func loadDetail(code: String) async -> StockDetailData {
        let info = info(for: code)
        let p = provider
        var d = StockDetailData(info: info)
        async let candles = p.candles(code: code, days: 420)
        async let inst = p.institutional(code: code)
        async let margin = p.margin(code: code)
        async let holding = p.foreignHolding(code: code)
        async let fund = p.fundamentals(code: code)
        async let quote = p.quotes([info])

        do { d.candles = try await candles } catch { d.errors.append("K 線：\(error.localizedDescription)") }
        do { d.quote = try await quote[code] } catch { d.errors.append("報價：\(error.localizedDescription)") }
        if let q = d.quote { quotes[code] = q }

        let i = (try? await inst) ?? []
        let m = (try? await margin) ?? []
        let h = (try? await holding) ?? []
        if let major = try? await p.majorHolders(codes: [code])[code] { recordMajor(code: code, major) }
        if !i.isEmpty || !m.isEmpty {
            d.chip = ChipAnalysis.summarize(institutional: i, margin: m, foreignHolding: h,
                                            majorHistory: state.majorHistory[code] ?? [])
        } else {
            d.errors.append("籌碼資料暫時無法取得")
        }
        do { d.fundamentals = try await fund } catch { d.errors.append("財報：\(error.localizedDescription)") }
        d.news = await loadNews(for: info)
        if let report = Scoring.report(candles: d.candles, news: d.news, chip: d.chip) { scoreCache[code] = report }
        return d
    }

    /// 集保大戶每週記錄一次
    func recordMajor(code: String, _ snap: MajorHolderSnapshot) {
        var hist = state.majorHistory[code] ?? []
        if let last = hist.last, last.date == snap.date { return }
        if let last = hist.last, let d1 = Fmt.ymd.date(from: last.date), Date().timeIntervalSince(d1) < 6 * 86400 { return }
        hist.append(snap)
        update { $0.majorHistory[code] = Array(hist.suffix(52)) }
    }

    func refreshScore(code: String) async {
        let p = provider
        let info = info(for: code)
        guard let candles = try? await p.candles(code: code, days: 200) else { return }
        let news = state.news.filter { $0.stockCode == code }
        let i = (try? await p.institutional(code: code)) ?? []
        let m = (try? await p.margin(code: code)) ?? []
        let chip = i.isEmpty ? nil : ChipAnalysis.summarize(institutional: i, margin: m, foreignHolding: [],
                                                            majorHistory: state.majorHistory[info.code] ?? [])
        if let r = Scoring.report(candles: candles, news: news, chip: chip) { scoreCache[code] = r }
    }

    func refreshScores() async {
        for item in state.watchlist { await refreshScore(code: item.code) }
    }

    // MARK: 情報

    func loadNews(for info: StockInfo) async -> [NewsItem] {
        if let fresh = try? await provider.news(stock: info, days: 7) { mergeNews(fresh) }
        return newsFor(code: info.code)
    }

    func newsFor(code: String) -> [NewsItem] {
        state.news.filter { $0.stockCode == code }.sorted { $0.date > $1.date }
    }

    /// 合併新聞並套用規則判斷（保留 AI 已分析結果）
    func mergeNews(_ fresh: [NewsItem]) {
        var map = Dictionary(state.news.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for n in fresh where map[n.id] == nil { map[n.id] = n }
        let cutoff = Date().addingTimeInterval(-14 * 86400)
        var all = Array(map.values).filter { $0.date >= cutoff }
        all = NewsAnalysis.filterBlocked(all, blocked: state.settings.blockedSources)
        // 依個股分別分群（同一事件只算一次）
        let grouped = Dictionary(grouping: all, by: \.stockCode)
        all = grouped.values.flatMap { NewsAnalysis.applyRules($0) }
        update { $0.news = all.sorted { $0.date > $1.date } }
    }

    /// 情報背景更新（自選股＋一般新聞），並依省額度模式送 AI 分類
    func refreshNews(background: Bool) async {
        let p = provider
        for item in state.watchlist {
            if let n = try? await p.news(stock: info(for: item.code), days: 7) { mergeNews(n) }
        }
        if let g = try? await p.generalNews() { mergeNews(g) }
        update { $0.lastNewsRefresh = Date() }
        await classifyPendingNews(background: background, codes: nil)
    }

    /// 送 AI 分類尚未分析的新聞
    /// - 省額度模式下，背景只送自選股相關、官方重訊、營收籌碼
    func classifyPendingNews(background: Bool, codes: Set<String>?) async {
        guard canUseAI(background: background), let ai else { return }
        let watched = Set(state.watchlist.map(\.code))
        var pending = state.news.filter { !$0.aiAnalyzed }
        if let codes { pending = pending.filter { codes.contains($0.stockCode) } }
        if background && state.settings.saveQuotaMode {
            pending = pending.filter {
                watched.contains($0.stockCode) || $0.tag == .official || $0.title.contains("營收") || $0.title.contains("法人")
            }
        }
        guard !pending.isEmpty else { return }
        for batch in stride(from: 0, to: min(pending.count, 60), by: 20).map({ Array(pending[$0..<min($0 + 20, pending.count)]) }) {
            guard canUseAI(background: background) else { break }
            do {
                let verdicts = try await ai.classify(batch)
                countAI()
                update { s in
                    for v in verdicts {
                        guard let i = s.news.firstIndex(where: { $0.id == v.id }) else { continue }
                        s.news[i].importance = v.importance
                        s.news[i].sentiment = v.sentiment
                        s.news[i].tag = v.tag
                        s.news[i].summary = v.summary
                        s.news[i].aiAnalyzed = true
                    }
                }
            } catch AppError.aiQuota {
                pauseAI(); break
            } catch {
                Log.ai.error("情報分類失敗：\(error.localizedDescription, privacy: .public)")
                break
            }
        }
    }

    func blockSource(_ source: String) {
        guard !source.isEmpty, !state.settings.blockedSources.contains(source) else { return }
        update {
            $0.settings.blockedSources.append(source)
            $0.news.removeAll { $0.source.contains(source) }
        }
        showToast("已封鎖來源：\(source)")
    }

    func deepAnalyze(_ item: NewsItem) {
        guard let ai else { showToast(AppError.missingAIKey.localizedDescription); return }
        runTask("AI 深入分析") { [weak self] in
            guard let self else { return }
            self.step("AI 正在分析事件影響與可信度…")
            let name = self.stockList.first { $0.code == item.stockCode }?.name
            let text = try await ai.deepAnalyze(item, stockName: name)
            self.countAI()
            self.update { s in
                if let i = s.news.firstIndex(where: { $0.id == item.id }) { s.news[i].deepAnalysis = text }
            }
        }
    }

    // MARK: 背景排程

    func tick() async {
        let now = Date()
        let s = state.settings
        // 情報更新（智慧排程）
        let interval = Double(AlertRules.refreshInterval(setting: s.refreshMinutes, at: now)) * 60
        if state.lastNewsRefresh.map({ now.timeIntervalSince($0) >= interval }) ?? true {
            await refreshNews(background: true)
        }
        // 盤中每 5 分鐘查價與提醒
        let minute = Fmt.calendar.component(.minute, from: now)
        if AlertRules.isTradingTime(now) && minute % 5 == 0 {
            await refreshQuotes()
            await checkAlerts(now: now)
        }
        let hm = Fmt.hm.string(from: now)
        // 每日 AI 簡報
        if s.briefingEnabled, hm >= s.briefingTime, state.lastBriefingDay != today, AlertRules.isWeekday(now),
           canUseAI(background: true) {
            update { $0.lastBriefingDay = today }
            await generateBriefing(background: true)
        }
        // 每日 AI 買點掃描
        if s.buyScanEnabled, AlertRules.isWeekday(now), hm >= s.buyScanTime, state.lastBuyScanDay != today {
            update { $0.lastBuyScanDay = today }
            await buyScan()
        }
        // 每天自動備份
        if s.autoBackupEnabled, s.lastAutoBackup.map({ !Fmt.calendar.isDateInToday($0) }) ?? true {
            autoBackup()
        }
    }

    // MARK: 提醒

    func checkAlerts(now: Date) async {
        let day = today
        let p = provider
        var events: [AlertEvent] = []
        for item in state.watchlist {
            // 休市日（含國定假日）報價停在上個交易日，略過以免重複提醒
            guard let q = quotes[item.code], Fmt.calendar.isDate(q.time, inSameDayAs: now) else { continue }
            events += AlertRules.priceEvents(item: item, quote: q, evaluation: state.evaluations[item.code])
            if item.holding == .holding {
                let candles = (try? await p.candles(code: item.code, days: 60)) ?? []
                let avg = Indicators.sma(candles.dropLast().map(\.volume), period: 20).last ?? nil
                events += AlertRules.moveEvents(item: item, quote: q, threshold: state.settings.moveThreshold,
                                                avgVolume20: avg, now: now)
            }
        }
        for e in AlertRules.filterFired(events, fired: state.firedAlerts, day: day) {
            update { $0.firedAlerts = ($0.firedAlerts.filter { $0.hasPrefix(day) }) + [e.key(day: day)] }
            await deliver(e, now: now)
        }
    }

    func deliver(_ e: AlertEvent, now: Date) async {
        let s = state.settings
        switch e.kind {
        case .takeProfit:
            // 一定響鈴，並附上 AI「已持有」角度判斷
            let judgement = await holdingJudgement(code: e.code)
            Notifier.shared.notify(title: "🎯 停利提醒", body: e.message + (judgement.map { "\nAI：\($0)" } ?? ""),
                                   ring: true, speak: "\(e.name) 到達停利價" + (judgement.map { "，\($0)" } ?? ""), settings: s)
        case .nearTarget:
            let judgement = await holdingJudgement(code: e.code)
            let ring = judgement.map { $0.contains("減碼") || $0.contains("出場") } ?? false
            Notifier.shared.notify(title: "🎯 接近 AI 目標價", body: e.message + (judgement.map { "\nAI：\($0)" } ?? ""),
                                   ring: ring, speak: "\(e.name) 接近目標價，\(judgement ?? "")", settings: s)
        case .stopLoss:
            Notifier.shared.notify(title: "⚠️ 停損提醒", body: e.message, ring: true,
                                   speak: "\(e.name) 跌破停損價", settings: s)
        case .moveFirst, .moveDouble, .volumeSpike:
            // 不額外花 AI 額度：使用已存在的新聞摘要
            let line = AlertRules.relatedNewsLine(state.news, code: e.code, now: now)
            Notifier.shared.notify(title: e.message, body: line, ring: true,
                                   speak: "\(e.name) 盤中異動", settings: s)
        }
    }

    /// 以「已持有」角度快速判斷（AI 失敗時用規則）
    func holdingJudgement(code: String) async -> String? {
        let detail = await loadDetail(code: code)
        guard let report = Scoring.report(candles: detail.candles, news: detail.news, chip: detail.chip) else { return nil }
        if canUseAI(background: true), let ai {
            let ctx = ContextBuilder.stock(detail: detail, report: report, thermometer: nil, evaluation: nil, holding: .holding)
            if let e = try? await ai.evaluate(context: ctx, holding: .holding, price: report.close) {
                countAI()
                return e.verdict
            }
        }
        return RuleBasedEvaluation.evaluate(report: report, holding: .holding, thermometer: nil).verdict
    }

    // MARK: AI 評估

    func evaluate(detail: StockDetailData, holding: HoldingState) {
        let code = detail.info.code
        setHolding(code, holding)
        runTask("AI 分析並評估") { [weak self] in
            guard let self else { return }
            self.step("分析這檔還沒看過的新聞…")
            await self.classifyPendingNews(background: false, codes: [code])
            let news = self.newsFor(code: code)
            guard let report = Scoring.report(candles: detail.candles, news: news, chip: detail.chip) else {
                throw AppError.noData("K 線資料不足")
            }
            let thermo = Thermometer.reading(candles: detail.candles, chip: detail.chip, news: news)
            let eval: AIEvaluation
            if self.canUseAI(background: false), let ai = self.ai {
                self.step("結合技術面、籌碼與財報給結論…")
                var d = detail
                d.news = news
                let ctx = ContextBuilder.stock(detail: d, report: report, thermometer: thermo, evaluation: nil, holding: holding)
                eval = try await ai.evaluate(context: ctx, holding: holding, price: detail.quote?.price ?? report.close)
                self.countAI()
            } else {
                self.step("未設定 AI 金鑰，改用規則推算…")
                eval = RuleBasedEvaluation.evaluate(report: report, holding: holding, thermometer: thermo)
            }
            self.update { $0.evaluations[code] = eval }
            self.scoreCache[code] = report
        }
    }

    // MARK: 對話

    func ask(detail: StockDetailData, question: String) {
        let code = detail.info.code
        guard let ai else { showToast(AppError.missingAIKey.localizedDescription); return }
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        let history = state.chats[code] ?? []
        update { $0.chats[code, default: []].append(ChatMessage(role: .user, text: q)) }
        runTask("問 AI") { [weak self] in
            guard let self else { return }
            self.step("AI 參考 K 線、評分、財報與近 7 天消息作答…")
            let report = Scoring.report(candles: detail.candles, news: self.newsFor(code: code), chip: detail.chip)
            let ctx = ContextBuilder.stock(detail: detail, report: report, thermometer: nil,
                                           evaluation: self.state.evaluations[code], holding: self.holding(of: code))
            let answer = try await ai.chat(context: ctx, history: history, question: q)
            self.countAI()
            self.update { $0.chats[code, default: []].append(ChatMessage(role: .model, text: answer)) }
        }
    }

    func clearChat(_ code: String) { update { $0.chats[code] = [] } }

    // MARK: 財報解讀

    func interpretFinancials(detail: StockDetailData) {
        guard let ai, let f = detail.fundamentals else { showToast(AppError.missingAIKey.localizedDescription); return }
        runTask("AI 財報解讀") { [weak self] in
            guard let self else { return }
            self.step("AI 讀財報並上網查法說會與法人預估…")
            let ctx = ContextBuilder.fundamentals(f, price: detail.quote?.price ?? detail.candles.last?.close)
            let text = try await ai.interpretFinancials(context: ctx, name: "\(detail.info.name)（\(detail.info.code)）")
            self.countAI()
            self.update { $0.financialAI[detail.info.code] = text }
        }
    }

    // MARK: 簡報

    func generateBriefing(background: Bool) async {
        guard canUseAI(background: background), let ai else {
            if !background { showToast(AppError.missingAIKey.localizedDescription) }
            return
        }
        do {
            let ctx = ContextBuilder.briefing(news: state.news, watchlist: state.watchlist, quotes: quotes, scores: scoreCache)
            let text = try await ai.briefing(context: ctx)
            countAI()
            update { $0.briefings.insert(DailyBriefing(createdAt: Date(), content: text), at: 0); $0.briefings = Array($0.briefings.prefix(14)) }
            if background {
                Notifier.shared.notify(title: "📰 今日 AI 簡報已產生", body: String(text.prefix(120)), ring: false, speak: nil, settings: state.settings)
            }
        } catch {
            if case AppError.aiQuota = error { pauseAI() }
            Log.ai.error("簡報產生失敗：\(error.localizedDescription, privacy: .public)")
            if !background { showToast(error.localizedDescription) }
        }
    }

    func briefingNow() {
        runTask("產生每日 AI 簡報") { [weak self] in
            self?.step("整理過去 24 小時情報…")
            await self?.refreshNews(background: false)
            self?.step("AI 撰寫簡報…")
            await self?.generateBriefing(background: false)
        }
    }

    // MARK: AI 選股

    func startScreening(sector: SectorFilter, period: ScreenPeriod, count: Int) {
        runTask("AI 選股") { [weak self] in
            guard let self else { return }
            let result = try await self.screen(sector: sector, period: period, count: count) { self.step($0) }
            self.update { $0.screenResults[PersistedState.screenKey(sector, period)] = result }
        }
    }

    /// 兩階段選股：規則篩選 → 前段班深入資料 → AI 挑選（無 AI 時以規則排名）
    func screen(sector: SectorFilter, period: ScreenPeriod, count: Int,
                step: @escaping (String) -> Void) async throws -> ScreenResult {
        let p = provider
        step("下載全市場資料（上市＋上櫃）…")
        let all = try await p.marketSnapshot()
        let pool = ScreenerRules.liquid(all).filter { sector.matches(industry: $0.industry) }
        guard !pool.isEmpty else { throw AppError.noData("此類股沒有符合流動性條件的股票") }
        let firstStage = pool.map { ($0, ScreenerRules.firstStageScore($0, period: period)) }
            .sorted { $0.1 > $1.1 }.prefix(max(count * 3, 12))
        var scored: [(row: MarketRow, score: Double, notes: [String], deep: DeepData)] = []
        for (i, (row, score)) in firstStage.enumerated() {
            try Task.checkCancellation()
            step("前段班深入檢查 \(i + 1)/\(firstStage.count)：\(row.name)")
            var deep = DeepData()
            switch period {
            case .long:
                if let f = try? await p.fundamentals(code: row.code) {
                    deep.annualEPS = f.annualEPS.keys.sorted().suffix(5).map { f.annualEPS[$0]! }
                    if deep.annualEPS.isEmpty { deep.annualEPS = f.quarters.suffix(4).map(\.eps) }
                    deep.debtRatio = f.health.debtRatio
                    deep.grossMargin = f.quarters.last?.grossMargin
                }
            case .mid, .short:
                deep.candles = (try? await p.candles(code: row.code, days: 150)) ?? []
                if period == .short {
                    deep.newsTitles = newsFor(code: row.code).prefix(3).map(\.title)
                }
            }
            let adj = ScreenerRules.secondStageAdjust(row, deep: deep, period: period)
            scored.append((row, score + adj.delta, adj.notes, deep))
        }
        scored.sort { $0.score > $1.score }
        let finalists = Array(scored.prefix(count * 2))

        if canUseAI(background: false), let ai {
            step("AI 從篩選名單挑選標的（可上網查產業動態）…")
            let list = finalists.map { "\($0.row.code) \($0.row.name)：\(ScreenerRules.keyData($0.row, deep: $0.deep))；\($0.notes.joined(separator: "、"))" }
                .joined(separator: "\n")
            let (overview, picks) = try await ai.pickStocks(sector: sector, period: period, count: count, candidates: list)
            countAI()
            let allowed = Dictionary(finalists.map { ($0.row.code, $0) }, uniquingKeysWith: { a, _ in a })
            let result = picks.compactMap { d -> (String, [String: Any])? in
                guard let c = d.string("code"), allowed[c] != nil else { return nil }
                return (c, d)
            }.prefix(count).enumerated().map { i, pair -> ScreenPick in
                let f = allowed[pair.0]!
                return ScreenPick(rank: i + 1, code: f.row.code, name: f.row.name, industry: f.row.industry,
                                  position: pair.1.string("position") ?? "觀察", reason: pair.1.string("reason") ?? "",
                                  risk: pair.1.string("risk") ?? "", watch: pair.1.string("watch") ?? "",
                                  keyData: ScreenerRules.keyData(f.row, deep: f.deep))
            }
            return ScreenResult(sector: sector, period: period, createdAt: Date(), overview: overview, picks: Array(result))
        }
        // 規則排名（無 AI）
        let picks = finalists.prefix(count).enumerated().map { i, f in
            ScreenPick(rank: i + 1, code: f.row.code, name: f.row.name, industry: f.row.industry,
                       position: period == .long ? "核心持股" : (period == .mid ? "成長股" : "強勢突破"),
                       reason: f.notes.isEmpty ? "規則篩選分數 \(Fmt.num(f.score, digits: 1))" : f.notes.joined(separator: "；"),
                       risk: "（規則推算，未使用 AI）請自行查證產業與個股風險",
                       watch: "按「K線分析」做一次完整評估",
                       keyData: ScreenerRules.keyData(f.row, deep: f.deep))
        }
        return ScreenResult(sector: sector, period: period, createdAt: Date(),
                            overview: "未設定 AI 金鑰，以下為規則篩選排名（\(pool.count) 檔中挑出）。", picks: Array(picks))
    }

    // MARK: 每日買點掃描

    func buyScan() async {
        let s = state.settings
        var hits: [String] = []
        for period in s.buyScanPeriods.sorted(by: { $0.rawValue < $1.rawValue }) {
            guard let result = try? await screen(sector: s.buyScanSector, period: period, count: 3, step: { _ in }) else { continue }
            update { $0.screenResults[PersistedState.screenKey(s.buyScanSector, period)] = result }
            for pick in result.picks {
                let detail = await loadDetail(code: pick.code)
                guard let report = Scoring.report(candles: detail.candles, news: detail.news, chip: detail.chip) else { continue }
                var eval = RuleBasedEvaluation.evaluate(report: report, holding: .notHolding, thermometer: nil)
                if canUseAI(background: true), let ai {
                    let ctx = ContextBuilder.stock(detail: detail, report: report, thermometer: nil, evaluation: nil, holding: .notHolding)
                    if let e = try? await ai.evaluate(context: ctx, holding: .notHolding, price: report.close) { eval = e; countAI() }
                }
                update { $0.evaluations[pick.code] = eval }
                if s.buyScanThreshold.accepts(eval.verdict) {
                    let range = [eval.buyLow, eval.buyHigh].compactMap { $0 }.map(Fmt.price).joined(separator: "～")
                    let line = "【\(period.rawValue)】\(pick.name) \(pick.code) \(eval.verdict)｜買進 \(range)｜停損 \(eval.stopLoss.map(Fmt.price) ?? "-")｜目標 \(eval.target.map(Fmt.price) ?? "-")"
                    hits.append(line)
                }
            }
        }
        if hits.isEmpty {
            Notifier.shared.notify(title: "每日 AI 買點掃描", body: "今日沒有達到門檻的標的，先觀望。", ring: false, speak: nil, settings: s)
        } else {
            Notifier.shared.notify(title: "🟢 買進提醒（\(hits.count) 檔）", body: hits.joined(separator: "\n"), ring: true,
                                   speak: "買點掃描找到 \(hits.count) 檔標的", settings: s)
        }
    }

    func buyScanNow() {
        runTask("立刻掃描一次") { [weak self] in
            self?.step("自動選股並逐檔評估…")
            await self?.buyScan()
        }
    }

    // MARK: 備份與還原

    func makeBackup() throws -> Data {
        let s = state.settings
        let payload = BackupPayload(state: state,
                                    geminiKey: s.includeKeysInBackup ? geminiKey : nil,
                                    finMindToken: s.includeKeysInBackup ? finMindToken : nil)
        return try BackupService.encode(payload, password: backupPassword)
    }

    func autoBackup() {
        do {
            let url = try BackupService.writeAutoBackup(try makeBackup())
            update { $0.settings.lastAutoBackup = Date() }
            showToast("已自動備份：\(url.lastPathComponent)")
        } catch {
            Log.app.error("自動備份失敗：\(error.localizedDescription, privacy: .public)")
            showToast(AppError.backup(error.localizedDescription).localizedDescription)
        }
    }

    func restore(from data: Data, password: String?) throws {
        let payload = try BackupService.decode(data, password: password)
        state = payload.state
        if let k = payload.geminiKey { geminiKey = k; KeychainStore.set(.geminiKey, k) }
        if let t = payload.finMindToken { finMindToken = t; KeychainStore.set(.finMindToken, t) }
        save()
        showToast("還原完成！背景更新與提醒已重新排程")
        Task { await refreshQuotes(); await refreshScores() }
    }
}

/// 備份密碼存在鑰匙圈
enum KeychainStoreExtra {
    static var backupPassword: String? {
        get { KeychainStore.getRaw("backupPassword") }
        set { KeychainStore.setRaw("backupPassword", newValue) }
    }
}

extension KeychainStore {
    static func getRaw(_ account: String) -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: account, kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func setRaw(_ account: String, _ value: String?) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                   kSecAttrAccount as String: account]
        SecItemDelete(base as CFDictionary)
        guard let value, !value.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        SecItemAdd(add as CFDictionary, nil)
    }
}
