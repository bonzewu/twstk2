import Foundation

/// Gemini API 用戶端（使用者自備金鑰）
/// 文件：https://ai.google.dev/gemini-api/docs
struct GeminiClient: Sendable {
    let apiKey: String
    let model: String

    struct Response {
        let text: String
        /// 上網查證時的參考來源（標題, 網址）
        let sources: [(title: String, url: String)]
    }

    struct Turn { let role: String; let text: String }

    /// 呼叫 generateContent；useSearch 開啟 Google 搜尋工具（可上網查）
    func generate(system: String? = nil, turns: [Turn], useSearch: Bool = false,
                  temperature: Double = 0.4) async throws -> Response {
        guard !apiKey.isEmpty else { throw AppError.missingAIKey }
        let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent")!
        var body: [String: Any] = [
            "contents": turns.map { ["role": $0.role, "parts": [["text": $0.text]]] },
            "generationConfig": ["temperature": temperature],
        ]
        if let system { body["systemInstruction"] = ["parts": [["text": system]]] }
        if useSearch { body["tools"] = [["google_search": [String: Any]()]] }

        Log.ai.info("Gemini 請求：model=\(model, privacy: .public) search=\(useSearch)")
        let data: Data
        do {
            data = try await HTTP.post(url, json: body, headers: ["x-goog-api-key": apiKey])
        } catch AppError.http(let code, let msg) {
            if code == 429 { throw AppError.aiQuota }
            throw AppError.aiFailed("HTTP \(code)：\(msg.prefix(200))")
        }
        return try Self.parse(data)
    }

    func ask(_ prompt: String, system: String? = nil, useSearch: Bool = false) async throws -> Response {
        try await generate(system: system, turns: [Turn(role: "user", text: prompt)], useSearch: useSearch)
    }

    static func parse(_ data: Data) throws -> Response {
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AppError.aiFailed("回應格式錯誤")
        }
        if let err = obj["error"] as? [String: Any] {
            throw AppError.aiFailed(err["message"] as? String ?? "未知錯誤")
        }
        guard let cand = (obj["candidates"] as? [[String: Any]])?.first else {
            let reason = (obj["promptFeedback"] as? [String: Any])?["blockReason"] as? String ?? "沒有回應內容"
            throw AppError.aiFailed(reason)
        }
        let parts = ((cand["content"] as? [String: Any])?["parts"] as? [[String: Any]]) ?? []
        let text = parts.compactMap { $0["text"] as? String }.joined()
        let chunks = ((cand["groundingMetadata"] as? [String: Any])?["groundingChunks"] as? [[String: Any]]) ?? []
        let sources = chunks.compactMap { c -> (String, String)? in
            guard let web = c["web"] as? [String: Any], let uri = web["uri"] as? String else { return nil }
            return (web["title"] as? String ?? uri, uri)
        }
        guard !text.isEmpty else { throw AppError.aiFailed("AI 回應為空") }
        return Response(text: text, sources: sources)
    }

    /// 從 AI 文字中擷取第一段 JSON（可能包在 ```json 區塊內）
    static func extractJSON(_ text: String) -> Any? {
        var t = text
        if let r = t.range(of: "```json") { t = String(t[r.upperBound...]) } else if let r = t.range(of: "```") { t = String(t[r.upperBound...]) }
        if let r = t.range(of: "```") { t = String(t[..<r.lowerBound]) }
        let openers: [Character] = ["{", "["]
        guard let start = t.firstIndex(where: { openers.contains($0) }) else { return nil }
        let close: Character = t[start] == "{" ? "}" : "]"
        guard let end = t.lastIndex(of: close), end > start else { return nil }
        let slice = String(t[start...end])
        return try? JSONSerialization.jsonObject(with: Data(slice.utf8))
    }
}
