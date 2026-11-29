import Foundation
import os

/// 全 App 共用的日誌
enum Log {
    static let net = Logger(subsystem: "tw.stockradar.mac", category: "network")
    static let ai = Logger(subsystem: "tw.stockradar.mac", category: "ai")
    static let app = Logger(subsystem: "tw.stockradar.mac", category: "app")
    static let alert = Logger(subsystem: "tw.stockradar.mac", category: "alert")
}

/// 對使用者顯示中文的錯誤
enum AppError: LocalizedError, Equatable {
    case network(String)
    case http(Int, String)
    case finMindQuota
    case finMindBlocked(until: Date)
    case missingAIKey
    case aiQuota
    case aiFailed(String)
    case parse(String)
    case noData(String)
    case backup(String)

    var errorDescription: String? {
        switch self {
        case .network(let m): return "網路連線失敗：\(m)"
        case .http(let code, let m): return "伺服器回應錯誤（\(code)）：\(m)"
        case .finMindQuota:
            return "FinMind 免費查詢額度已用完，約 1 小時後自動恢復。期間請不要一直重按（錯誤太多會被暫時封鎖）；常用的話可到 finmindtrade.com 免費註冊並把 token 填到「設定 → ②」。"
        case .finMindBlocked(let until):
            return "FinMind 額度暫停中，預計 \(Fmt.hm.string(from: until)) 後恢復。"
        case .missingAIKey: return "尚未設定 Gemini 金鑰，請到「設定 → ①」填入。"
        case .aiQuota: return "AI 額度不足，已自動暫停 1 小時。"
        case .aiFailed(let m): return "AI 分析失敗：\(m)"
        case .parse(let m): return "資料解析失敗：\(m)"
        case .noData(let m): return "查無資料：\(m)"
        case .backup(let m): return "備份／還原失敗：\(m)"
        }
    }
}

/// 簡單 HTTP 工具
enum HTTP {
    static let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 30
        cfg.httpAdditionalHeaders = ["User-Agent": "Mozilla/5.0 (Macintosh) TWStockRadar/1.0"]
        return URLSession(configuration: cfg)
    }()

    static func get(_ url: URL, headers: [String: String] = [:]) async throws -> Data {
        var req = URLRequest(url: url)
        headers.forEach { req.setValue($1, forHTTPHeaderField: $0) }
        return try await send(req)
    }

    static func post(_ url: URL, json: Any, headers: [String: String] = [:]) async throws -> Data {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        headers.forEach { req.setValue($1, forHTTPHeaderField: $0) }
        req.httpBody = try JSONSerialization.data(withJSONObject: json)
        req.timeoutInterval = 180
        return try await send(req)
    }

    static func send(_ req: URLRequest) async throws -> Data {
        // 日誌中隱藏 token / key
        let safeURL = req.url?.absoluteString
            .replacingOccurrences(of: #"token=[^&]+"#, with: "token=***", options: .regularExpression) ?? ""
        Log.net.debug("HTTP \(req.httpMethod ?? "GET", privacy: .public) \(safeURL, privacy: .public)")
        do {
            let (data, resp) = try await session.data(for: req)
            if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                let body = String(data: data.prefix(300), encoding: .utf8) ?? ""
                Log.net.error("HTTP \(http.statusCode) \(safeURL, privacy: .public): \(body, privacy: .public)")
                throw AppError.http(http.statusCode, body)
            }
            return data
        } catch let e as AppError {
            throw e
        } catch is CancellationError {
            throw CancellationError()
        } catch let e as URLError where e.code == .cancelled {
            throw CancellationError()
        } catch {
            Log.net.error("網路錯誤 \(safeURL, privacy: .public): \(error.localizedDescription, privacy: .public)")
            throw AppError.network(error.localizedDescription)
        }
    }
}

/// 以「日期」為單位的檔案快取：同一天重複開啟不再消耗額度
actor DailyCache {
    static let shared = DailyCache()
    private let dir: URL

    init(directory: URL? = nil) {
        dir = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TWStockRadar", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    private func file(for key: String, day: String) -> URL {
        let safe = key.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? String($0) : "_" }.joined()
        return dir.appendingPathComponent("\(day)_\(safe.suffix(150)).json")
    }

    func get(_ key: String, day: String = Fmt.ymd.string(from: Date())) -> Data? {
        try? Data(contentsOf: file(for: key, day: day))
    }

    func set(_ key: String, data: Data, day: String = Fmt.ymd.string(from: Date())) {
        try? data.write(to: file(for: key, day: day))
    }

    /// 清除 7 天前的舊快取
    func purgeOld(keepDays: Int = 7) {
        let cutoff = Date().addingTimeInterval(-Double(keepDays) * 86400)
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for f in files {
            let date = (try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
            if date < cutoff { try? FileManager.default.removeItem(at: f) }
        }
    }
}

/// JSON 欄位寬鬆讀取
extension Dictionary where Key == String, Value == Any {
    func double(_ keys: String...) -> Double? {
        for k in keys {
            if let v = self[k] as? Double { return v }
            if let v = self[k] as? Int { return Double(v) }
            if let s = self[k] as? String {
                let cleaned = s.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)
                if let v = Double(cleaned) { return v }
            }
        }
        return nil
    }

    func string(_ keys: String...) -> String? {
        for k in keys {
            if let s = self[k] as? String { return s }
            if let v = self[k] { return "\(v)" }
        }
        return nil
    }
}
