import Foundation
import CryptoKit

/// 備份檔內容
struct BackupPayload: Codable, Equatable {
    var version = 1
    var createdAt = Date()
    var state: PersistedState
    /// AI 金鑰（可選擇是否包含）
    var geminiKey: String?
    var finMindToken: String?
}

/// 備份檔外層：可選 AES-GCM 加密
struct BackupEnvelope: Codable {
    var format = "TWStockRadarBackup"
    var encrypted: Bool
    /// 加密時為 base64(salt)，否則為 nil
    var salt: String?
    /// 加密時為 base64(nonce+ciphertext+tag)；未加密時為 JSON 字串
    var payload: String
}

enum BackupService {

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    /// 由密碼與 salt 衍生 256-bit 金鑰（HKDF-SHA256）
    static func deriveKey(password: String, salt: Data) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(password.utf8)), salt: salt,
                               info: Data("TWStockRadar-backup".utf8), outputByteCount: 32)
    }

    static func encode(_ payload: BackupPayload, password: String?) throws -> Data {
        let json = try encoder.encode(payload)
        let env: BackupEnvelope
        if let password, !password.isEmpty {
            var salt = Data(count: 16)
            _ = salt.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) }
            let sealed = try AES.GCM.seal(json, using: deriveKey(password: password, salt: salt))
            guard let combined = sealed.combined else { throw AppError.backup("加密失敗") }
            env = BackupEnvelope(encrypted: true, salt: salt.base64EncodedString(), payload: combined.base64EncodedString())
        } else {
            env = BackupEnvelope(encrypted: false, salt: nil, payload: String(decoding: json, as: UTF8.self))
        }
        return try encoder.encode(env)
    }

    static func isEncrypted(_ data: Data) -> Bool {
        (try? decoder.decode(BackupEnvelope.self, from: data))?.encrypted ?? false
    }

    static func decode(_ data: Data, password: String?) throws -> BackupPayload {
        let env: BackupEnvelope
        do { env = try decoder.decode(BackupEnvelope.self, from: data) } catch {
            throw AppError.backup("不是有效的備份檔")
        }
        let json: Data
        if env.encrypted {
            guard let password, !password.isEmpty else { throw AppError.backup("此備份檔有密碼，請輸入備份密碼") }
            guard let saltB64 = env.salt, let salt = Data(base64Encoded: saltB64),
                  let combined = Data(base64Encoded: env.payload) else { throw AppError.backup("備份檔已損毀") }
            do {
                let box = try AES.GCM.SealedBox(combined: combined)
                json = try AES.GCM.open(box, using: deriveKey(password: password, salt: salt))
            } catch {
                throw AppError.backup("密碼錯誤或檔案已損毀")
            }
        } else {
            json = Data(env.payload.utf8)
        }
        do { return try decoder.decode(BackupPayload.self, from: json) } catch {
            throw AppError.backup("備份內容格式不符：\(error.localizedDescription)")
        }
    }

    /// 自動備份資料夾：~/Downloads/StockRadar（刪除 App 後檔案仍在）
    static var autoBackupDirectory: URL {
        FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("StockRadar", isDirectory: true)
    }

    /// 寫入自動備份並只保留最近 keep 份
    @discardableResult
    static func writeAutoBackup(_ data: Data, directory: URL = autoBackupDirectory, keep: Int = 3, now: Date = Date()) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let name = "StockRadar-\(Fmt.dateFormatter("yyyyMMdd-HHmmss").string(from: now)).json"
        let url = directory.appendingPathComponent(name)
        try data.write(to: url, options: .atomic)
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("StockRadar-") && $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
        for old in files.dropFirst(keep) { try? FileManager.default.removeItem(at: old) }
        Log.app.info("自動備份完成：\(url.path, privacy: .public)")
        return url
    }
}
