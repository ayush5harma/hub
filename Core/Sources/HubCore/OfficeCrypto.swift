import CommonCrypto
import CryptoKit
import Foundation

public enum OfficeCryptoError: Error, Equatable, LocalizedError {
    case wrongPassword
    /// A whole sentence: what about the file stops it being opened.
    case unsupported(String)

    public var errorDescription: String? {
        switch self {
        case .wrongPassword: "That password does not open this file."
        case .unsupported(let why): why
        }
    }
}

/// Opens a password-protected workbook, which some banks' statements arrive as (MS-OFFCRYPTO, agile
/// encryption): a Compound File Binary container (MS-CFB) holding a descriptor, `EncryptionInfo`, and the
/// real .xlsx encrypted as `EncryptedPackage`. AES-CBC with any of the three key sizes and SHA-1, -256, -384
/// or -512 is accepted: Office writes SHA-512 and AES-256, but SBI's statements (measured Dec 2026) are SHA-1
/// and AES-128. The package and the password entry name their own settings, which may differ. The password is
/// checked against the file's verifier before anything is decrypted. The descriptor's HMAC is not checked: the
/// zip inside carries a checksum on every part, which the reader verifies.
public enum OfficeCrypto {
    /// Office writes 100,000. A file may ask for any number, and each round costs time on the phone.
    static let spinLimit = 1_000_000

    public static func decrypt(_ data: Data, password: String, limits: XLSXReader.Limits = .standard) throws -> Data {
        // The container adds its tables and the descriptor to the workbook inside it.
        guard data.count <= limits.fileBytes + (1 << 20) else { throw tooLarge }
        guard CompoundFile.matches(data) else { throw OfficeCryptoError.unsupported("This is not a password protected Excel workbook.") }
        let file = try CompoundFile([UInt8](data))
        guard file.has("EncryptionInfo"), file.has("EncryptedPackage") else {
            throw OfficeCryptoError.unsupported("This is not a password protected Excel workbook.")
        }
        let descriptor = try Descriptor(file.stream("EncryptionInfo", limit: 64 << 10))
        let package = try file.stream("EncryptedPackage", limit: limits.fileBytes + 4_096)

        // Sizes are settled before the password is worked, which takes a while.
        guard package.count >= 8 else { throw damaged }
        let stated = (0..<8).reduce(UInt64(0)) { $0 | UInt64(package[$1]) << (8 * $1) }
        guard stated <= UInt64(limits.fileBytes) else { throw tooLarge }
        let length = Int(stated)
        let ciphered = (length + 15) / 16 * 16
        guard ciphered <= package.count - 8 else { throw damaged }

        let entry = descriptor.password, keyData = descriptor.keyData
        let hash = entry.hash.iterated(
            entry.hash(entry.salt + password.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }), rounds: descriptor.spinCount)
        // The password entry's salt is also the IV for the three values it seals.
        func open(_ block: [UInt8], _ sealed: [UInt8]) throws -> [UInt8] {
            // A hash shorter than the key is padded with 0x36.
            let derived = entry.hash(hash + block) + [UInt8](repeating: 0x36, count: kCCKeySizeAES256)
            return try aesDecrypt(sealed[...], key: Array(derived.prefix(entry.keyBytes)), iv: entry.salt)
        }
        let verifier = try open([0xfe, 0xa7, 0xd2, 0x76, 0x3b, 0x4b, 0x9e, 0x79], descriptor.verifierInput)
        let expected = try open([0xd7, 0xaa, 0x0f, 0x6d, 0x30, 0x61, 0x34, 0x4e], descriptor.verifierValue)
        guard entry.hash(verifier).elementsEqual(expected.prefix(entry.hash.size)) else { throw OfficeCryptoError.wrongPassword }
        let secret = Array(try open([0x14, 0x6e, 0x0b, 0xe7, 0xab, 0xac, 0xd0, 0xd6], descriptor.keyValue).prefix(keyData.keyBytes))

