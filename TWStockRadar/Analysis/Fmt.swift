import Foundation

/// 數字與日期格式化工具（台灣慣用格式）
enum Fmt {
    static func price(_ v: Double) -> String { String(format: "%.2f", v) }
    static func num(_ v: Double, digits: Int = 2) -> String { String(format: "%.\(digits)f", v) }
    static func pct(_ v: Double, digits: Int = 1) -> String { String(format: "%.\(digits)f%%", v) }
    static func signedPct(_ v: Double) -> String { String(format: "%@%.2f%%", v >= 0 ? "+" : "", v) }

    /// 張數，含千分位
    static func lots(_ v: Double) -> String {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US")
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        return (f.string(from: NSNumber(value: v)) ?? "\(Int(v))") + " 張"
    }

    /// 大金額：兆／億／萬
    static func bigMoney(_ v: Double) -> String {
        let a = abs(v)
        if a >= 1e12 { return String(format: "%.2f兆", v / 1e12) }
        if a >= 1e8 {
            let f = NumberFormatter()
            f.locale = Locale(identifier: "en_US")
            f.numberStyle = .decimal
            f.minimumFractionDigits = 1
            f.maximumFractionDigits = 1
            return (f.string(from: NSNumber(value: v / 1e8)) ?? "") + "億"
        }
        if a >= 1e4 { return String(format: "%.0f萬", v / 1e4) }
        return String(format: "%.0f", v)
    }

    static let taipei = TimeZone(identifier: "Asia/Taipei")!

    static func dateFormatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_Hant_TW")
        f.timeZone = taipei
        f.dateFormat = format
        return f
    }

    static let ymd = dateFormatter("yyyy-MM-dd")
    static let mdhm = dateFormatter("MM/dd HH:mm")
    static let hm = dateFormatter("HH:mm")

    static func shortTime(_ d: Date) -> String { mdhm.string(from: d) }

    /// 台北時區日曆
    static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = taipei
        return c
    }
}
