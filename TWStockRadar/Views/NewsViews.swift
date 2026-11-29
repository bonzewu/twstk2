import SwiftUI
import UniformTypeIdentifiers

/// 一行情報：時間［重要度｜查證｜利多利空］標題（另 N 則報導）
struct NewsLine: View {
    let item: NewsItem

    var body: some View {
        NavigationLink(value: Route.news(item.id)) {
            Text("・\(Fmt.shortTime(item.date)) \(NewsAnalysis.label(item)) \(item.title)\(item.duplicateCount > 0 ? "（另 \(item.duplicateCount) 則報導）" : "")")
                .foregroundColor(item.sentiment == .bullish ? Theme.up : (item.sentiment == .bearish ? Theme.down : .white.opacity(0.85)))
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
    }
}

/// 情報分頁（或單一個股的情報）
struct NewsListView: View {
    @EnvironmentObject var store: AppStore
    let filterCode: String?
    @State private var onlyImportant = false
    @State private var showImporter = false
    @State private var pendingRestore: Data?
    @State private var restorePassword = ""

    var body: some View {
        let all = filterCode.map { store.newsFor(code: $0) } ?? store.state.news
        let items = all.filter { !onlyImportant || $0.importance >= .medium }
        let representatives = dedupe(items)
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Toggle("只看中／高重要", isOn: $onlyImportant)
                    Spacer()
                    if filterCode == nil {
                        Button("從備份檔還原") { showImporter = true }.accessibilityIdentifier("restoreButton")
                    }
                    Button("立刻更新") {
                        store.runTask("更新情報") { store.step("抓取新聞並查證…"); await store.refreshNews(background: false) }
                    }
                }
                Text("近 7 天情報（\(representatives.count) 件事，共 \(items.count) 則報導）").font(.title3.bold())
                if let last = store.state.lastNewsRefresh {
                    Text("上次更新：\(Fmt.shortTime(last))").font(.caption).foregroundColor(Theme.secondary)
                }
                ForEach(representatives) { n in
                    NewsLine(item: n)
                    Divider().opacity(0.3)
                }
                if items.isEmpty {
                    Text("目前沒有情報，按「立刻更新」抓取。").foregroundColor(Theme.secondary)
                }
            }
            .padding(20)
        }
        .background(Theme.bg)
        .navigationTitle(filterCode.map { "\(store.info(for: $0).name) 情報" } ?? "情報")
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json]) { result in
            guard case .success(let url) = result else { return }
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else { store.showToast("無法讀取檔案"); return }
            if BackupService.isEncrypted(data) { pendingRestore = data } else { restore(data, nil) }
        }
        .sheet(isPresented: Binding(get: { pendingRestore != nil }, set: { if !$0 { pendingRestore = nil } })) {
            VStack(spacing: 12) {
                Text("此備份檔有密碼").font(.headline)
                SecureField("備份密碼", text: $restorePassword).frame(width: 260)
                HStack {
                    Button("取消") { pendingRestore = nil }
                    Button("還原") {
                        if let d = pendingRestore { restore(d, restorePassword) }
                        pendingRestore = nil
                    }.buttonStyle(.borderedProminent)
                }
            }
            .padding(24)
        }
    }

    /// 同一事件只顯示代表報導
    private func dedupe(_ items: [NewsItem]) -> [NewsItem] {
        var seen = Set<String>()
        return items.filter { n in
            let key = n.eventKey.isEmpty ? n.id : n.eventKey
            return seen.insert(key).inserted
        }
    }

    private func restore(_ data: Data, _ password: String?) {
        do { try store.restore(from: data, password: password) } catch { store.showToast(error.localizedDescription) }
    }
}

/// 情報詳細頁：AI 深入分析、封鎖來源、相關個股 K 線
struct NewsDetailView: View {
    @EnvironmentObject var store: AppStore
    let newsID: String

    var body: some View {
        ScrollView {
            if let n = store.state.news.first(where: { $0.id == newsID }) {
                VStack(alignment: .leading, spacing: 14) {
                    Text(n.title).font(.title2.bold()).textSelection(.enabled)
                    HStack {
                        Text("\(Fmt.shortTime(n.date))・\(n.source)")
                        Text(NewsAnalysis.label(n))
                        if n.duplicateCount > 0 { Text("（另 \(n.duplicateCount) 則報導）") }
                    }
                    .foregroundColor(Theme.secondary)
                    if let s = n.summary, !s.isEmpty { Text("AI 摘要：\(s)") }
                    HStack {
                        if let url = URL(string: n.link), !n.link.isEmpty { Link("開啟原文", destination: url) }
                        Button("AI 深入分析") { store.deepAnalyze(n) }.buttonStyle(.borderedProminent)
                        Button("封鎖這個來源") { store.blockSource(n.source) }
                        if !n.stockCode.isEmpty {
                            NavigationLink("相關個股 K線：\(store.info(for: n.stockCode).name)", value: Route.stock(n.stockCode))
                        }
                    }
                    if let deep = n.deepAnalysis {
                        Card("AI 深入分析") { MarkdownText(text: deep) }
                    }
                }
                .padding(20)
            } else {
                Text("這則情報已不存在（可能來源被封鎖或已過期）").padding(40)
            }
        }
        .background(Theme.bg)
        .navigationTitle("情報詳細")
    }
}

/// 每日 AI 簡報
struct BriefingView: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("每日 AI 簡報").font(.title2.bold())
                    Spacer()
                    Button("手動產生簡報") { store.briefingNow() }.buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("briefingButton")
                }
                Text("今日重點、自選股逐檔、產業與國際、籌碼營收、待查證、明日觀察。每天 \(store.state.settings.briefingTime) 自動產生並推播。")
                    .foregroundColor(Theme.secondary)
                if store.state.briefings.isEmpty {
                    Card { Text(store.geminiKey.isEmpty ? "需要 Gemini 金鑰才能產生簡報，請到「設定 → ①」填入。" : "尚無簡報，按「手動產生簡報」。").foregroundColor(Theme.secondary) }
                }
                ForEach(store.state.briefings, id: \.createdAt) { b in
                    Card {
                        Text("產生時間：\(Fmt.shortTime(b.createdAt))").foregroundColor(Theme.secondary)
                        MarkdownText(text: b.content)
                    }
                }
            }
            .padding(20)
        }
        .background(Theme.bg)
        .navigationTitle("簡報")
    }
}
