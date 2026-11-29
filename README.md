# 台股 AI 雷達（macOS 版）

依照 `規格書.md` 與參考圖，用 SwiftUI 打造的 **macOS 本機台股研究 App**：情報查證、K 線與技術指標、籌碼、財報與獲利預估、AI 一鍵評估「適不適合買」、AI 選股、買賣提醒（響鈴＋語音）、每日 AI 簡報、加密備份。

> 僅整理公開資訊，**不構成投資建議**。技術指標與 AI 判斷都可能出錯，進場前先想好停損。

![自選股](docs/screenshots/watchlist.png)

| K 線＋技術指標 | 現在適不適合買？ |
| --- | --- |
| ![K 線](docs/screenshots/kline.png) | ![評估](docs/screenshots/evaluation.png) |
| **財報與 EPS 趨勢** | **AI 選股** |
| ![財報](docs/screenshots/financials.png) | ![選股](docs/screenshots/screener.png) |

（截圖為「示範資料模式」的模擬數值，非真實行情。）

## 功能

| 分頁 | 內容 |
| --- | --- |
| 情報 | 自選股與市場新聞（FinMind＋Google 新聞），自動標註重要度、利多利空、官方／多方報導／未證實／傳聞；同一事件合併顯示；單則 AI 深入分析、一鍵封鎖來源；**從備份檔還原** |
| 簡報 | 每日 AI 簡報（今日重點、自選股逐檔、產業與國際、籌碼營收、待查證、明日觀察），可定時自動產生並推播 |
| 自選股 | 即時報價、24 小時情報數、綜合評估與支撐壓力；K線分析／看情報／移除 |
| AI 選股 | 13 種類股 × 長／中／短期，上市＋上櫃兩階段篩選（規則 → 前段班深入資料 → AI 挑選），附定位、理由、風險、觀察條件 |
| 設定 | ① Gemini 金鑰 ② 資料來源與 FinMind 額度、封鎖清單 ③ 智慧排程與省額度 ④ 簡報 ⑤ 提醒 ⑥ 備份 |

**個股頁**：🌡️ 市場信心溫度計（成交量、法人、散戶、新聞、價格情緒）→ 日 K＋MA5/10/20/60＋成交量＋KD／MACD／RSI 副圖（3 個月／6 個月／1 年、拖曳看更早、點一下看開高低收）→ 現在適不適合買？（沒有持有／已持有）→ 綜合評估規則計分（技術面打 6 折）→ 🧮 籌碼分析 → 📊 財報分析與獲利預估（規則推算下一季與全年 EPS）→ 🔔 價格提醒 → 💬 問 AI → 近 7 天情報。

**提醒**：盤中（09:00～13:35）每 5 分鐘查價，停利／停損／接近 AI 目標價／持股異動（±門檻、2 倍門檻、預估爆量），系統通知＋鬧鐘鈴聲＋中文語音；同一檔同一種提醒一天一次，持股異動每檔每天最多 3 次。關閉視窗後 App 仍在選單列執行。

**沒有 AI 金鑰也能用**：評估與選股會自動改用規則推算，並清楚標示「（規則推算，未使用 AI）」。

## 系統需求

