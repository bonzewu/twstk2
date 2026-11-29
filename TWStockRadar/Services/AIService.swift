import Foundation

/// AI 分析功能：所有提示詞與結果解析集中於此
struct AIService {
    let client: GeminiClient

    static let systemPrompt = """
    你是台灣股市研究助理，使用繁體中文（台灣用語）回答，不使用簡體字或中國大陸用語。
    只根據提供的資料與可查證的公開資訊分析；資料裡沒有的內容若上網查到，要註明「（上網查得）」並附來源。
    技術指標與 AI 判斷都可能出錯，結論只供參考、不構成投資建議。市場信心溫度過熱時要提醒追高風險，但溫度不能單獨當買賣理由。
    """

    // MARK: 情報分類

    struct NewsVerdict { let id: String; let importance: Importance; let sentiment: Sentiment; let tag: VerifyTag; let summary: String }

    func classify(_ items: [NewsItem]) async throws -> [NewsVerdict] {
        guard !items.isEmpty else { return [] }
        let list = items.map { "{\"id\":\"\($0.id)\",\"股票\":\"\($0.stockCode)\",\"標題\":\"\($0.title)\",\"來源\":\"\($0.source)\",\"同事件報導數\":\($0.duplicateCount + 1)}" }
            .joined(separator: "\n")
        let prompt = """
        請逐則判斷下列台股新聞，輸出 JSON 陣列，每則：
        {"id":原 id,"importance":"高|中|低","sentiment":"利多|利空|中性","tag":"官方|多方報導|未證實|傳聞","summary":"一句話摘要（30 字內）"}
        判斷原則：公開資訊觀測站或公司公告為「官方」；兩家以上媒體報導為「多方報導」；標題含「傳出、據悉」為「傳聞」；其他為「未證實」。
        只輸出 JSON。
        \(list)
        """
        let resp = try await client.ask(prompt, system: Self.systemPrompt)
        guard let arr = GeminiClient.extractJSON(resp.text) as? [[String: Any]] else {
            throw AppError.aiFailed("無法解析情報分類結果")
        }
        return arr.compactMap { d in
            guard let id = d.string("id") else { return nil }
            return NewsVerdict(id: id,
                               importance: Importance(rawValue: d.string("importance") ?? "") ?? .low,
                               sentiment: Sentiment(rawValue: d.string("sentiment") ?? "") ?? .neutral,
                               tag: VerifyTag(rawValue: d.string("tag") ?? "") ?? .unverified,
                               summary: d.string("summary") ?? "")
        }
    }

    // MARK: 單則深入分析

    func deepAnalyze(_ item: NewsItem, stockName: String?) async throws -> String {
        let prompt = """
        請深入分析這則新聞對\(stockName ?? "相關個股與台股")的影響：
        標題：\(item.title)
        來源：\(item.source)（目前標籤：\(item.tag.rawValue)）
        時間：\(Fmt.shortTime(item.date))
        連結：\(item.link)

        請分段說明：1. 事件重點 2. 影響（利多／利空、短期或長期）3. 可信度（是否有官方或多方證實）4. 後續觀察重點。
        """
        let r = try await client.ask(prompt, system: Self.systemPrompt, useSearch: true)
        return Self.appendSources(r)
    }

    // MARK: 適不適合買

    func evaluate(context: String, holding: HoldingState, price: Double) async throws -> AIEvaluation {
        let verdicts = holding == .notHolding
            ? "適合買進／可分批布局／等回檔再買／觀望／不建議買進"
            : "可加碼／續抱／續抱但設好停損／建議減碼／建議出場"
        let prompt = """
        使用者目前「\(holding.rawValue)」這檔股票。請結合以下技術面、籌碼面、消息面、財報與市場信心溫度，評估現在適不適合買。
        \(context)

        只輸出 JSON：
        {"verdict":"從【\(verdicts)】擇一","confidence":"高|中|低","horizon":"短線（數天）|波段（數週）|中長線（數月以上）",
         "summary":"兩三句結論","buyLow":數字,"buyHigh":數字,"stopLoss":數字,"target":數字,
         "technical":"技術面判讀","news":"消息面判讀","reasons":["支持理由"],"risks":["風險"],"changeConditions":"什麼情況結論會改變"}
        """
        let r = try await client.ask(prompt, system: Self.systemPrompt)
        guard let d = GeminiClient.extractJSON(r.text) as? [String: Any] else {
            throw AppError.aiFailed("無法解析評估結果")
        }
        return AIEvaluation(
            verdict: d.string("verdict") ?? "觀望", confidence: d.string("confidence") ?? "低",
            horizon: d.string("horizon") ?? "波段（數週）", summary: d.string("summary") ?? "",
            buyLow: d.double("buyLow"), buyHigh: d.double("buyHigh"), stopLoss: d.double("stopLoss"),
            target: d.double("target"), technical: d.string("technical") ?? "", news: d.string("news") ?? "",
            reasons: d["reasons"] as? [String] ?? [], risks: d["risks"] as? [String] ?? [],
            changeConditions: d.string("changeConditions") ?? "", holding: holding,
            evaluatedAt: Date(), priceAtEvaluation: price)
    }

    // MARK: 個股對話

