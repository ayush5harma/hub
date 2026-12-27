import Foundation
import Testing
@testable import HubCore

private let password = "Fictional pass 42 é"

/// A fictional workbook big enough to span several 4,096-byte segments.
private func workbook(rows: Int = 200) -> Data {
    let body: TestRows = (0..<rows).map { [.text("Example Person \($0)"), .number(Double($0) * 1.5)] }
    return TestWorkbook.make([("Account Statement", body)], deflate: false)
}

private func unsupported(_ action: () throws -> Data) -> Bool {
    do { _ = try action(); return false } catch OfficeCryptoError.unsupported { return true } catch { return false }
}

@Suite("Workbooks: password protected")
struct OfficeCryptoTests {
    @Test("A workbook comes back byte for byte, at both sector sizes", arguments: [9, 12])
    func roundTrip(shift: Int) throws {
        let plain = workbook()
        #expect(plain.count > 3 * 4_096, "several segments")
        let locked = TestOfficeEncryptor.encrypt(plain, password: password, options: .init(sectorShift: shift))
        #expect(XLSXReader.isEncrypted(locked))
        let opened = try OfficeCrypto.decrypt(locked, password: password)
        #expect(opened == plain)
        #expect(try XLSXReader.sheets(opened).first?.name == "Account Statement")
    }

    @Test("A package small enough for the mini stream, and lengths on either side of a block and a segment", arguments: [
        1, 15, 16, 17, 4_000, 4_095, 4_096, 4_097, 8_192
    ])
    func lengths(count: Int) throws {
        let plain = Data(TestOfficeEncryptor.random(count))
        #expect(try OfficeCrypto.decrypt(TestOfficeEncryptor.encrypt(plain, password: password), password: password) == plain)
    }

    @Test("A package whose FAT is listed past the header's 109 entries reads")
    func difat() throws {
        let plain = Data(TestOfficeEncryptor.random(7_500_000))
        let locked = TestOfficeEncryptor.encrypt(plain, password: password)
        #expect(locked[72] == 1, "the fixture does have a DIFAT sector")
        #expect(try OfficeCrypto.decrypt(locked, password: password) == plain)
    }

    @Test("The count Office writes, 100,000, opens")
    func officeSpinCount() throws {
        let plain = workbook(rows: 5)
        let locked = TestOfficeEncryptor.encrypt(plain, password: password, options: .init(spinCount: 100_000))
        #expect(try OfficeCrypto.decrypt(locked, password: password) == plain)
    }

    @Test("A wrong password is said to be wrong, and nothing is decrypted", arguments: ["", "fictional pass 42 é", "Fictional pass 42 é "])
    func wrongPassword(attempt: String) {
        let locked = TestOfficeEncryptor.encrypt(workbook(rows: 3), password: password)
        #expect(throws: OfficeCryptoError.wrongPassword) { try OfficeCrypto.decrypt(locked, password: attempt) }
    }

    @Test("A container cut short at any sector is a worded error", arguments: [0, 7, 100, 511, 512, 1_024, 4_096, -4_096, -512, -1])
    func truncated(length: Int) {
        let locked = TestOfficeEncryptor.encrypt(workbook(), password: password)
        let cut = locked.prefix(length >= 0 ? length : locked.count + length)
        #expect(unsupported { try OfficeCrypto.decrypt(cut, password: password) })
    }

