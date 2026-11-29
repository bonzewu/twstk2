import SwiftUI

/// 深色主題配色（台股慣例：紅漲綠跌）
enum Theme {
    static let bg = Color(red: 0.07, green: 0.08, blue: 0.10)
    static let card = Color(red: 0.11, green: 0.12, blue: 0.15)
    static let inner = Color(red: 0.08, green: 0.09, blue: 0.11)
    static let stroke = Color.white.opacity(0.10)
    static let up = Color(red: 0.93, green: 0.36, blue: 0.31)
    static let down = Color(red: 0.36, green: 0.75, blue: 0.40)
    static let gold = Color(red: 0.86, green: 0.66, blue: 0.27)
    static let accent = Color(red: 0.29, green: 0.53, blue: 0.96)
    static let purple = Color(red: 0.66, green: 0.52, blue: 0.95)
    static let secondary = Color.white.opacity(0.58)
    static let ma5 = Color(red: 0.95, green: 0.78, blue: 0.35)
    static let ma10 = Color(red: 0.88, green: 0.45, blue: 0.78)
    static let ma20 = Color(red: 0.42, green: 0.65, blue: 0.98)
    static let ma60 = Color(red: 0.66, green: 0.52, blue: 0.95)

    static func change(_ v: Double) -> Color { v > 0 ? up : (v < 0 ? down : .white) }

    /// 結論顏色
    static func verdict(_ text: String) -> Color {
        if ["適合買進", "可分批布局", "可加碼", "續抱", "偏多"].contains(text) { return up }
        if ["不建議買進", "建議減碼", "建議出場", "偏空"].contains(text) { return down }
        return gold
    }

    static func points(_ v: Double) -> Color { v > 0 ? up : (v < 0 ? down : secondary) }
}

/// 卡片外框
struct Card<Content: View>: View {
    let title: String?
    @ViewBuilder var content: Content

    init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title { Text(title).font(.title3.bold()) }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.stroke))
    }
}

/// 膠囊切換按鈕（參考圖：藍色為選取）
struct Pill: View {
    let text: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(text)
                .padding(.horizontal, 14).padding(.vertical, 6)
                .background(Capsule().fill(selected ? Theme.accent : Theme.inner))
                .overlay(Capsule().stroke(Theme.stroke))
                .foregroundColor(.white)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// 主要／次要按鈕
struct ActionButton: View {
    let text: String
    var primary = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(text).frame(maxWidth: .infinity).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 10).fill(primary ? Theme.accent : Theme.inner))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.stroke))
                .foregroundColor(.white)
        }
        .buttonStyle(.plain)
    }
}

/// 兩欄式數值列
struct KVRow: View {
    let key: String
    let value: String
    var color: Color = .white

    var body: some View {
        HStack {
            Text(key).foregroundColor(Theme.secondary)
            Spacer()
            Text(value).foregroundColor(color).monospacedDigit()
        }
    }
}

/// 標籤徽章
struct Badge: View {
    let text: String
    var color: Color = Theme.purple

    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).font(.caption)
        }
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(Capsule().fill(color.opacity(0.18)))
        .overlay(Capsule().stroke(color.opacity(0.6)))
        .foregroundColor(color)
    }
}

/// 簡易 Markdown 顯示（逐行，支援粗體與標題）
struct MarkdownText: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(text.components(separatedBy: "\n").enumerated()), id: \.offset) { _, line in
                if line.hasPrefix("### ") || line.hasPrefix("## ") || line.hasPrefix("# ") {
                    Text(line.trimmingCharacters(in: CharacterSet(charactersIn: "# "))).font(.headline).padding(.top, 4)
                } else if line.trimmingCharacters(in: .whitespaces) == "---" {
                    Divider()
                } else if let attr = try? AttributedString(markdown: line, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
                    Text(attr)
                } else {
                    Text(line)
                }
            }
        }
        .textSelection(.enabled)
    }
}
