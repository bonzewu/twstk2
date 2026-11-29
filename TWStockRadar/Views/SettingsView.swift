import SwiftUI
import UniformTypeIdentifiers

/// 設定頁（①～⑥）
struct SettingsView: View {
    @EnvironmentObject var store: AppStore
    @State private var quotaText = ""
    @State private var newBlocked = ""
    @State private var exporting = false
    @State private var exportDoc: BackupDocument?

    private var settings: Binding<AppSettings> {
        Binding(get: { store.state.settings }, set: { v in store.update { $0.settings = v } })
    }

    var body: some View {
        Form {
            Section("① AI 設定（Gemini）") {
                SecureField("Gemini API 金鑰", text: $store.geminiKey).accessibilityIdentifier("geminiKeyField")
                TextField("模型名稱", text: settings.geminiModel)
                Text("請到 Google AI Studio 免費申請金鑰。金鑰存在 macOS 鑰匙圈，跟密碼一樣不要分享或截圖外流。").font(.caption).foregroundColor(Theme.secondary)
                Button("儲存金鑰") { store.saveKeys() }
            }

            Section("② 資料來源") {
                Toggle("示範資料模式（離線、不需金鑰；數值為模擬）", isOn: settings.demoMode)
                    .accessibilityIdentifier("demoToggle")
                SecureField("FinMind token（可選）", text: $store.finMindToken)
                HStack {
                    Button("儲存 token") { store.saveKeys() }
                    Button("查看 FinMind 剩餘額度") {
                        Task {
                            do {
                                let q = try await store.provider.quota()
                                quotaText = "已用 \(q.used) 次／上限 \(q.limit) 次（剩餘 \(max(q.limit - q.used, 0))）"
                            } catch { quotaText = error.localizedDescription }
                        }
                    }
                }
                if !quotaText.isEmpty { Text(quotaText).foregroundColor(Theme.gold) }
                Text("資料來源：證交所／櫃買中心（經 FinMind 開放資料）、集保結算所開放資料。打開一檔個股約用 8 次（同一天再開不扣），AI 選股一次最多約 70～80 次。額度用完約 1 小時後恢復。")
                    .font(.caption).foregroundColor(Theme.secondary)
                Text("封鎖來源清單").bold()
                ForEach(store.state.settings.blockedSources, id: \.self) { s in
                    HStack {
                        Text(s)
                        Spacer()
                        Button("移除") { store.update { $0.settings.blockedSources.removeAll { $0 == s } } }
                    }
                }
                HStack {
                    TextField("新增封鎖來源（媒體名稱）", text: $newBlocked)
                    Button("新增") { store.blockSource(newBlocked); newBlocked = "" }
                }
            }

            Section("③ 情報更新與 AI 額度") {
                Picker("智慧排程頻率", selection: settings.refreshMinutes) {
                    ForEach(AppSettings.refreshOptions, id: \.self) { Text("\($0) 分鐘").tag($0) }
                }
                Text("平日 07:00～24:00 照設定頻率，深夜與週末自動放慢到約 90 分鐘一次。").font(.caption).foregroundColor(Theme.secondary)
                Toggle("省額度模式（背景只送自選股相關、官方重訊、營收籌碼給 AI）", isOn: settings.saveQuotaMode)
                Picker("背景每天 AI 上限", selection: settings.dailyAICap) {
                    ForEach(AppSettings.aiCapOptions, id: \.self) { Text($0 == 0 ? "不限" : "\($0) 次").tag($0) }
                }
                let usage = store.state.aiUsage
                Text("今日 AI 用量：\(usage.day == store.today ? usage.count : 0) 次\(usage.pausedUntil.map { $0 > Date() ? "（額度不足，暫停到 \(Fmt.hm.string(from: $0))）" : "" } ?? "")")
            }

            Section("④ 每日 AI 簡報") {
                Toggle("每天自動產生並推播", isOn: settings.briefingEnabled)
                Picker("時間", selection: settings.briefingTime) {
                    ForEach(["07:00", "07:30", "08:00", "08:30"], id: \.self) { Text($0).tag($0) }
                }
            }

            Section("⑤ 買賣提醒") {
                Toggle("每日 AI 買點掃描（不限自選股）", isOn: settings.buyScanEnabled)
                Picker("掃描時間", selection: settings.buyScanTime) {
                    ForEach(AppSettings.buyScanTimes, id: \.self) { Text($0).tag($0) }
                }
                Picker("類股", selection: settings.buyScanSector) {
                    ForEach(SectorFilter.allCases) { Text($0.rawValue).tag($0) }
                }
                HStack {
                    Text("期間（可多選）")
                    ForEach(ScreenPeriod.allCases) { p in
                        Toggle(p.rawValue, isOn: Binding(
                            get: { store.state.settings.buyScanPeriods.contains(p) },
                            set: { on in store.update { s in if on { s.settings.buyScanPeriods.insert(p) } else { s.settings.buyScanPeriods.remove(p) } } }))
                    }
                }
                Picker("門檻", selection: settings.buyScanThreshold) {
                    ForEach(AppSettings.BuyThreshold.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Button("立刻掃描一次") { store.buyScanNow() }
                Picker("盤中持股異動門檻", selection: settings.moveThreshold) {
                    ForEach(AppSettings.moveOptions, id: \.self) { Text("±\(Int($0))%").tag($0) }
                }
                Picker("提醒方式", selection: settings.alarmStyle) {
                    ForEach(AppSettings.AlarmStyle.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Toggle("語音播報", isOn: settings.voiceEnabled)
                Button("測試提醒聲音") { Notifier.shared.test(settings: store.state.settings) }
                Text("每 5 分鐘查一次價，不是逐筆即時，急漲急跌時會稍晚。App 需保持執行（關閉視窗後仍在選單列運作）。提醒只供參考，請依自己的計畫下單。")
                    .font(.caption).foregroundColor(Theme.secondary)
            }

            Section("⑥ 備份與還原") {
                SecureField("備份密碼（AES 加密，可留空）", text: $store.backupPassword)
                Toggle("備份包含 AI 金鑰與 FinMind token", isOn: settings.includeKeysInBackup)
                if store.state.settings.includeKeysInBackup && store.backupPassword.isEmpty {
                    Text("⚠️ 沒設密碼時金鑰是明文，請別把檔案傳給別人。").foregroundColor(Theme.gold)
                }
                Toggle("每天自動備份到「下載/StockRadar」（只保留最近 3 份）", isOn: settings.autoBackupEnabled)
                HStack {
                    Button("立刻自動備份一次") { store.saveKeys(); store.autoBackup() }
                        .accessibilityIdentifier("backupNow")
                    Button("匯出備份檔") {
                        do {
                            exportDoc = BackupDocument(data: try store.makeBackup())
                            exporting = true
                        } catch { store.showToast(error.localizedDescription) }
                    }
                }
                if let last = store.state.settings.lastAutoBackup {
                    Text("上次自動備份：\(Fmt.shortTime(last))").font(.caption).foregroundColor(Theme.secondary)
                }
                Text("還原請到「情報」頁按「從備份檔還原」。").font(.caption).foregroundColor(Theme.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("設定")
        .fileExporter(isPresented: $exporting, document: exportDoc, contentType: .json,
                      defaultFilename: "StockRadar-\(Fmt.dateFormatter("yyyyMMdd").string(from: Date())).json") { result in
            if case .failure(let e) = result { store.showToast(e.localizedDescription) } else { store.showToast("已匯出備份檔") }
        }
    }
}

/// 匯出用文件
struct BackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    let data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}
