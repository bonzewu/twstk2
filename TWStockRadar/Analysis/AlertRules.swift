import Foundation

/// 提醒事件
struct AlertEvent: Equatable {
    enum Kind: String { case takeProfit, nearTarget, stopLoss, moveFirst, moveDouble, volumeSpike }
    let kind: Kind
    let code: String
    let name: String
    let price: Double
    let message: String

    /// 同一檔同一種提醒一天一次的鍵
    func key(day: String) -> String { "\(day)|\(code)|\(kind.rawValue)" }
}

/// 提醒判斷規則（純函式）
enum AlertRules {

    /// 是否為台股盤中（週一～五 09:00～13:35，台北時間；未排除國定假日）
    static func isTradingTime(_ date: Date) -> Bool {
        let cal = Fmt.calendar
        let wd = cal.component(.weekday, from: date)
        guard wd != 1 && wd != 7 else { return false }
        let mins = cal.component(.hour, from: date) * 60 + cal.component(.minute, from: date)
        return mins >= 9 * 60 && mins <= 13 * 60 + 35
    }

    static func isWeekday(_ date: Date) -> Bool {
        let wd = Fmt.calendar.component(.weekday, from: date)
        return wd != 1 && wd != 7
    }

    /// 智慧排程：平日 07:00～24:00 照設定頻率，深夜與週末約 90 分鐘一次
    static func refreshInterval(setting: Int, at date: Date) -> Int {
        let hour = Fmt.calendar.component(.hour, from: date)
        return isWeekday(date) && hour >= 7 ? setting : 90
    }

    /// 已開盤分鐘比例（推估全日量用），盤中 270 分鐘
    static func sessionFraction(_ date: Date) -> Double {
        let cal = Fmt.calendar
        let mins = Double(cal.component(.hour, from: date) * 60 + cal.component(.minute, from: date)) - 540
        return min(max(mins / 270, 0.05), 1)
    }

    /// 停利／停損／接近 AI 目標價
    static func priceEvents(item: WatchItem, quote: Quote, evaluation: AIEvaluation?) -> [AlertEvent] {
        var events: [AlertEvent] = []
        let p = quote.price
        let tp = item.alert.takeProfit ?? (item.alert.useAIPrices ? evaluation?.target : nil)
        let sl = item.alert.stopLoss ?? (item.alert.useAIPrices ? evaluation?.stopLoss : nil)
        if let tp, p >= tp {
            events.append(.init(kind: .takeProfit, code: item.code, name: item.name, price: p,
                                message: "\(item.name) \(item.code) 到達停利價 \(Fmt.price(tp))（現價 \(Fmt.price(p))）"))
        } else if item.alert.takeProfit != nil, let target = evaluation?.target, p >= target * 0.98 {
            // 使用者自訂停利價時，另外監控「接近 AI 目標價」
            events.append(.init(kind: .nearTarget, code: item.code, name: item.name, price: p,
                                message: "\(item.name) \(item.code) 接近 AI 目標價 \(Fmt.price(target))"))
        }
        if let sl, p <= sl {
            events.append(.init(kind: .stopLoss, code: item.code, name: item.name, price: p,
                                message: "\(item.name) \(item.code) 跌破停損價 \(Fmt.price(sl))（現價 \(Fmt.price(p))）"))
        }
        return events
    }

    /// 盤中持股異動：漲跌幅第一次超過門檻、擴大到 2 倍、爆量
    static func moveEvents(item: WatchItem, quote: Quote, threshold: Double, avgVolume20: Double?,
                           now: Date) -> [AlertEvent] {
        guard item.holding == .holding else { return [] }
        var events: [AlertEvent] = []
        let chg = quote.changePercent
        let arrow = chg >= 0 ? "📈" : "📉"
        var volText = ""
        if let avg = avgVolume20, avg > 0 {
            let projected = quote.volume / sessionFraction(now)
            let ratio = projected / avg
            volText = String(format: "（預估量 %.1f 倍）", ratio)
            if ratio >= 2 && abs(chg) >= 1 {
                events.append(.init(kind: .volumeSpike, code: item.code, name: item.name, price: quote.price,
                                    message: "\(arrow) 持股爆量｜\(item.name) \(item.code) \(Fmt.signedPct(chg))\(volText)"))
            }
        }
        if abs(chg) >= threshold * 2 {
            events.append(.init(kind: .moveDouble, code: item.code, name: item.name, price: quote.price,
                                message: "\(arrow) 持股異動擴大｜\(item.name) \(item.code) \(Fmt.signedPct(chg))\(volText)"))
        } else if abs(chg) >= threshold {
            events.append(.init(kind: .moveFirst, code: item.code, name: item.name, price: quote.price,
                                message: "\(arrow) 持股異動｜\(item.name) \(item.code) \(Fmt.signedPct(chg))\(volText)"))
        }
        return events
    }

    /// 過濾今日已發出的提醒；持股異動每檔一天最多 3 次
    static func filterFired(_ events: [AlertEvent], fired: [String], day: String) -> [AlertEvent] {
        let moveKinds: Set<AlertEvent.Kind> = [.moveFirst, .moveDouble, .volumeSpike]
        var moveCount: [String: Int] = [:]
        for k in fired where k.hasPrefix(day) {
            let p = k.split(separator: "|")
            if p.count == 3, let kind = AlertEvent.Kind(rawValue: String(p[2])), moveKinds.contains(kind) {
                moveCount[String(p[1]), default: 0] += 1
            }
        }
        var result: [AlertEvent] = []
        for e in events where !fired.contains(e.key(day: day)) {
            if moveKinds.contains(e.kind) {
                guard moveCount[e.code, default: 0] < 3 else { continue }
                moveCount[e.code, default: 0] += 1
            }
            result.append(e)
        }
        return result
    }

    /// 相關新聞一句話（近 24 小時），沒有就提示大盤連動
    static func relatedNewsLine(_ news: [NewsItem], code: String, now: Date) -> String {
        let recent = news.filter { $0.stockCode == code && $0.date >= now.addingTimeInterval(-86400) }
            .sorted { $0.importance > $1.importance || ($0.importance == $1.importance && $0.date > $1.date) }
        guard let top = recent.first else { return "近 24 小時沒有相關新聞，可能是大盤或產業連動" }
        let text = top.summary?.isEmpty == false ? top.summary! : top.title
        var tags = [top.tag.rawValue]
        if top.sentiment != .neutral { tags.append(top.sentiment.rawValue) }
        return "相關：\(text)【\(tags.joined(separator: "・"))】"
    }
}
