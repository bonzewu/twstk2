import Foundation

/// 新聞規則分析：去重、查證標籤、關鍵字判斷利多利空（AI 不可用時的後備）
enum NewsAnalysis {

    static let officialSources = ["公開資訊觀測站", "證交所", "臺灣證券交易所", "櫃買中心", "金管會", "MOPS"]
    static let rumorWords = ["傳出", "傳聞", "據悉", "市場傳", "傳將", "消息人士", "傳言", "外傳"]
    static let bullishWords = ["創新高", "成長", "上調", "調升", "買進", "看好", "擴產", "大單", "獲利增", "營收增",
                               "年增", "優於預期", "利多", "漲停", "加碼", "回購", "庫藏股", "量產", "受惠", "強勁"]
    static let bearishWords = ["下修", "調降", "衰退", "虧損", "賣超", "減碼", "利空", "跌停", "重挫", "管制",
                               "罰", "裁員", "停工", "低於預期", "年減", "砍單", "暴跌", "賣壓", "降評"]
    static let highImportanceWords = ["重大訊息", "財報", "法說", "併購", "增資", "減資", "停牌", "下市", "營收"]
    static let mediumImportanceWords = ["外資", "投信", "評級", "目標價", "訂單", "擴廠", "EPS", "出口管制"]

    /// 去掉標題尾端的「 - 媒體名稱」與標點，做比對用
    static func normalize(_ title: String) -> String {
        var t = title
        if let r = t.range(of: " - ", options: .backwards) { t = String(t[..<r.lowerBound]) }
        let drop = CharacterSet.punctuationCharacters.union(.whitespaces).union(.symbols)
        return String(t.unicodeScalars.filter { !drop.contains($0) })
    }

    /// 字元 bigram 集合
    static func bigrams(_ s: String) -> Set<String> {
        let chars = Array(s)
        guard chars.count >= 2 else { return [s] }
        return Set((0..<(chars.count - 1)).map { String(chars[$0...($0 + 1)]) })
    }

    /// Jaccard 相似度
    static func similarity(_ a: String, _ b: String) -> Double {
        let x = bigrams(normalize(a)), y = bigrams(normalize(b))
        let union = x.union(y).count
        return union == 0 ? 0 : Double(x.intersection(y).count) / Double(union)
    }

    /// 依標題相似度分群（同一事件），回傳每則的 eventKey 與同事件數量
    static func cluster(_ items: [NewsItem], threshold: Double = 0.45) -> [NewsItem] {
        var result = items
        var reps: [(key: String, title: String, sources: Set<String>)] = []
        var keyOf = [Int: Int]()
        for (i, item) in items.enumerated() {
            if let j = reps.firstIndex(where: { similarity($0.title, item.title) >= threshold }) {
                reps[j].sources.insert(item.source)
                keyOf[i] = j
            } else {
                reps.append((item.id, item.title, [item.source]))
                keyOf[i] = reps.count - 1
            }
        }
        for i in result.indices {
            let rep = reps[keyOf[i]!]
            result[i].eventKey = rep.key
            result[i].duplicateCount = items.indices.filter { keyOf[$0] == keyOf[i] }.count - 1
            // 規則查證（AI 可覆寫）
            if !result[i].aiAnalyzed {
                result[i].tag = verifyTag(title: result[i].title, source: result[i].source, sourceCount: rep.sources.count)
            }
        }
        return result
    }

    static func verifyTag(title: String, source: String, sourceCount: Int) -> VerifyTag {
        if officialSources.contains(where: { source.contains($0) }) || title.hasPrefix("公告") { return .official }
        if rumorWords.contains(where: { title.contains($0) }) { return .rumor }
        if sourceCount >= 2 { return .multiSource }
        return .unverified
    }

    static func sentiment(_ title: String) -> Sentiment {
        let bull = bullishWords.filter { title.contains($0) }.count
        let bear = bearishWords.filter { title.contains($0) }.count
        if bull > bear { return .bullish }
        if bear > bull { return .bearish }
        return .neutral
    }

    static func importance(_ title: String) -> Importance {
        if highImportanceWords.contains(where: { title.contains($0) }) { return .high }
        if mediumImportanceWords.contains(where: { title.contains($0) }) { return .medium }
        return .low
    }

    /// 對尚未經 AI 分析的新聞套用規則判斷
    static func applyRules(_ items: [NewsItem]) -> [NewsItem] {
        cluster(items.map { item in
            guard !item.aiAnalyzed else { return item }
            var n = item
            n.sentiment = sentiment(item.title)
            n.importance = importance(item.title)
            return n
        })
    }

    /// 過濾封鎖來源
    static func filterBlocked(_ items: [NewsItem], blocked: [String]) -> [NewsItem] {
        items.filter { item in !blocked.contains { !$0.isEmpty && item.source.contains($0) } }
    }

    /// 列表顯示用標籤，例如「[中｜多方報導｜利多]」
    static func label(_ n: NewsItem) -> String {
        var parts = [n.importance.rawValue, n.tag.rawValue]
        if n.sentiment != .neutral { parts.append(n.sentiment.rawValue) }
        return "[" + parts.joined(separator: "｜") + "]"
    }
}
