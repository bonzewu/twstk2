import Foundation
import AppKit
import AVFoundation
import UserNotifications

/// 提醒輸出：系統通知、鬧鐘鈴聲、語音播報
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()
    private let speech = AVSpeechSynthesizer()
    private var alarmSound: NSSound?

    func requestPermission() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, error in
            if let error { Log.alert.error("通知權限錯誤：\(error.localizedDescription, privacy: .public)") }
            Log.alert.info("通知權限：\(granted)")
        }
    }

    /// App 在前景時也顯示通知
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .list])
    }

    /// 送出提醒
    /// - Parameters:
    ///   - ring: true 為響鈴（鬧鐘聲）；false 為安靜通知
    ///   - speak: 語音播報內容
    func notify(title: String, body: String, ring: Bool, speak: String?, settings: AppSettings) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = ring && settings.alarmStyle == .normal ? .default : nil
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req) { err in
            if let err { Log.alert.error("通知送出失敗：\(err.localizedDescription, privacy: .public)") }
        }
        Log.alert.info("提醒：\(title, privacy: .public)｜\(body, privacy: .public)｜響鈴=\(ring)")
        if ring && settings.alarmStyle == .alarm { playAlarm() }
        if ring, settings.voiceEnabled, let speak { say(speak) }
    }

    /// 鬧鐘鈴聲（重複播放 3 次）
    func playAlarm() {
        alarmSound?.stop()
        let sound = NSSound(named: "Sosumi") ?? NSSound(named: "Glass")
        sound?.loops = true
        sound?.play()
        alarmSound = sound
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in self?.alarmSound?.stop() }
    }

    func say(_ text: String) {
        let u = AVSpeechUtterance(string: text)
        u.voice = AVSpeechSynthesisVoice(language: "zh-TW")
        u.rate = 0.48
        speech.speak(u)
    }

    func test(settings: AppSettings) {
        notify(title: "🔔 測試提醒", body: "台積電 到達停利價，建議減碼（測試）", ring: true,
               speak: "台積電 到達停利價，建議減碼", settings: settings)
    }
}
