import SwiftUI

enum ChartRange: String, CaseIterable, Identifiable {
    case m3 = "3 個月", m6 = "6 個月", y1 = "1 年"
    var id: String { rawValue }
    var bars: Int { self == .m3 ? 66 : (self == .m6 ? 130 : 250) }
}

enum SubIndicator: String, CaseIterable, Identifiable {
    case kd = "KD", macd = "MACD", rsi = "RSI"
    var id: String { rawValue }
}

/// 日 K＋均線＋成交量＋副圖（KD／MACD／RSI）；左右拖曳看更早，點一下顯示當日數值
struct KLineChartView: View {
    let candles: [Candle]
    @State private var range: ChartRange = .m3
    @State private var sub: SubIndicator = .kd
    /// 從最新往回捲動的根數
    @State private var offset = 0
    @State private var dragStartOffset = 0
    @State private var selected: Int?

    private var closes: [Double] { candles.map(\.close) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ForEach(ChartRange.allCases) { r in
                    Pill(text: r.rawValue, selected: range == r) { range = r; offset = 0; selected = nil }
                }
                Divider().frame(height: 20)
                ForEach(SubIndicator.allCases) { s in
                    Pill(text: s.rawValue, selected: sub == s) { sub = s }
                        .accessibilityIdentifier("sub-\(s.rawValue)")
                }
            }
            Text("點圖顯示當日數值，左右拖曳看更早").font(.caption).foregroundColor(Theme.secondary)
            if candles.count < 2 {
                Text("K 線資料不足").foregroundColor(Theme.secondary).frame(height: 300)
            } else {
                chart
            }
        }
    }

    private var chart: some View {
        let ma5 = Indicators.sma(closes, period: 5)
        let ma10 = Indicators.sma(closes, period: 10)
        let ma20 = Indicators.sma(closes, period: 20)
        let ma60 = Indicators.sma(closes, period: 60)
        let kd = Indicators.kd(candles)
        let macd = Indicators.macd(closes)
        let rsi = Indicators.rsi(closes)

        let count = min(range.bars, candles.count)
        let maxOffset = max(candles.count - count, 0)
        let off = min(offset, maxOffset)
        let end = candles.count - off
        let start = max(end - count, 0)
        let focus = selected.map { min(max($0, start), end - 1) } ?? (end - 1)

        func val(_ a: [Double?]) -> String { (a[focus]).map { String(format: "%.0f", $0) } ?? "-" }

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Text("MA5 \(val(ma5))").foregroundColor(Theme.ma5)
                Text("MA10 \(val(ma10))").foregroundColor(Theme.ma10)
                Text("MA20 \(val(ma20))").foregroundColor(Theme.ma20)
                Text("MA60 \(val(ma60))").foregroundColor(Theme.ma60)
            }
            .font(.caption.monospacedDigit())

            GeometryReader { geo in
                let w = geo.size.width - 60
                let mainH = geo.size.height * 0.62
                let volH = geo.size.height * 0.14
                let subTop = mainH + volH + 22
                let subH = geo.size.height - subTop
                let step = w / CGFloat(max(count, 1))
                let visible = Array(candles[start..<end])
                let hi = visible.map(\.high).max() ?? 1
                let lo = visible.map(\.low).min() ?? 0
                let maxVol = visible.map(\.volume).max() ?? 1
                let yP: (Double) -> CGFloat = { v in CGFloat((hi - v) / max(hi - lo, 0.0001)) * (mainH - 20) + 10 }
                let xAt: (Int) -> CGFloat = { i in CGFloat(i - start) * step + step / 2 }

                ZStack(alignment: .topLeading) {
                    Canvas { ctx, size in
                        // 格線與價位
                        for i in 0...4 {
                            let y = 10 + (mainH - 20) * CGFloat(i) / 4
                            var p = Path(); p.move(to: .init(x: 0, y: y)); p.addLine(to: .init(x: w, y: y))
                            ctx.stroke(p, with: .color(.white.opacity(0.06)))
                            let price = hi - (hi - lo) * Double(i) / 4
                            ctx.draw(Text(String(format: "%.0f", price)).font(.caption2).foregroundColor(Theme.secondary),
                                     at: .init(x: w + 30, y: y))
                        }
                        // K 棒與量
                        for i in start..<end {
                            let c = candles[i]
                            let x = xAt(i)
                            let color = c.close >= c.open ? Theme.up : Theme.down
                            var wick = Path()
                            wick.move(to: .init(x: x, y: yP(c.high))); wick.addLine(to: .init(x: x, y: yP(c.low)))
                            ctx.stroke(wick, with: .color(color), lineWidth: 1)
                            let top = yP(max(c.open, c.close)), bottom = yP(min(c.open, c.close))
                            let bw = max(step * 0.7, 1)
                            ctx.fill(Path(CGRect(x: x - bw / 2, y: top, width: bw, height: max(bottom - top, 1))), with: .color(color))
                            let vh = CGFloat(c.volume / maxVol) * volH
                            ctx.fill(Path(CGRect(x: x - bw / 2, y: mainH + volH - vh, width: bw, height: vh)), with: .color(color.opacity(0.85)))
                        }
                        ctx.draw(Text("量 \(Int(candles[focus].volume))").font(.caption2).foregroundColor(Theme.secondary),
                                 at: .init(x: w + 30, y: mainH + 6))
                        // 均線
                        for (series, color) in [(ma5, Theme.ma5), (ma10, Theme.ma10), (ma20, Theme.ma20), (ma60, Theme.ma60)] {
                            ctx.stroke(linePath(series, start: start, end: end, x: xAt, y: yP), with: .color(color), lineWidth: 1.3)
                        }
                        // 副圖
                        drawSub(ctx: ctx, kd: kd, macd: macd, rsi: rsi, start: start, end: end, x: xAt,
                                top: subTop, height: subH, width: w)
                        // 十字線
                        if let s = selected, s >= start, s < end {
                            var p = Path(); p.move(to: .init(x: xAt(s), y: 0)); p.addLine(to: .init(x: xAt(s), y: size.height))
                            ctx.stroke(p, with: .color(.white.opacity(0.5)), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        }
                        ctx.draw(Text(candles[start].date).font(.caption2).foregroundColor(Theme.secondary),
                                 at: .init(x: 40, y: size.height - 6))
                    }
                    Text(subLegend(kd: kd, macd: macd, rsi: rsi, at: focus))
                        .font(.caption.monospacedDigit()).foregroundColor(Theme.secondary)
                        .offset(x: 4, y: mainH + volH + 4)
                    if let s = selected, s >= start, s < end {
                        let c = candles[s]
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.date).bold()
                            Text("開 \(Fmt.price(c.open))  高 \(Fmt.price(c.high))")
                            Text("低 \(Fmt.price(c.low))  收 \(Fmt.price(c.close))")
                            Text("量 \(Fmt.lots(c.volume))")
                        }
                        .font(.caption.monospacedDigit())
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.85)))
                        .offset(x: xAt(s) > w / 2 ? 8 : w - 170, y: 12)
                        .accessibilityIdentifier("ohlcPopup")
                    }
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { g in
                            if abs(g.translation.width) < 4 { return }
                            let moved = Int(g.translation.width / step)
                            offset = min(max(dragStartOffset + moved, 0), maxOffset)
                            selected = nil
                        }
                        .onEnded { g in
                            if abs(g.translation.width) < 4 {
                                let i = start + Int(g.location.x / step)
                                selected = (selected == i || i >= end) ? nil : i
                            }
                            dragStartOffset = offset
                        }
                )
            }
            .frame(height: 460)
            .background(Theme.inner)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("klineChart")
        }
    }

    private func linePath(_ s: [Double?], start: Int, end: Int, x: (Int) -> CGFloat, y: (Double) -> CGFloat) -> Path {
        var p = Path()
        var started = false
        for i in start..<end {
            guard let v = s[i] else { continue }
            let pt = CGPoint(x: x(i), y: y(v))
            if started { p.addLine(to: pt) } else { p.move(to: pt); started = true }
        }
        return p
    }

    private func subLegend(kd: [Indicators.KD?], macd: [Indicators.MACD?], rsi: [Double?], at i: Int) -> String {
        switch sub {
        case .kd: return kd[i].map { String(format: "KD(9)  K %.1f  D %.1f", $0.k, $0.d) } ?? "KD(9)"
        case .macd: return macd[i].map { String(format: "MACD(12,26,9)  DIF %.2f  訊號 %.2f  柱 %.2f", $0.dif, $0.signal, $0.histogram) } ?? "MACD"
        case .rsi: return rsi[i].map { String(format: "RSI(14)  %.1f", $0) } ?? "RSI(14)"
        }
    }

    private func drawSub(ctx: GraphicsContext, kd: [Indicators.KD?], macd: [Indicators.MACD?], rsi: [Double?],
                         start: Int, end: Int, x: (Int) -> CGFloat, top: CGFloat, height: CGFloat, width: CGFloat) {
        func guide(_ v: Double, _ lo: Double, _ hi: Double) {
            let y = top + CGFloat((hi - v) / (hi - lo)) * height
            var p = Path(); p.move(to: .init(x: 0, y: y)); p.addLine(to: .init(x: width, y: y))
            ctx.stroke(p, with: .color(.white.opacity(0.08)))
            ctx.draw(Text(String(format: "%.0f", v)).font(.caption2).foregroundColor(Theme.secondary), at: .init(x: width + 30, y: y))
        }
        switch sub {
        case .kd, .rsi:
            let yv: (Double) -> CGFloat = { top + CGFloat((100 - $0) / 100) * height }
            if sub == .kd {
                guide(80, 0, 100); guide(20, 0, 100)
                ctx.stroke(linePath(kd.map { $0?.k }, start: start, end: end, x: x, y: yv), with: .color(Theme.ma5), lineWidth: 1.3)
                ctx.stroke(linePath(kd.map { $0?.d }, start: start, end: end, x: x, y: yv), with: .color(Theme.ma20), lineWidth: 1.3)
            } else {
                guide(70, 0, 100); guide(30, 0, 100)
                ctx.stroke(linePath(rsi, start: start, end: end, x: x, y: yv), with: .color(Theme.purple), lineWidth: 1.3)
            }
        case .macd:
            let vals = macd[start..<end].compactMap { $0 }.flatMap { [$0.dif, $0.signal, $0.histogram] }
            let m = max(vals.map(abs).max() ?? 1, 0.0001)
            let yv: (Double) -> CGFloat = { top + CGFloat((m - $0) / (2 * m)) * height }
            guide(0, -m, m)
            for i in start..<end {
                guard let v = macd[i] else { continue }
                let y0 = yv(0), y1 = yv(v.histogram)
                ctx.fill(Path(CGRect(x: x(i) - 1.5, y: min(y0, y1), width: 3, height: abs(y1 - y0))),
                         with: .color(v.histogram >= 0 ? Theme.up : Theme.down))
            }
            ctx.stroke(linePath(macd.map { $0?.dif }, start: start, end: end, x: x, y: yv), with: .color(Theme.ma5), lineWidth: 1.3)
            ctx.stroke(linePath(macd.map { $0?.signal }, start: start, end: end, x: x, y: yv), with: .color(Theme.ma20), lineWidth: 1.3)
        }
    }
}
