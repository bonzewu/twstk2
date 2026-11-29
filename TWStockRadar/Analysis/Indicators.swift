import Foundation

/// 技術指標計算（全部為純函式，輸入相同必得相同輸出）
enum Indicators {

    /// 簡單移動平均；資料不足的位置為 nil
    static func sma(_ values: [Double], period: Int) -> [Double?] {
        guard period > 0 else { return values.map { _ in nil } }
        var result = [Double?](repeating: nil, count: values.count)
        var sum = 0.0
        for (i, v) in values.enumerated() {
            sum += v
            if i >= period { sum -= values[i - period] }
            if i >= period - 1 { result[i] = sum / Double(period) }
        }
        return result
    }

    /// 指數移動平均（第一個值以 SMA 起算）
    static func ema(_ values: [Double], period: Int) -> [Double?] {
        guard period > 0, values.count >= period else { return values.map { _ in nil } }
        var result = [Double?](repeating: nil, count: values.count)
        let k = 2.0 / Double(period + 1)
        var prev = values[0..<period].reduce(0, +) / Double(period)
        result[period - 1] = prev
        for i in period..<values.count {
            prev = values[i] * k + prev * (1 - k)
            result[i] = prev
        }
        return result
    }

    /// KD 指標（台股常用 9,3,3）
    struct KD: Equatable { let k: Double; let d: Double }

    static func kd(_ candles: [Candle], period: Int = 9) -> [KD?] {
        var result = [KD?](repeating: nil, count: candles.count)
        var k = 50.0, d = 50.0
        for i in candles.indices where i >= period - 1 {
            let window = candles[(i - period + 1)...i]
            let hi = window.map(\.high).max() ?? 0
            let lo = window.map(\.low).min() ?? 0
            let rsv = hi == lo ? 50 : (candles[i].close - lo) / (hi - lo) * 100
            k = k * 2 / 3 + rsv / 3
            d = d * 2 / 3 + k / 3
            result[i] = KD(k: k, d: d)
        }
        return result
    }

    /// MACD（12,26,9）
    struct MACD: Equatable { let dif: Double; let signal: Double; var histogram: Double { dif - signal } }

    static func macd(_ closes: [Double], fast: Int = 12, slow: Int = 26, signal: Int = 9) -> [MACD?] {
        let emaFast = ema(closes, period: fast)
        let emaSlow = ema(closes, period: slow)
        let difs: [Double?] = zip(emaFast, emaSlow).map { f, s in
            guard let f, let s else { return nil }
            return f - s
        }
        let firstIndex = difs.firstIndex { $0 != nil } ?? closes.count
        let compact = difs.compactMap { $0 }
        let signalLine = ema(compact, period: signal)
        var result = [MACD?](repeating: nil, count: closes.count)
        for (j, sig) in signalLine.enumerated() {
            guard let sig else { continue }
            result[firstIndex + j] = MACD(dif: compact[j], signal: sig)
        }
        return result
    }

    /// RSI（Wilder 平滑）
    static func rsi(_ closes: [Double], period: Int = 14) -> [Double?] {
        var result = [Double?](repeating: nil, count: closes.count)
        guard closes.count > period else { return result }
        var gain = 0.0, loss = 0.0
        for i in 1...period {
            let diff = closes[i] - closes[i - 1]
            if diff > 0 { gain += diff } else { loss -= diff }
        }
        gain /= Double(period); loss /= Double(period)
        result[period] = loss == 0 ? 100 : 100 - 100 / (1 + gain / loss)
        for i in (period + 1)..<closes.count {
            let diff = closes[i] - closes[i - 1]
            gain = (gain * Double(period - 1) + max(diff, 0)) / Double(period)
            loss = (loss * Double(period - 1) + max(-diff, 0)) / Double(period)
            result[i] = loss == 0 ? 100 : 100 - 100 / (1 + gain / loss)
        }
        return result
    }

    /// 支撐與壓力：近 N 日低點／高點，並參考均線
    static func supportResistance(_ candles: [Candle], lookback: Int = 20) -> (support: Double, resistance: Double)? {
        guard let last = candles.last else { return nil }
        let window = candles.suffix(lookback)
        let low = window.map(\.low).min() ?? last.close
        let high = window.map(\.high).max() ?? last.close
        let ma20 = sma(candles.map(\.close), period: 20).last ?? nil
        // 若收盤在月線之下，月線視為壓力；之上則視為支撐
        if let ma20 {
            if last.close < ma20 { return (low, min(high, ma20)) }
            return (max(low, min(ma20, last.close)), high)
        }
        return (low, high)
    }
}
