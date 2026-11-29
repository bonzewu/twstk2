import Foundation

/// 未來獲利預估（規則推算）
struct EPSForecast: Equatable {
    let label: String
    let low: Double
    let mid: Double
    let high: Double
    let note: String
}

enum EarningsForecast {

    /// 解析 "2026Q3" → (2026, 3)
    static func parseQuarter(_ q: String) -> (year: Int, q: Int)? {
        let parts = q.split(separator: "Q")
        guard parts.count == 2, let y = Int(parts[0]), let n = Int(parts[1]) else { return nil }
        return (y, n)
    }

    static func next(_ y: Int, _ q: Int) -> (Int, Int) { q == 4 ? (y + 1, 1) : (y, q + 1) }

    static func months(ofQuarter q: Int) -> [Int] { [(q - 1) * 3 + 1, (q - 1) * 3 + 2, (q - 1) * 3 + 3] }

    /// 估算某一季營收：已公布月份直接加總，其餘用最近 3 個月平均補
    static func estimateQuarterRevenue(year: Int, quarter: Int, revenues: [MonthRevenue]) -> (value: Double, published: [Int]) {
        let recent = revenues.sorted { ($0.year, $0.month) < ($1.year, $1.month) }.suffix(3)
        let avg = recent.isEmpty ? 0 : recent.map(\.revenue).reduce(0, +) / Double(recent.count)
        var total = 0.0
        var published: [Int] = []
        for m in months(ofQuarter: quarter) {
            if let r = revenues.first(where: { $0.year == year && $0.month == m }) {
                total += r.revenue
                published.append(m)
            } else {
                total += avg
            }
        }
        return (total, published)
    }

    /// 推算下一季與今年全年 EPS 區間
    static func forecast(quarters: [QuarterReport], revenues: [MonthRevenue], price: Double?) -> [EPSForecast] {
        let sorted = quarters.sorted { $0.quarter < $1.quarter }
        guard let latest = sorted.last, latest.eps != 0, latest.netIncome != 0,
              let lp = parseQuarter(latest.quarter), !revenues.isEmpty else { return [] }
        let (ly, lq) = (lp.year, lp.q)
        let last4 = sorted.suffix(4).filter { $0.revenue > 0 }
        let margins = last4.map { $0.netIncome / $0.revenue }
        guard let minM = margins.min(), let maxM = margins.max() else { return [] }
        let avgM = margins.reduce(0, +) / Double(margins.count)
        // 以最新一季推算流通股數
        let shares = latest.netIncome / latest.eps

        let (ny, nq) = next(ly, lq)
        let est = estimateQuarterRevenue(year: ny, quarter: nq, revenues: revenues)
        let qLow = est.value * minM / shares
        let qMid = est.value * avgM / shares
        let qHigh = est.value * maxM / shares
        let publishedText = est.published.isEmpty ? "尚未公布本季月營收，以近 3 月平均推估"
            : "已公布 \(est.published.map { "\($0)月" }.joined(separator: "、")) 營收，其餘月份以平均值推估"
        var result = [EPSForecast(
            label: "\(ny)Q\(nq)（下一季財報）",
            low: qLow, mid: qMid, high: qHigh,
            note: "預估營收 \(Fmt.bigMoney(est.value))；\(publishedText)；淨利率取近 \(margins.count) 季 最低 \(Fmt.pct(minM * 100)) / 平均 \(Fmt.pct(avgM * 100)) / 最高 \(Fmt.pct(maxM * 100))"
        )]

        // 全年：已公布季別 EPS ＋ 剩餘季別預估
        let year = ny
        let reportedThisYear = sorted.filter { parseQuarter($0.quarter)?.year == year }
        let reportedEPS = reportedThisYear.map(\.eps).reduce(0, +)
        var yLow = reportedEPS, yMid = reportedEPS, yHigh = reportedEPS
        var yearRevenue = reportedThisYear.map(\.revenue).reduce(0, +)
        for q in nq...4 {
            let r = estimateQuarterRevenue(year: year, quarter: q, revenues: revenues).value
            yearRevenue += r
            yLow += r * minM / shares
            yMid += r * avgM / shares
            yHigh += r * maxM / shares
        }
        var note = "預估營收 \(Fmt.bigMoney(yearRevenue))；已公布 \(reportedThisYear.count) 季 EPS \(Fmt.num(reportedEPS)) ＋ 其餘季別預估"
        if let price, yMid > 0 {
            note = String(format: "以目前股價 %@ 計算，預估本益比約 %.1f 倍\n", Fmt.price(price), price / yMid) + note
        }
        result.append(EPSForecast(label: "\(year) 全年", low: yLow, mid: yMid, high: yHigh, note: note))
        return result
    }

    /// 近四季 EPS 加總
    static func trailingEPS(_ quarters: [QuarterReport]) -> Double? {
        let last4 = quarters.sorted { $0.quarter < $1.quarter }.suffix(4)
        return last4.count == 4 ? last4.map(\.eps).reduce(0, +) : nil
    }

    /// ROE（近四季淨利 ÷ 股東權益）
    static func roe(_ quarters: [QuarterReport], equity: Double?) -> Double? {
        guard let equity, equity > 0 else { return nil }
        let last4 = quarters.sorted { $0.quarter < $1.quarter }.suffix(4)
        guard last4.count == 4 else { return nil }
        return last4.map(\.netIncome).reduce(0, +) / equity * 100
    }
}