        var plain: [UInt8] = []
        plain.reserveCapacity(ciphered)
        var segment = 0
        while segment * 4_096 < ciphered {
            let start = 8 + segment * 4_096
            let end = 8 + min(ciphered, (segment + 1) * 4_096)
            let iv = Array(keyData.hash(keyData.salt + le32(segment)).prefix(kCCBlockSizeAES128))
            plain += try aesDecrypt(package[start..<end], key: secret, iv: iv)
            segment += 1
        }
        return Data(plain.prefix(length))
    }

    private static var tooLarge: OfficeCryptoError { .unsupported("The protected workbook is larger than this app reads.") }
    static var damaged: OfficeCryptoError { .unsupported("The protected workbook is damaged or cut short. Download it again.") }

    private static func le32(_ value: Int) -> [UInt8] {
        (0..<4).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) }
    }

    private static func aesDecrypt(_ sealed: ArraySlice<UInt8>, key: [UInt8], iv: [UInt8]) throws -> [UInt8] {
        guard !sealed.isEmpty, sealed.count % kCCBlockSizeAES128 == 0, iv.count == kCCBlockSizeAES128,
              [kCCKeySizeAES128, kCCKeySizeAES192, kCCKeySizeAES256].contains(key.count) else { throw damaged }
        var out = [UInt8](repeating: 0, count: sealed.count)
        var moved = 0
        let status = sealed.withUnsafeBytes { input in
            CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), 0, key, key.count, iv,
                    input.baseAddress, input.count, &out, out.count, &moved)
        }
        guard status == kCCSuccess, moved == sealed.count else { throw damaged }
        return out
    }

    /// The hashes a descriptor may name.
    private enum Digest: String {
        case sha1 = "SHA1", sha256 = "SHA256", sha384 = "SHA384", sha512 = "SHA512"

        var size: Int {
            switch self {
            case .sha1: Insecure.SHA1.byteCount
            case .sha256: SHA256.byteCount
            case .sha384: SHA384.byteCount
            case .sha512: SHA512.byteCount
            }
        }

        func callAsFunction(_ bytes: [UInt8]) -> [UInt8] {
            switch self {
            case .sha1: Array(Insecure.SHA1.hash(data: bytes))
            case .sha256: Array(SHA256.hash(data: bytes))
            case .sha384: Array(SHA384.hash(data: bytes))
            case .sha512: Array(SHA512.hash(data: bytes))
            }
        }

        /// H = hash(round number + H), `rounds` times from `start`.
        func iterated(_ start: [UInt8], rounds: Int) -> [UInt8] {
            switch self {
            case .sha1: Self.iterate(Insecure.SHA1.self, start, rounds)
            case .sha256: Self.iterate(SHA256.self, start, rounds)
            case .sha384: Self.iterate(SHA384.self, start, rounds)
            case .sha512: Self.iterate(SHA512.self, start, rounds)
            }
        }

        /// Works in two fixed buffers: a file may ask for a million rounds.
        private static func iterate<H: HashFunction>(_: H.Type, _ start: [UInt8], _ rounds: Int) -> [UInt8] {
            var digest = start
            var block = [UInt8](repeating: 0, count: 4 + start.count)
            for round in 0..<rounds {
                block.withUnsafeMutableBytes { target in
                    target.storeBytes(of: UInt32(round).littleEndian, toByteOffset: 0, as: UInt32.self)
                    digest.withUnsafeBytes { UnsafeMutableRawBufferPointer(rebasing: target[4...]).copyMemory(from: $0) }
                }
                digest.withUnsafeMutableBytes { target in
                    H.hash(data: block).withUnsafeBytes { target.copyMemory(from: $0) }
                }
            }
            return digest
        }
    }

    /// The agile descriptor: how the package is encrypted, and the password entry that seals the package's key.
    private struct Descriptor {
        struct Settings {
            let hash: Digest
            let keyBytes: Int
            let salt: [UInt8]
        }

        let keyData: Settings, password: Settings
        let spinCount: Int
        let verifierInput: [UInt8], verifierValue: [UInt8], keyValue: [UInt8]

        init(_ stream: [UInt8]) throws {
            let older = OfficeCryptoError.unsupported("This file uses an older kind of password protection that this app cannot open.")
            // Version 4.4 and then the flags; the XML starts at byte 8. Standard encryption is 2.2, 3.2 or 4.2.
            guard stream.count > 8, Array(stream[0..<4]) == [4, 0, 4, 0] else { throw older }
            let xml = Data(stream[8...])
            let package: [String: String], entry: [String: String]
            do {
                guard let data = try XLSXReader.Elements.collect(xml, named: "keyData", part: "encryption").first,
                      let sealing = try XLSXReader.Elements.collect(xml, named: "encryptedKey", part: "encryption")
                        .first(where: { $0["spinCount"] != nil }) else { throw OfficeCrypto.damaged }
                (package, entry) = (data, sealing)
            } catch is XLSXError {
                throw OfficeCrypto.damaged
            }
            func bytes(_ attributes: [String: String], _ name: String, _ count: Int) throws -> [UInt8] {
                guard let data = attributes[name].flatMap({ Data(base64Encoded: $0) }), data.count == count else { throw OfficeCrypto.damaged }
                return Array(data)
            }
            func settings(_ attributes: [String: String]) throws -> Settings {
                guard attributes["cipherAlgorithm"] == "AES", attributes["cipherChaining"] == "ChainingModeCBC",
                      attributes["blockSize"] == "16", let hash = attributes["hashAlgorithm"].flatMap(Digest.init),
                      let bits = attributes["keyBits"].flatMap(Int.init), [128, 192, 256].contains(bits) else {
                    throw OfficeCryptoError.unsupported("This file's password protection uses settings this app cannot open.")
                }
                return Settings(hash: hash, keyBytes: bits / 8, salt: try bytes(attributes, "saltValue", 16))
            }
            keyData = try settings(package)
            password = try settings(entry)
            guard let rounds = entry["spinCount"].flatMap(Int.init), rounds >= 0 else { throw OfficeCrypto.damaged }
            guard rounds <= OfficeCrypto.spinLimit else {
                throw OfficeCryptoError.unsupported("The file asks for \(rounds) password rounds, more than this app will run.")
            }
            spinCount = rounds
            // Sealed values are whole AES blocks, so a shorter value comes padded.
            func blocks(_ count: Int) -> Int { (count + 15) / 16 * 16 }
            verifierInput = try bytes(entry, "encryptedVerifierHashInput", 16)
            verifierValue = try bytes(entry, "encryptedVerifierHashValue", blocks(password.hash.size))
            keyValue = try bytes(entry, "encryptedKeyValue", blocks(keyData.keyBytes))
        }
    }
}

