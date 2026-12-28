import CommonCrypto
import CryptoKit
import Foundation

/// The backup file (.hubbackup), format 1. All integers are big-endian.
///
///     "HUBBACKUP\n" | UInt32 header length | header JSON (BackupHeader, never encrypted) | body
///
/// The body is one byte stream, the payload: UInt32 manifest length | manifest JSON (BackupManifest) |
/// each entry's bytes in manifest order. Unencrypted, the body is the payload followed by the SHA-256 of
/// everything before it, which catches damage (not a deliberate edit). Encrypted, the body is the payload
/// in chunks, each as UInt32 length | UInt8 last | AES-256-GCM (12 byte nonce, ciphertext, 16 byte tag),
/// authenticated with SHA-256(magic, length, header) | UInt64 chunk number | last, so no byte of the file
/// can be changed, moved or cut off unnoticed. The key is PBKDF2-HMAC-SHA256 of the password with the
/// header's salt and iterations.
public struct BackupHeader: Codable, Equatable, Sendable {
    public static let currentFormat = 1

    public struct Encryption: Codable, Equatable, Sendable {
        public var kdf = "PBKDF2-HMAC-SHA256"
        public var iterations: Int
        public var salt: Data
        public var cipher = "AES-256-GCM"
    }

    public var format: Int
    /// ISO 8601.
    public var createdAt: String
    public var appVersion: String
    public var appBuild: String
    public var encryption: Encryption?

    public init(createdAt: String, appVersion: String, appBuild: String, encryption: Encryption? = nil) {
        format = Self.currentFormat
        self.createdAt = createdAt; self.appVersion = appVersion; self.appBuild = appBuild; self.encryption = encryption
    }
}

public struct BackupManifest: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        /// "ApplicationSupport/Hub/plan.json", or "@settings" or "@keychain".
        public var path: String
        public var size: Int
        public var sha256: String
    }
    /// Something the owner can recognise, such as 12 to-dos.
    public struct Count: Codable, Equatable, Sendable {
        public var name: String
        public var count: Int
        public init(name: String, count: Int) { self.name = name; self.count = count }
    }
    public var entries: [Entry]
    public var counts: [Count]
    /// Secrets the phone held that this file does not.
    public var leftOut: [String]
}

public enum BackupError: Error, Equatable, LocalizedError {
    case notABackup
    case newerFormat
    case needsPassword
    case wrongPassword
    case damaged
    case changedWhileReading(String)
    case notPutBack
    case unusableAmount

    public var errorDescription: String? {
        switch self {
        case .notABackup: "This file is not a Hub backup."
        case .newerFormat: "This backup was made by a newer Hub. Update Hub, then restore."
        case .needsPassword: "This backup is protected. Enter its password."
        case .wrongPassword: "That password does not open this backup, or the file is damaged."
        case .damaged: "This backup is damaged or was changed. Nothing on the \(HubDevice.phone) was touched."
        case .changedWhileReading(let path): "\(path) changed while it was being backed up. Try again."
        case .notPutBack: "The restore stopped part way. Close Hub and open it again to put things back."
        case .unusableAmount:
            "This backup holds an amount larger than Hub keeps (over ₹1 lakh crore). Nothing on the \(HubDevice.phone) was touched."
        }
    }
}

enum BackupFormat {
    static let magic = Data("HUBBACKUP\n".utf8)
    static let chunkSize = 1 << 20
    static let defaultIterations = 600_000

    static func bytes<T: FixedWidthInteger>(_ value: T) -> Data { withUnsafeBytes(of: value.bigEndian) { Data($0) } }
    static func number(_ data: Data) -> Int { data.reduce(0) { $0 << 8 | Int($1) } }
    static func hex<D: Sequence>(_ digest: D) -> String where D.Element == UInt8 { digest.map { String(format: "%02x", $0) }.joined() }

    static func key(password: String, encryption: BackupHeader.Encryption) throws -> SymmetricKey {
        // A file may ask for any number of rounds; each costs time on the phone.
        guard encryption.kdf == "PBKDF2-HMAC-SHA256", encryption.cipher == "AES-256-GCM",
              (1...10_000_000).contains(encryption.iterations), !encryption.salt.isEmpty else { throw BackupError.damaged }
        var key = [UInt8](repeating: 0, count: 32)
        let secret = Array(password.precomposedStringWithCanonicalMapping.utf8).map { CChar(bitPattern: $0) }
        let salt = [UInt8](encryption.salt)
        let status = CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), secret, secret.count, salt, salt.count,
                                          CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(encryption.iterations),
                                          &key, key.count)
        guard status == kCCSuccess else { throw BackupError.damaged }
        return SymmetricKey(data: key)
    }

    static func associatedData(_ prefixDigest: Data, chunk: Int, last: Bool) -> Data {
        prefixDigest + bytes(UInt64(chunk)) + Data([last ? 1 : 0])
    }
}

/// Writes a backup a piece at a time, so a video never has to fit in memory.
final class BackupWriter {
    private let handle: FileHandle
    private var hash = SHA256()
    private var key: SymmetricKey?
    private var prefixDigest = Data()
    private var pending = Data()
    private var chunk = 0

