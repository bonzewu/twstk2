import Foundation

/// 使用者設定（編號對應設定頁 ①～⑥）
struct AppSettings: Codable, Equatable {
    // ① AI
    var geminiModel = "gemini-flash-latest"
    // ② 資料來源
    var demoMode = false
    var blockedSources: [String] = []
    // ③ 情報更新與 AI 額度
    var refreshMinutes = 30
    var saveQuotaMode = true
    /// 背景每日 AI 上限，0 代表不限
    var dailyAICap = 40
    // ④ 每日簡報
    var briefingEnabled = true
    var briefingTime = "08:00"
    // ⑤ 提醒
    var buyScanEnabled = false
    var buyScanTime = "09:30"
    var buyScanSector: SectorFilter = .electronicsAll
    var buyScanPeriods: Set<ScreenPeriod> = [.mid]
    var buyScanThreshold: BuyThreshold = .normal
    var moveThreshold: Double = 3
    var alarmStyle: AlarmStyle = .alarm
    var voiceEnabled = true
    // ⑥ 備份
    var includeKeysInBackup = false
    var autoBackupEnabled = true
    var lastAutoBackup: Date?
    // AI 選股
    var screenCount = 5

    static let buyScanTimes = ["09:30", "11:00", "12:45", "14:00", "20:00"]
    static let refreshOptions = [15, 30, 60]
    static let aiCapOptions = [20, 40, 80, 0]
    static let moveOptions: [Double] = [2, 3, 5, 7]

    enum AlarmStyle: String, Codable, CaseIterable { case alarm = "鬧鐘鈴聲", normal = "一般通知音" }

    enum BuyThreshold: String, Codable, CaseIterable {
        case strict = "僅「適合買進」"
        case normal = "「適合買進」或「可分批布局」"
        case loose = "含「等回檔再買」"

        func accepts(_ verdict: String) -> Bool {
            switch self {
            case .strict: return verdict == "適合買進"
            case .normal: return ["適合買進", "可分批布局"].contains(verdict)
            case .loose: return ["適合買進", "可分批布局", "等回檔再買"].contains(verdict)
            }
        }
    }
}

/// AI 用量（每日歸零）
struct AIUsage: Codable, Equatable {
    var day = ""
    var count = 0
    var pausedUntil: Date?
}

/// 寫入磁碟的完整狀態（也是備份內容）
struct PersistedState: Codable, Equatable {
    var watchlist: [WatchItem] = [
        WatchItem(code: "2330", name: "台積電"),
        WatchItem(code: "2317", name: "鴻海"),
        WatchItem(code: "2454", name: "聯發科"),
    ]
    var settings = AppSettings()
    var evaluations: [String: AIEvaluation] = [:]
    var chats: [String: [ChatMessage]] = [:]
    var screenResults: [String: ScreenResult] = [:]
    var news: [NewsItem] = []
    var briefings: [DailyBriefing] = []
    var majorHistory: [String: [MajorHolderSnapshot]] = [:]
    var financialAI: [String: String] = [:]
    var aiUsage = AIUsage()
    /// 已發出的提醒鍵（日期｜代號｜種類），確保一天只響一次
    var firedAlerts: [String] = []
    var lastNewsRefresh: Date?
    var lastBriefingDay: String?
    var lastBuyScanDay: String?

    static func screenKey(_ s: SectorFilter, _ p: ScreenPeriod) -> String { "\(s.rawValue)|\(p.rawValue)" }
}