/// The parts of MS-CFB needed to take two named streams out of a container: the sector allocation table (and
/// the list of its own sectors), the directory, and the mini stream that holds streams under 4,096 bytes.
/// Every sector number comes from the file, so each is bounds checked and no chain is followed for longer than
/// the file has sectors.
private struct CompoundFile {
    private static let signature: [UInt8] = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]
    private static let endOfChain = 0xFFFF_FFFE
    private static let miniSize = 64
    private static let miniCutoff = 4_096

    private struct Entry {
        let name: String
        let type: UInt8
        let start: Int
        let size: UInt64
    }

    private let bytes: [UInt8]
    private let sectorSize: Int
    private let sectorCount: Int
    private var fat: [Int] = []
    private var entries: [Entry] = []

    static func matches(_ data: Data) -> Bool { data.count >= 512 && data.prefix(8).elementsEqual(signature) }

    init(_ bytes: [UInt8]) throws {
        let damaged = OfficeCrypto.damaged
        guard bytes.count >= 512, bytes.starts(with: Self.signature) else { throw damaged }
        self.bytes = bytes
        let major = Self.u16(bytes, 26), shift = Self.u16(bytes, 30)
        guard Self.u16(bytes, 28) == 0xFFFE, (major, shift) == (3, 9) || (major, shift) == (4, 12), Self.u16(bytes, 32) == 6,
              Self.u32(bytes, 56) == Self.miniCutoff else { throw damaged }
        sectorSize = 1 << shift
        // The header takes the first sector's worth of the file.
        sectorCount = max(0, bytes.count / sectorSize - 1)
        let perSector = sectorSize / 4

        let fatSectors = Self.u32(bytes, 44)
        guard fatSectors <= sectorCount else { throw damaged }
        var listed = (0..<109).map { Self.u32(bytes, 76 + $0 * 4) }
        var next = Self.u32(bytes, 68), followed = 0
        while listed.count < fatSectors {
            guard followed < sectorCount else { throw damaged }
            var numbers = try words(sector: next)
            next = numbers.removeLast()
            listed += numbers
            followed += 1
        }
        fat.reserveCapacity(fatSectors * perSector)
        for number in listed.prefix(fatSectors) { fat += try words(sector: number) }

        let directory = try chain(from: Self.u32(bytes, 48), limit: bytes.count)
        for at in stride(from: 0, to: directory.count - 127, by: 128) {
            let length = Self.u16(directory, at + 64)
            let type = directory[at + 66]
            guard type != 0, (2...64).contains(length), length % 2 == 0 else {
                entries.append(Entry(name: "", type: 0, start: 0, size: 0))
                continue
            }
            let units = (0..<(length / 2 - 1)).map { UInt16(Self.u16(directory, at + $0 * 2)) }
            // In version 3 the upper half of the size is not defined.
            let low = UInt64(Self.u32(directory, at + 120))
            let size = major == 3 ? low : low | UInt64(Self.u32(directory, at + 124)) << 32
            entries.append(Entry(name: String(decoding: units, as: UTF16.self), type: type, start: Self.u32(directory, at + 116), size: size))
        }
        guard entries.first?.type == 5 else { throw damaged }
    }

    func has(_ name: String) -> Bool { entries.contains { $0.type == 2 && $0.name == name } }

    func stream(_ name: String, limit: Int) throws -> [UInt8] {
        let damaged = OfficeCrypto.damaged
        guard let entry = entries.first(where: { $0.type == 2 && $0.name == name }), let root = entries.first else { throw damaged }
        guard entry.size <= UInt64(limit) else { throw OfficeCryptoError.unsupported("The protected workbook is larger than this app reads.") }
        let size = Int(entry.size)
        guard size < Self.miniCutoff else {
            let out = try chain(from: entry.start, limit: size)
            guard out.count >= size else { throw damaged }
            return Array(out.prefix(size))
        }
        // A small stream: 64-byte sectors inside the root's stream, chained by the mini FAT.
        guard root.size <= UInt64(bytes.count) else { throw damaged }
        let mini = try chain(from: root.start, limit: Int(root.size))
        let miniFatStart = Self.u32(bytes, 60)
        let miniFat = miniFatStart == Self.endOfChain ? [] : try chain(from: miniFatStart, limit: bytes.count)
        var out: [UInt8] = []
        var next = entry.start
        while out.count < size {
            guard next >= 0, next < miniFat.count / 4, (next + 1) * Self.miniSize <= mini.count else { throw damaged }
            out += mini[(next * Self.miniSize)..<((next + 1) * Self.miniSize)]
            next = Self.u32(miniFat, next * 4)
        }
        return Array(out.prefix(size))
    }

    /// The sectors from `start` to the end of its chain; stops with an error once it holds more than a sector
    /// past `limit` bytes, or has taken more steps than the file has sectors (a chain that loops).
    private func chain(from start: Int, limit: Int) throws -> [UInt8] {
        var out: [UInt8] = []
        var next = start, steps = 0
        while next != Self.endOfChain {
            steps += 1
            guard next < sectorCount, next < fat.count, steps <= sectorCount, out.count < limit else { throw OfficeCrypto.damaged }
            out += bytes[((next + 1) * sectorSize)..<((next + 2) * sectorSize)]
            next = fat[next]
        }
        return out
    }

    private func words(sector: Int) throws -> [Int] {
        guard sector < sectorCount else { throw OfficeCrypto.damaged }
        let start = (sector + 1) * sectorSize
        return stride(from: start, to: start + sectorSize, by: 4).map { Self.u32(bytes, $0) }
    }

    private static func u16(_ b: [UInt8], _ at: Int) -> Int { Int(b[at]) | Int(b[at + 1]) << 8 }
    private static func u32(_ b: [UInt8], _ at: Int) -> Int { u16(b, at) | u16(b, at + 2) << 16 }
}

extension XLSXReader {
    /// Whether the file is a password-protected workbook, so the app knows to ask for the password and to run
    /// `OfficeCrypto.decrypt` before reading. An old .xls is the same kind of container and is not one.
    public static func isEncrypted(_ data: Data) -> Bool {
        guard CompoundFile.matches(data), data.count <= Limits.standard.fileBytes + (1 << 20),
              let file = try? CompoundFile([UInt8](data)) else { return false }
        return file.has("EncryptionInfo") && file.has("EncryptedPackage")
    }
}