    init(url: URL, header: BackupHeader, password: String?) throws {
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        handle = try FileHandle(forWritingTo: url)
        let encoded = try JSONEncoder().encode(header)
        let prefix = BackupFormat.magic + BackupFormat.bytes(UInt32(encoded.count)) + encoded
        try emit(prefix)
        if let encryption = header.encryption {
            guard let password else { throw BackupError.needsPassword }
            key = try BackupFormat.key(password: password, encryption: encryption)
            prefixDigest = Data(SHA256.hash(data: prefix))
        }
    }

    private func emit(_ data: Data) throws {
        hash.update(data: data)
        try handle.write(contentsOf: data)
    }

    func write(_ data: Data) throws {
        guard key != nil else { return try emit(data) }
        pending.append(data)
        while pending.count > BackupFormat.chunkSize {
            try seal(pending.prefix(BackupFormat.chunkSize), last: false)
            pending = Data(pending.dropFirst(BackupFormat.chunkSize))
        }
    }

    private func seal(_ plain: Data, last: Bool) throws {
        guard let key else { return }
        let box = try AES.GCM.seal(plain, using: key,
                                   authenticating: BackupFormat.associatedData(prefixDigest, chunk: chunk, last: last))
        guard let sealed = box.combined else { throw BackupError.damaged }
        try handle.write(contentsOf: BackupFormat.bytes(UInt32(sealed.count)) + Data([last ? 1 : 0]) + sealed)
        chunk += 1
    }

    func finish() throws {
        if key != nil { try seal(pending, last: true) } else { try handle.write(contentsOf: Data(hash.finalize())) }
        try handle.close()
    }
}

/// Reads a backup back. `finish` must succeed before anything read is trusted.
final class BackupReader {
    let header: BackupHeader
    private let handle: FileHandle
    private let prefix: Data
    private var hash = SHA256()
    private var key: SymmetricKey?
    private var buffer = Data()
    private var chunk = 0
    private var sawLast = false

    /// The header alone, to say whether a password is needed. Refuses a newer format first.
    static func header(of url: URL) throws -> BackupHeader {
        try BackupReader(url: url, password: nil, headerOnly: true).header
    }

    convenience init(url: URL, password: String?) throws {
        try self.init(url: url, password: password, headerOnly: false)
    }

    private init(url: URL, password: String?, headerOnly: Bool) throws {
        handle = try FileHandle(forReadingFrom: url)
        let start = (try handle.read(upToCount: BackupFormat.magic.count + 4)) ?? Data()
        guard start.count == BackupFormat.magic.count + 4, start.prefix(BackupFormat.magic.count) == BackupFormat.magic else {
            throw BackupError.notABackup
        }
        let length = BackupFormat.number(start.suffix(4))
        guard length > 0, length < 1 << 16, let encoded = try handle.read(upToCount: length), encoded.count == length else {
            throw BackupError.damaged
        }
        struct Format: Decodable { let format: Int }
        guard let version = try? JSONDecoder().decode(Format.self, from: encoded).format else { throw BackupError.damaged }
        guard version <= BackupHeader.currentFormat else { throw BackupError.newerFormat }
        guard version == BackupHeader.currentFormat, let decoded = try? JSONDecoder().decode(BackupHeader.self, from: encoded) else {
            throw BackupError.damaged
        }
        header = decoded
        prefix = start + encoded
        hash.update(data: prefix)
        guard !headerOnly, let encryption = header.encryption else { return }
        guard let password, !password.isEmpty else { throw BackupError.needsPassword }
        key = try BackupFormat.key(password: password, encryption: encryption)
    }

    deinit { try? handle.close() }

    private func exactly(_ count: Int) throws -> Data {
        var data = Data()
        while data.count < count {
            guard let more = try handle.read(upToCount: count - data.count), !more.isEmpty else { throw BackupError.damaged }
            data.append(more)
        }
        return data
    }

    /// The next `count` bytes of the payload.
    func read(_ count: Int) throws -> Data {
        guard let key else {
            let data = try exactly(count)
            hash.update(data: data)
            return data
        }
        while buffer.count < count {
            guard !sawLast else { throw BackupError.damaged }
            let length = BackupFormat.number(try exactly(4))
            let last = try exactly(1).first == 1
            guard length >= 28, length <= BackupFormat.chunkSize + 28 else { throw BackupError.damaged }
            do {
                let box = try AES.GCM.SealedBox(combined: try exactly(length))
                let associated = BackupFormat.associatedData(Data(SHA256.hash(data: prefix)), chunk: chunk, last: last)
                buffer.append(try AES.GCM.open(box, using: key, authenticating: associated))
            } catch {
                // The first chunk failing is what a wrong password looks like.
                throw chunk == 0 ? BackupError.wrongPassword : BackupError.damaged
            }
            chunk += 1
            sawLast = last
        }
        let data = Data(buffer.prefix(count))
        buffer = Data(buffer.dropFirst(count))
        return data
    }

    /// Checks the file ends where the manifest says it does, and unencrypted, that its digest matches.
    func finish() throws {
        if key == nil {
            let expected = Data(hash.finalize())
            guard try exactly(32) == expected else { throw BackupError.damaged }
        } else {
            // The writer never leaves the last chunk empty, so a whole payload has already read it.
            guard sawLast, buffer.isEmpty else { throw BackupError.damaged }
        }
        guard (try handle.read(upToCount: 1) ?? Data()).isEmpty else { throw BackupError.damaged }
    }
}