    func chat(context: String, history: [ChatMessage], question: String) async throws -> String {
        var turns = [GeminiClient.Turn(role: "user", text: "以下是這檔股票的最新資料，之後的問題請以此為準：\n\(context)"),
                     GeminiClient.Turn(role: "model", text: "好的，我已讀取資料，請發問。")]
        turns += history.suffix(20).map { GeminiClient.Turn(role: $0.role == .user ? "user" : "model", text: $0.text) }
        turns.append(.init(role: "user", text: question))
        let r = try await client.generate(system: Self.systemPrompt, turns: turns, useSearch: true)
        return Self.appendSources(r)
    }

    // MARK: AI 財報解讀

    func interpretFinancials(context: String, name: String) async throws -> String {
        let prompt = """
        請解讀\(name)的財報數字，並上網查詢最新法說會指引與法人對今年、明年 EPS 的預估，
        推算合理價區間並和目前股價比較。資料：
        \(context)
        分段：1. 獲利重點 2. 法說會指引（上網查得）3. 法人 EPS 預估（上網查得）4. 合理價區間與目前股價比較 5. 風險。
        """
        let r = try await client.ask(prompt, system: Self.systemPrompt, useSearch: true)
        return Self.appendSources(r)
    }

    // MARK: AI 選股

    func pickStocks(sector: SectorFilter, period: ScreenPeriod, count: Int, candidates: String) async throws -> (String, [[String: Any]]) {
        let prompt = """
        類股：\(sector.rawValue)；期間：\(period.detail)；請挑 \(count) 檔。
        可上網查詢產業最新動態，但「只能」從下列已篩選名單中挑選：
        \(candidates)

        只輸出 JSON：
        {"overview":"產業觀點兩三句","picks":[{"code":"代號","position":"核心持股|成長股|存股配息|強勢突破|轉機股|波段操作",
          "reason":"選它的理由","risk":"風險","watch":"觀察或進場條件"}]}
        """
        let r = try await client.ask(prompt, system: Self.systemPrompt, useSearch: true)
        guard let d = GeminiClient.extractJSON(r.text) as? [String: Any],
              let picks = d["picks"] as? [[String: Any]] else { throw AppError.aiFailed("無法解析選股結果") }
        return (d.string("overview") ?? "", picks)
    }

    // MARK: 每日簡報

    func briefing(context: String) async throws -> String {
        let prompt = """
        請根據以下過去 24 小時情報，產生今日台股 AI 簡報，使用 Markdown，依序包含：
        ### 【今日重點】、### 【自選股】（逐檔）、### 【產業與國際】、### 【籌碼營收】、### 【待查證】、### 【明日觀察】。
        \(context)
        """
        let r = try await client.ask(prompt, system: Self.systemPrompt, useSearch: true)
        return "以下為過去 24 小時的市場情報簡報：\n\n" + Self.appendSources(r)
    }

    static func appendSources(_ r: GeminiClient.Response) -> String {
        guard !r.sources.isEmpty else { return r.text }
        let list = r.sources.prefix(6).map { "- [\($0.title)](\($0.url))" }.joined(separator: "\n")
        return r.text + "\n\n**參考來源（上網查得）**\n" + list
    }
}

/// 沒有 AI 金鑰或 AI 失敗時，以規則計分產生評估（純函式）
enum RuleBasedEvaluation {
    static func evaluate(report: ScoreReport, holding: HoldingState, thermometer: ThermometerReading?) -> AIEvaluation {
        let total = report.total
        let price = report.close
        let support = report.support ?? price * 0.95
        let resistance = report.resistance ?? price * 1.05
        let verdict: String
        switch (holding, total) {
        case (.notHolding, 4...): verdict = "可分批布局"
        case (.notHolding, 2...3): verdict = "等回檔再買"
        case (.notHolding, -2...1): verdict = "觀望"
        case (.notHolding, _): verdict = "不建議買進"
        case (.holding, 4...): verdict = "續抱"
        case (.holding, 0...3): verdict = "續抱但設好停損"
        case (.holding, -3 ... -1): verdict = "建議減碼"
        default: verdict = "建議出場"
        }
        var risks = ["技術指標在盤整時常出現假交叉"]
        if let t = thermometer, t.temperature >= 80 { risks.append("市場信心溫度過熱（\(Int(t.temperature))°），留意追高風險") }
        let stop = (support * 0.98 * 10).rounded() / 10
        return AIEvaluation(
            verdict: verdict, confidence: abs(total) >= 4 ? "中" : "低", horizon: "波段（數週）",
            summary: "（規則推算，未使用 AI）" + report.headline,
            buyLow: support, buyHigh: min(price, (support + resistance) / 2), stopLoss: stop, target: resistance,
            technical: report.technicalItems.map { "\($0.pointsLabel) \($0.text)" }.joined(separator: "；"),
            news: report.newsItems.map { "\($0.pointsLabel) \($0.text)" }.joined(separator: "；"),
            reasons: (report.technicalItems + report.chipItems).filter { $0.points > 0 }.map(\.text),
            risks: risks + (report.technicalItems + report.chipItems + report.newsItems).filter { $0.points < 0 }.map(\.text),
            changeConditions: "跌破支撐 \(Fmt.price(support)) 或站上壓力 \(Fmt.price(resistance)) 時重新評估",
            holding: holding, evaluatedAt: Date(), priceAtEvaluation: price)
    }
}
