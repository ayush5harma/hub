import CommonCrypto
import Foundation
import Testing

/// Test only: writes a password-protected workbook the way Office does (MS-OFFCRYPTO agile encryption inside a
/// Compound File Binary), so the reader is exercised on really encrypted bytes. Written apart from the reader
/// and sharing no code with it (it hashes with CommonCrypto, the reader with CryptoKit), but by the same hand:
/// agreement with other software is checked elsewhere.
enum TestOfficeEncryptor {
    /// One of the two parameter sets of a descriptor: the package's, or the password entry's.
    struct Suite: CustomTestStringConvertible, Sendable {
        var hash = "SHA512"
        var keyBits = 256
        var testDescription: String { "\(hash)/\(keyBits)" }
        /// SBI's statements, as measured.
        static let sbi = Suite(hash: "SHA1", keyBits: 128)
    }

    struct Options {
        /// Office writes 100,000; a low count keeps the tests quick.
        var spinCount = 1_000
        /// What the descriptor claims, when a case needs it to differ.
        var statedSpinCount: Int?
        var statedLength: Int?
        var version: (UInt16, UInt16) = (4, 4)
        var keyData = Suite()
        var password = Suite()
        var cipherAlgorithm = "AES"
        var cipherChaining = "ChainingModeCBC"
        var sectorShift = 9
    }