- macOS 13 Ventura 以上
- Xcode 15 以上（Swift 5.9）
- 可選：[Gemini API 金鑰](https://aistudio.google.com/apikey)、[FinMind](https://finmindtrade.com) 免費 token

## 安裝與執行

```bash
git clone https://github.com/<你的帳號>/twstk2.git
cd twstk2
open TWStockRadar.xcodeproj      # 在 Xcode 按 ⌘R 執行
```

或用命令列建置：

```bash
xcodebuild -project TWStockRadar.xcodeproj -scheme TWStockRadar -configuration Release \
  -derivedDataPath build/DerivedData build
open build/DerivedData/Build/Products/Release/TWStockRadar.app
```

第一次開啟後到「設定」：

1. ① 填入 Gemini 金鑰並按「儲存金鑰」（存於 macOS 鑰匙圈）。預設模型 `gemini-flash-latest`，可自行改名。
2. ② 可選填 FinMind token，按「查看 FinMind 剩餘額度」確認。
3. 想先離線試用，打開「示範資料模式」。

### 使用範例：研究一檔股票

1. 自選股搜尋框輸入 `2330` →「K線分析」。
2. 選「沒有持有」→ 按「AI 分析並評估」：得到結論（例如「觀望」）、買進區間、停損、第一目標與報酬／風險比（低於 1.5 倍標示「不划算」）。
3. 在「🔔 價格提醒」按「把 AI 價位填入停利／停損」，之後交給 App 盯盤。
4. 看不懂就在「💬 問 AI」問：「停損該設多少？」

## 專案結構

```
TWStockRadar/
├── App/            # App 進入點、AppStore（狀態、排程、流程）
├── Models/         # 資料模型、設定與持久化狀態
├── Analysis/       # 純函式：技術指標、綜合計分、溫度計、籌碼、獲利預估、新聞規則、選股規則、提醒規則
├── Services/       # FinMind／證交所／櫃買／集保／Google 新聞、Gemini、鑰匙圈、備份（AES-GCM）、通知
└── Views/          # SwiftUI 畫面（K 線圖以 Canvas 自繪，EPS／籌碼用 Swift Charts）
TWStockRadarTests/  # 單元測試＋功能測試＋（可選）真實網路整合測試
TWStockRadarUITests/# XCUITest 端對端測試
scripts/gen_xcodeproj.py  # 產生 .xcodeproj（新增 .swift 檔後重新執行）
```

設計原則：分析邏輯全部是**純函式**（`Analysis/`），方便測試；網路與 AI 透過 `MarketDataProvider` 協定抽象，正式資料與示範資料可互換。

## 資料來源

| 資料 | 來源 |
| --- | --- |
| 日 K、三大法人、融資融券、外資持股、財報、月營收、本益比、個股新聞 | [FinMind 開放資料](https://finmind.github.io/)（證交所／櫃買中心） |
| 盤中即時報價 | 證交所基本市況報導（mis.twse.com.tw） |
| AI 選股全市場快照 | [證交所 OpenAPI](https://openapi.twse.com.tw/)、[櫃買中心 OpenAPI](https://www.tpex.org.tw/openapi/) |
| 集保大戶持股（每週） | [集保結算所開放資料](https://opendata.tdcc.com.tw/) |
| 多方報導比對 | Google 新聞 RSS |
| AI | [Gemini API](https://ai.google.dev/gemini-api/docs)（含 Google 搜尋查證） |

FinMind 免費額度有限：同一天重複開啟同一檔會走本機快取不再扣次；額度用完時 App 顯示中文說明並暫停 1 小時。

## 備份與還原

- 內容：設定、自選股、提醒價位、持有狀態、個股對話、選股與評估結果、情報與 AI 分析；可選擇包含金鑰。
- 每天自動備份到 `~/Downloads/StockRadar/`（只保留最近 3 份），也可「匯出備份檔」。
- 可設備份密碼（AES-256-GCM，HKDF-SHA256 衍生金鑰）；沒設密碼時金鑰為明文，請勿外流。
- 還原：「情報」頁 →「從備份檔還原」。

## 測試

```bash
# 單元＋功能測試（不連網）
xcodebuild -project TWStockRadar.xcodeproj -scheme TWStockRadar -derivedDataPath build/DerivedData \
  test -only-testing:TWStockRadarTests

# 端對端 UI 測試（需允許「輔助使用」權限給 Xcode／終端機）
xcodebuild -project TWStockRadar.xcodeproj -scheme TWStockRadar -derivedDataPath build/DerivedData \
  test -only-testing:TWStockRadarUITests

# 真實網路整合測試（可選）
TEST_RUNNER_RUN_LIVE_TESTS=1 xcodebuild -project TWStockRadar.xcodeproj -scheme TWStockRadar \
  -derivedDataPath build/DerivedData test -only-testing:TWStockRadarTests/LiveIntegrationTests
```

Scheme 已開啟程式碼覆蓋率，可在 Xcode 的 Report Navigator 查看。

## 已知限制

- 盤中每 5 分鐘查價，不是逐筆即時。國定假日以「報價時間不是今天」判斷休市並略過提醒。
- App 必須保持執行（關閉視窗後仍在選單列運作）才能提醒。
- ETF、新上市或金融業等特殊產業的財報欄位可能不完整。
- 未簽署開發者憑證（本機 ad-hoc 簽署）；第一次開啟若被 Gatekeeper 阻擋，請在 Finder 按右鍵 →「打開」。

## 授權

MIT