    @Test("A spin count above 1,000,000 is refused before any hashing")
    func spinCount() {
        let locked = TestOfficeEncryptor.encrypt(workbook(rows: 3), password: password, options: .init(statedSpinCount: 1_000_001))
        #expect(throws: OfficeCryptoError.unsupported("The file asks for 1000001 password rounds, more than this app will run.")) {
            try OfficeCrypto.decrypt(locked, password: password)
        }
    }

    @Test("Standard encryption and a file that is not protected are refused in words")
    func notAgile() {
        let standard = TestOfficeEncryptor.encrypt(workbook(rows: 3), password: password, options: .init(version: (4, 2)))
        #expect(unsupported { try OfficeCrypto.decrypt(standard, password: password) })
        #expect(unsupported { try OfficeCrypto.decrypt(workbook(rows: 3), password: password) })
    }

    @Test("Another hash, key size, cipher or chaining is refused, on either entry", arguments: [
        "md5", "keyDataHash", "passwordKeyBits", "keyDataKeyBits", "cipher", "chaining"
    ])
    func otherSettings(_ name: String) {
        var options = TestOfficeEncryptor.Options()
        switch name {
        case "md5": options.password.hash = "MD5"
        case "keyDataHash": options.keyData.hash = "RIPEMD-160"
        case "passwordKeyBits": options.password.keyBits = 64
        case "keyDataKeyBits": options.keyData.keyBits = 512
        case "cipher": options.cipherAlgorithm = "RC2"
        default: options.cipherChaining = "ChainingModeCFB"
        }
        let locked = TestOfficeEncryptor.encrypt(workbook(rows: 3), password: password, options: options)
        #expect(throws: OfficeCryptoError.unsupported("This file's password protection uses settings this app cannot open.")) {
            try OfficeCrypto.decrypt(locked, password: password)
        }
    }

    typealias Suite_ = TestOfficeEncryptor.Suite

    /// The package's settings and the password entry's: SBI's, mixtures, and hashes shorter than the key.
    @Test("Every accepted hash and key size opens, and the two entries may differ", arguments: [
        (Suite_.sbi, Suite_.sbi),
        (Suite_(), Suite_.sbi),
        (Suite_.sbi, Suite_()),
        (Suite_(hash: "SHA1", keyBits: 256), Suite_(hash: "SHA1", keyBits: 256)),
        (Suite_(hash: "SHA256", keyBits: 192), Suite_(hash: "SHA384", keyBits: 128)),
        (Suite_(hash: "SHA384", keyBits: 256), Suite_(hash: "SHA1", keyBits: 192)),
        (Suite_(hash: "SHA512", keyBits: 128), Suite_(hash: "SHA256", keyBits: 256))
    ])
    func suites(keyData: TestOfficeEncryptor.Suite, entry: TestOfficeEncryptor.Suite) throws {
        let plain = workbook()
        let locked = TestOfficeEncryptor.encrypt(plain, password: password, options: .init(keyData: keyData, password: entry))
        #expect(try OfficeCrypto.decrypt(locked, password: password) == plain)
        #expect(throws: OfficeCryptoError.wrongPassword) { try OfficeCrypto.decrypt(locked, password: "Fictional") }
    }

    @Test("SBI's settings with its 100,000 rounds open")
    func sbiSettings() throws {
        let plain = workbook(rows: 5)
        let options = TestOfficeEncryptor.Options(spinCount: 100_000, keyData: .sbi, password: .sbi)
        #expect(try OfficeCrypto.decrypt(TestOfficeEncryptor.encrypt(plain, password: password, options: options), password: password) == plain)
    }

    // Known answers made apart from both the reader and the test encryptor, with Python's hashlib for the
    // hashes and the openssl command for AES-CBC: password "Fictional known answer", password salt bytes
    // 0...15, key data salt 100...115, verifier 200...215, package key 32 upwards, SHA-1 throughout.
    @Test("A container built from independently computed values opens", arguments: [
        KnownAnswer(keyBits: 128, spinCount: 100_000, input: "Xpm1NNWOfcTTWP4cgxt8ag==",
                    value: "ND1SfFuGaBfRZHXmeXiwtkXvSAawAteBfHG1v9OfvFo=", keyValue: "Uv7mRBOfhDH54RgK9ujxbQ==",
                    package: "JwAAAAAAAACeo3kNB+TvhmP6xW0h5k/lWm0HnzDWk4FItO+1oU9gYms2SqwcB0ImzaPeduXk8mU="),
        // A 20-byte hash for a 32-byte key: the rest is 0x36.
        KnownAnswer(keyBits: 256, spinCount: 1_000, input: "pofK/B+wWyZxos8rZeCb/A==",
                    value: "qEdcOu2gPj/0NaV6+2PoMSA543tJouAiGiGLhAcOHPw=", keyValue: "aCO03h+zkIoBWRSkxjekkoyQl2GRoeQTerEk7lvBbjM=",
                    package: "JwAAAAAAAABnm2lTnUM3ziDL3+fLLKfY5thh0nqqkwkP+y7SHJ2Ft/LjyDILxrf6m4/v9cBjQ4A=")
    ])
    func knownAnswer(_ known: KnownAnswer) throws {
        let shared = "saltSize=\"16\" blockSize=\"16\" keyBits=\"\(known.keyBits)\" hashSize=\"20\" cipherAlgorithm=\"AES\" "
            + "cipherChaining=\"ChainingModeCBC\" hashAlgorithm=\"SHA1\""
        let xml = TestOfficeEncryptor.descriptor(
            keyData: "\(shared) saltValue=\"ZGVmZ2hpamtsbW5vcHFycw==\"",
            encryptedKey: "spinCount=\"\(known.spinCount)\" \(shared) saltValue=\"AAECAwQFBgcICQoLDA0ODw==\" "
                + "encryptedVerifierHashInput=\"\(known.input)\" encryptedVerifierHashValue=\"\(known.value)\" "
                + "encryptedKeyValue=\"\(known.keyValue)\"")
        let info: [UInt8] = [4, 0, 4, 0, 0x40, 0, 0, 0] + Array(xml.utf8)
        let package = try #require(Data(base64Encoded: known.package))
        let locked = Data(TestOfficeEncryptor.compound([("EncryptionInfo", info), ("EncryptedPackage", Array(package))], shift: 9))
        let opened = try OfficeCrypto.decrypt(locked, password: "Fictional known answer")
        #expect(String(decoding: opened, as: UTF8.self) == "Fictional known answer: not a workbook.")
    }

    struct KnownAnswer: Sendable, CustomTestStringConvertible {
        let keyBits: Int, spinCount: Int
        let input: String, value: String, keyValue: String, package: String
        var testDescription: String { "SHA1/\(keyBits)" }
    }

    @Test("A package above the workbook limit, or one claiming more than it holds, is refused")
    func sizes() {
        let locked = TestOfficeEncryptor.encrypt(workbook(), password: password)
        #expect(unsupported { try OfficeCrypto.decrypt(locked, password: password, limits: .init(fileBytes: 5_000, unpackedBytes: 1 << 20)) })
        for stated in [1 << 40, -1, 100_000] {
            let lying = TestOfficeEncryptor.encrypt(workbook(), password: password, options: .init(statedLength: stated))
            #expect(unsupported { try OfficeCrypto.decrypt(lying, password: password) }, "\(stated)")
        }
    }

    @Test("Only a protected workbook is called encrypted, and the sheet reader says so rather than not a workbook")
    func detection() {
        let locked = TestOfficeEncryptor.encrypt(workbook(rows: 3), password: password)
        #expect(!XLSXReader.isEncrypted(workbook(rows: 3)))
        #expect(!XLSXReader.isEncrypted(Data()))
        #expect(!XLSXReader.isEncrypted(Data(repeating: 0, count: 2_048)))
        // An old .xls is the same kind of container without the two streams.
        #expect(!XLSXReader.isEncrypted(Data(TestOfficeEncryptor.compound([("Workbook", [1, 2, 3])], shift: 9))))
        #expect(throws: XLSXError.encrypted) { try XLSXReader.firstSheet(locked) }
        #expect(throws: XLSXError.encrypted) { try XLSXReader.sheets(locked) }
    }

    @Test("No damaged byte in the container's own tables crashes or hangs the reader")
    func damaged() {
        let plain = workbook(rows: 40)
        let locked = [UInt8](TestOfficeEncryptor.encrypt(plain, password: password, options: .init(spinCount: 1)))
        // The header, and everything from the mini stream on: mini FAT, directory, FAT.
        let positions = Array(0..<512) + Array(max(512, locked.count - 6 * 512)..<locked.count)
        for position in positions {
            for value: UInt8 in [0x00, 0x01, 0x7F, 0xFE, 0xFF] where locked[position] != value {
                var bytes = locked
                bytes[position] = value
                _ = try? OfficeCrypto.decrypt(Data(bytes), password: password)
                _ = XLSXReader.isEncrypted(Data(bytes))
            }
        }
    }
}