    static func encrypt(_ plain: Data, password: String, options: Options = Options()) -> Data {
        let keySalt = random(16), passwordSalt = random(16), verifier = random(16)
        let secretKey = random(options.keyData.keyBits / 8)
        let entry = options.password, package = options.keyData
        var h = hash(entry.hash, passwordSalt + password.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] })
        for i in 0..<options.spinCount { h = hash(entry.hash, le32(i) + h) }
        func key(_ block: [UInt8]) -> [UInt8] {
            Array((hash(entry.hash, h + block) + [UInt8](repeating: 0x36, count: 64)).prefix(entry.keyBits / 8))
        }
        func padded(_ bytes: [UInt8]) -> [UInt8] { bytes + [UInt8](repeating: 0, count: (16 - bytes.count % 16) % 16) }
        let input = aes(key([0xfe, 0xa7, 0xd2, 0x76, 0x3b, 0x4b, 0x9e, 0x79]), passwordSalt, verifier)
        let value = aes(key([0xd7, 0xaa, 0x0f, 0x6d, 0x30, 0x61, 0x34, 0x4e]), passwordSalt, padded(hash(entry.hash, verifier)))
        let wrapped = aes(key([0x14, 0x6e, 0x0b, 0xe7, 0xab, 0xac, 0xd0, 0xd6]), passwordSalt, padded(secretKey))

        func attributes(_ suite: Suite) -> String {
            "saltSize=\"16\" blockSize=\"16\" keyBits=\"\(suite.keyBits)\" hashSize=\"\(hash(suite.hash, []).count)\" "
                + "cipherAlgorithm=\"\(options.cipherAlgorithm)\" cipherChaining=\"\(options.cipherChaining)\" "
                + "hashAlgorithm=\"\(suite.hash)\""
        }
        let xml = descriptor(keyData: "\(attributes(package)) saltValue=\"\(base64(keySalt))\"",
                             encryptedKey: "spinCount=\"\(options.statedSpinCount ?? options.spinCount)\" \(attributes(entry)) "
                                + "saltValue=\"\(base64(passwordSalt))\" encryptedVerifierHashInput=\"\(base64(input))\" "
                                + "encryptedVerifierHashValue=\"\(base64(value))\" encryptedKeyValue=\"\(base64(wrapped))\"")
        let info = le16(options.version.0) + le16(options.version.1) + le32(0x40) + Array(xml.utf8)

        let bytes = [UInt8](plain)
        var sealed = le64(options.statedLength ?? bytes.count)
        var segment = 0
        while segment * 4_096 < bytes.count {
            let chunk = Array(bytes[(segment * 4_096)..<min(bytes.count, (segment + 1) * 4_096)])
            sealed += aes(secretKey, Array(hash(package.hash, keySalt + le32(segment)).prefix(16)), padded(chunk))
            segment += 1
        }
        return Data(compound([("EncryptionInfo", info), ("EncryptedPackage", sealed)], shift: options.sectorShift))
    }

    /// The XML Office writes, from the attributes of its two entries.
    static func descriptor(keyData: String, encryptedKey: String) -> String {
        """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <encryption xmlns="http://schemas.microsoft.com/office/2006/encryption" xmlns:p="http://schemas.microsoft.com/office/2006/keyEncryptor/password">\
        <keyData \(keyData)/><dataIntegrity encryptedHmacKey="AAAA" encryptedHmacValue="AAAA"/>\
        <keyEncryptors><keyEncryptor uri="http://schemas.microsoft.com/office/2006/keyEncryptor/password">\
        <p:encryptedKey \(encryptedKey)/></keyEncryptor></keyEncryptors></encryption>
        """
    }

    // MARK: Compound File Binary

    /// Streams under 4,096 bytes go in the mini stream, the rest in whole sectors; FAT, then DIFAT, last.
    static func compound(_ streams: [(name: String, data: [UInt8])], shift: Int) -> [UInt8] {
        let size = 1 << shift, perSector = size / 4
        var sectors: [[UInt8]] = []
        var fat: [Int] = []
        let end = 0xFFFF_FFFE, free = 0xFFFF_FFFF
        func chain(_ data: [UInt8]) -> Int {
            guard !data.isEmpty else { return end }
            let first = sectors.count, count = (data.count + size - 1) / size
            for i in 0..<count {
                let piece = Array(data[(i * size)..<min(data.count, (i + 1) * size)])
                sectors.append(piece + [UInt8](repeating: 0, count: size - piece.count))
                fat.append(i == count - 1 ? end : first + i + 1)
            }
            return first
        }
        var mini: [UInt8] = [], miniFat: [Int] = []
        var starts: [Int] = []
        for stream in streams {
            if stream.data.count < 4_096 {
                let first = miniFat.count, count = (stream.data.count + 63) / 64
                for i in 0..<count { miniFat.append(i == count - 1 ? end : first + i + 1) }
                mini += stream.data + [UInt8](repeating: 0, count: count * 64 - stream.data.count)
                starts.append(first)
            } else {
                starts.append(chain(stream.data))
            }
        }
        let miniStart = chain(mini)
        let miniFatBytes = miniFat.flatMap { le32($0) }
        let miniFatStart = chain(miniFatBytes + [UInt8](repeating: 0xFF, count: (size - miniFatBytes.count % size) % size))

        func entry(_ name: String, type: UInt8, right: Int, child: Int, start: Int, length: Int) -> [UInt8] {
            let units = Array(name.utf16)
            var out = units.flatMap { le16($0) } + [UInt8](repeating: 0, count: 64 - units.count * 2)
            out += le16(UInt16((units.count + 1) * 2)) + [type, 1]
            out += le32(free) + le32(right) + le32(child)
            out += [UInt8](repeating: 0, count: 36)
            out += le32(start) + le64(length)
            return out
        }
        var directory = entry("Root Entry", type: 5, right: free, child: 1, start: miniStart, length: mini.count)
        for (index, stream) in streams.enumerated() {
            directory += entry(stream.name, type: 2, right: index + 1 < streams.count ? index + 2 : free, child: free,
                               start: starts[index], length: stream.data.count)
        }
        let directoryStart = chain(directory)

        var fatCount = 0, difatCount = 0
        while true {
            let total = sectors.count + fatCount + difatCount
            let wantedFat = (total + perSector - 1) / perSector
            let wantedDifat = wantedFat > 109 ? (wantedFat - 109 + perSector - 2) / (perSector - 1) : 0
            if wantedFat == fatCount, wantedDifat == difatCount { break }
            fatCount = wantedFat
            difatCount = wantedDifat
        }
        let fatStart = sectors.count, difatStart = fatStart + fatCount
        fat += [Int](repeating: 0xFFFF_FFFD, count: fatCount) + [Int](repeating: 0xFFFF_FFFC, count: difatCount)
        fat += [Int](repeating: free, count: fatCount * perSector - fat.count)
        for i in 0..<fatCount { sectors.append(fat[(i * perSector)..<((i + 1) * perSector)].flatMap { le32($0) }) }
        var spilled = Array((fatStart..<difatStart).dropFirst(109))
        for i in 0..<difatCount {
            var numbers = Array(spilled.prefix(perSector - 1))
            spilled.removeFirst(numbers.count)
            numbers += [Int](repeating: free, count: perSector - 1 - numbers.count)
            numbers.append(i == difatCount - 1 ? end : difatStart + i + 1)
            sectors.append(numbers.flatMap { le32($0) })
        }

        var header: [UInt8] = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1] + [UInt8](repeating: 0, count: 16)
        header += le16(0x3E) + le16(shift == 9 ? 3 : 4) + le16(0xFFFE) + le16(UInt16(shift)) + le16(6) + [UInt8](repeating: 0, count: 6)
        header += le32(shift == 9 ? 0 : (directory.count + size - 1) / size) + le32(fatCount) + le32(directoryStart) + le32(0)
        header += le32(4_096) + le32(miniFat.isEmpty ? end : miniFatStart) + le32((miniFatBytes.count + size - 1) / size)
        header += le32(difatCount > 0 ? difatStart : end) + le32(difatCount)
        let inHeader = (fatStart..<difatStart).prefix(109)
        header += (inHeader + [Int](repeating: free, count: 109 - inHeader.count)).flatMap { le32($0) }
        header += [UInt8](repeating: 0, count: size - header.count)
        return header + sectors.flatMap { $0 }
    }

    // MARK: Primitives

    static func random(_ count: Int) -> [UInt8] { (0..<count).map { _ in UInt8.random(in: .min ... .max) } }
    /// A name the reader should refuse is hashed with SHA-512, so the file can still be written.
    private static func hash(_ name: String, _ bytes: [UInt8]) -> [UInt8] {
        let (function, length): (@convention(c) (UnsafeRawPointer?, CC_LONG, UnsafeMutablePointer<UInt8>?) -> UnsafeMutablePointer<UInt8>?, Int32)
        switch name {
        case "SHA1": (function, length) = (CC_SHA1, CC_SHA1_DIGEST_LENGTH)
        case "SHA256": (function, length) = (CC_SHA256, CC_SHA256_DIGEST_LENGTH)
        case "SHA384": (function, length) = (CC_SHA384, CC_SHA384_DIGEST_LENGTH)
        default: (function, length) = (CC_SHA512, CC_SHA512_DIGEST_LENGTH)
        }
        var digest = [UInt8](repeating: 0, count: Int(length))
        _ = function(bytes, CC_LONG(bytes.count), &digest)
        return digest
    }
    private static func base64(_ bytes: [UInt8]) -> String { Data(bytes).base64EncodedString() }
    private static func le16(_ value: UInt16) -> [UInt8] { [UInt8(value & 0xFF), UInt8(value >> 8)] }
    private static func le32(_ value: Int) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) } }
    private static func le64(_ value: Int) -> [UInt8] { (0..<8).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) } }

    private static func aes(_ key: [UInt8], _ iv: [UInt8], _ plain: [UInt8]) -> [UInt8] {
        // A key size AES does not have (a case the reader must refuse) still has to be written somehow.
        let key = [16, 24, 32].contains(key.count) ? key : Array((key + [UInt8](repeating: 0, count: 32)).prefix(32))
        var out = [UInt8](repeating: 0, count: plain.count)
        var moved = 0
        let status = CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), 0, key, key.count, iv,
                             plain, plain.count, &out, out.count, &moved)
        precondition(status == kCCSuccess && moved == plain.count)
        return out
    }
}
