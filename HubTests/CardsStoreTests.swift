import Foundation
import XCTest
import HubCore
@testable import Hub

/// cards.json seeding, the no-overwrite rule and the promise that plan.json is never touched.
final class CardsStoreTests: XCTestCase {
    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func seed(_ ids: [String], terms: [String] = []) -> CardsSeed {
        CardsSeed(profiles: ids.enumerated().map { i, id in
            CardProfile(id: id, productKey: "axis-airtel", nickname: "Card \(id)", last4: String(format: "%04d", 9000 + i))
        }, maskTerms: terms)
    }

    @MainActor func testExampleSeedIsShownButNotWrittenUntilAChange() throws {
        let directory = try temporaryDirectory()
        let store = CardsStore(directory: directory, seed: (try CardsSeed.bundledExample(), false))
        XCTAssertEqual(store.seedKind, .example)
        XCTAssertFalse(store.workspace.profiles.isEmpty)
        XCTAssertNil(store.persistenceMessage)
        let file = directory.appendingPathComponent("cards.json")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "the example seed alone never creates cards.json")

        try store.setChasing("annual-spend", chasing: false, cardId: "icici-coral")
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        let restored = CardsStore(directory: directory, seed: (try CardsSeed.bundledExample(), false))
        XCTAssertEqual(restored.workspace, store.workspace)
        XCTAssertEqual(restored.workspace.profile(id: "icici-coral")?.chasingMilestoneIds, [])
    }

    @MainActor func testPersonalSeedIsWrittenOnFirstLaunch() throws {
        let directory = try temporaryDirectory()
        let store = CardsStore(directory: directory, seed: (seed(["a", "b"], terms: ["Synthetic Name"]), true))
        XCTAssertEqual(store.seedKind, .personal)
        let saved = try JSONDecoder().decode(CardsWorkspace.self, from: Data(contentsOf: directory.appendingPathComponent("cards.json")))
        XCTAssertEqual(saved.profiles.map(\.id), ["a", "b"])
        XCTAssertEqual(saved.maskTerms, ["Synthetic Name"])
    }

    @MainActor func testSeedOnlyAddsWhatTheSavedFileIsMissing() throws {
        let directory = try temporaryDirectory()
        let first = CardsStore(directory: directory, seed: (seed(["a"]), true))
        try first.update { ws in
            var copy = ws
            copy.profiles[0].nickname = "Owner renamed"
            copy.profiles[0].creditLimitINR = 12_345
            return copy
        }
        var later = seed(["a", "b"], terms: ["New Term"])
        later.profiles[0].nickname = "Seed name"
        let second = CardsStore(directory: directory, seed: (later, true))
        XCTAssertEqual(second.workspace.profiles.map(\.id), ["a", "b"])
        XCTAssertEqual(second.workspace.profile(id: "a")?.nickname, "Owner renamed", "owner data is never overwritten by a seed")
        XCTAssertEqual(second.workspace.profile(id: "a")?.creditLimitINR, 12_345)
        XCTAssertEqual(second.workspace.maskTerms, ["New Term"])
        let saved = try JSONDecoder().decode(CardsWorkspace.self, from: Data(contentsOf: directory.appendingPathComponent("cards.json")))
        XCTAssertEqual(saved, second.workspace, "the added profile is saved")
    }

    @MainActor func testWhatTheOwnerOrAnImportRemovedIsNotSeededAgainOnRelaunch() throws {
        let directory = try temporaryDirectory()
        let manual = CardImporter.manualTransaction(cardId: "a", date: "2026-10-14", description: "Synthetic bill", amountINR: 500)
        var personal = seed(["a"], terms: ["Synthetic Name", "Synthetic Road"])
        personal.transactions = [manual]
        let first = CardsStore(directory: directory, seed: (personal, true))
        XCTAssertTrue(first.workspace.transactions.contains { $0.id == manual.id })

        let statement = StatementExtraction(cardLast4: "9000", kind: .monthly, periodStart: "2026-10-12", periodEnd: "2026-11-11",
                                            transactions: [StatementExtractionTransaction(date: "2026-10-15", description: "SYNTHETIC BILL",
                                                                                          amount: 500)])
        let imported = try CardImporter.importStatement(statement, into: first.workspace, importedAt: "", model: nil)
        XCTAssertEqual(imported.supersededManual.map(\.id), [manual.id])
        try first.replace(with: imported.workspace)
        try first.setMaskTerms(["Synthetic Name"])

        personal.profiles.append(CardProfile(id: "new-card", productKey: "kiwi-neon", nickname: "New", last4: "9100"))
        let second = CardsStore(directory: directory, seed: (personal, true))
        XCTAssertFalse(second.workspace.transactions.contains { $0.id == manual.id }, "the superseded row stays gone")
        XCTAssertEqual(second.workspace.transactions.filter { $0.amountINR == 500 }.count, 1, "no double count")
        XCTAssertEqual(second.workspace.maskTerms, ["Synthetic Name"], "the deleted term stays deleted")
        XCTAssertEqual(second.workspace.profiles.map(\.id), ["a", "new-card"], "a card new in the seed is still added")
    }

    @MainActor func testExampleSeedNeverExtendsASavedFile() throws {
        let directory = try temporaryDirectory()
        let personal = CardsStore(directory: directory, seed: (seed(["mine"]), true))
        XCTAssertEqual(personal.workspace.profiles.map(\.id), ["mine"])
        let bytes = try Data(contentsOf: directory.appendingPathComponent("cards.json"))
        let example = CardsStore(directory: directory, seed: (try CardsSeed.bundledExample(), false))
        XCTAssertEqual(example.workspace.profiles.map(\.id), ["mine"])
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent("cards.json")), bytes)
    }

    @MainActor func testPlanJSONIsByteIdenticalAfterCardsLaunchAndSave() throws {
        let directory = try temporaryDirectory()
        let plan = directory.appendingPathComponent("plan.json")
        let original = Data("{\"schemaVersion\": 1, \"note\": \"written before launch\"}\n".utf8)
        try original.write(to: plan)
        let attributes = try FileManager.default.attributesOfItem(atPath: plan.path)

        let store = CardsStore(directory: directory, seed: (seed(["a"]), true))
        try store.setMaskTerms(["Synthetic Street"])
        _ = CardsStore(directory: directory, seed: (try CardsSeed.bundledExample(), false))

        XCTAssertEqual(try Data(contentsOf: plan), original)
        let after = try FileManager.default.attributesOfItem(atPath: plan.path)
        XCTAssertEqual(after[.modificationDate] as? Date, attributes[.modificationDate] as? Date)
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
        XCTAssertEqual(names, ["cards.json", "plan.json"])
    }

    @MainActor func testUnreadableSavedCardsKeepTheirBytes() throws {
        let directory = try temporaryDirectory()
        let file = directory.appendingPathComponent("cards.json")
        let broken = Data("{not cards".utf8)
        try broken.write(to: file)
        let store = CardsStore(directory: directory, seed: (seed(["a"]), true))
        XCTAssertNotNil(store.persistenceMessage)
        XCTAssertEqual(try Data(contentsOf: file), broken, "a broken file is not overwritten at launch")
        let backups = try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.hasPrefix("unreadable-cards-") }
        XCTAssertEqual(backups.count, 1)
    }

    /// A file that decodes but fails validation is the owner's data: shown as saved, never replaced by
    /// the seed. An override that fails is set aside, not dropped.
    @MainActor func testAnInvalidOverrideIsSetAsideAndTheOwnersDataStays() throws {
        let directory = try temporaryDirectory()
        let file = directory.appendingPathComponent("cards.json")
        let catalog = try CardRulesCatalog.bundled()
        var inflated = try XCTUnwrap(catalog.ruleSet(for: "axis-airtel"))
        let i = try XCTUnwrap(inflated.earn.firstIndex { $0.rate == 0.25 })
        inflated.earn[i].rate = 25
        let row = CardImporter.manualTransaction(cardId: "a", date: "2026-10-14", description: "Synthetic shop", amountINR: 700)
        let owner = CardsWorkspace(profiles: seed(["a"]).profiles, transactions: [row],
                                   ruleOverrides: [CardRuleOverride(productKey: "axis-airtel", current: inflated, approvedOn: "2026-11-01")],
                                   maskTerms: ["Synthetic Name"])
        let bytes = try JSONEncoder().encode(owner)
        try bytes.write(to: file)

        let store = CardsStore(directory: directory, seed: (seed(["a"]), true), catalog: catalog)
        XCTAssertEqual(store.workspace.transactions.map(\.id), [row.id], "the owner's rows are shown, not the seed's")
        XCTAssertEqual(store.workspace.maskTerms, ["Synthetic Name"])
        XCTAssertTrue(store.workspace.ruleOverrides.isEmpty)
        XCTAssertEqual(store.workspace.quarantinedOverrides.map(\.productKey), ["axis-airtel"])
        XCTAssertEqual(store.ruleSet(for: store.workspace.profiles[0]), catalog.ruleSet(for: "axis-airtel"), "the bundled rules apply")
        XCTAssertTrue(store.persistenceMessage?.contains("set aside") == true, store.persistenceMessage ?? "")
        XCTAssertEqual(try Data(contentsOf: file), bytes, "nothing is written at launch")
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: directory.path).contains { $0.hasPrefix("unreadable-cards-") })

        try store.setMaskTerms(["Synthetic Name", "Synthetic Road"])
        let saved = try JSONDecoder().decode(CardsWorkspace.self, from: Data(contentsOf: file))
        XCTAssertEqual(saved.transactions.map(\.id), [row.id])
        XCTAssertEqual(saved.quarantinedOverrides.first?.current.earn[i].rate, 25, "kept as approved, not applied")
    }

    /// The set-aside warning ends when the owner dismisses it or approves a newer version of the product,
    /// and the saved file shows it.
    @MainActor func testASetAsideVersionIsDroppedOnDismissalOrApproval() throws {
        let directory = try temporaryDirectory()
        let file = directory.appendingPathComponent("cards.json")
        let catalog = try CardRulesCatalog.bundled()
        let bundled = try XCTUnwrap(catalog.ruleSet(for: "axis-airtel"))
        let aside = CardRuleOverride(productKey: "axis-airtel", current: bundled, approvedOn: "")
        let other = CardRuleOverride(productKey: "amazon-icici", current: bundled, approvedOn: "2026-10-01")
        try JSONEncoder().encode(CardsWorkspace(profiles: seed(["a"]).profiles, quarantinedOverrides: [aside, other])).write(to: file)

        let store = CardsStore(directory: directory, seed: (seed(["a"]), true), catalog: catalog)
        XCTAssertEqual(store.workspace.quarantinedOverrides.map(\.productKey), ["axis-airtel", "amazon-icici"])
        try store.update { $0.droppingQuarantined(other) }
        XCTAssertEqual(try JSONDecoder().decode(CardsWorkspace.self, from: Data(contentsOf: file)).quarantinedOverrides.map(\.productKey),
                       ["axis-airtel"])
        try store.update { $0.approving(bundled, on: "2026-11-15") }
        XCTAssertTrue(store.workspace.quarantinedOverrides.isEmpty)
        let saved = try JSONDecoder().decode(CardsWorkspace.self, from: Data(contentsOf: file))
        XCTAssertTrue(saved.quarantinedOverrides.isEmpty)
        XCTAssertEqual(saved.ruleOverrides.map(\.productKey), ["axis-airtel"])
    }

    @MainActor func testAFileWithAnotherProblemIsShownAndNeverOverwritten() throws {
        let directory = try temporaryDirectory()
        let file = directory.appendingPathComponent("cards.json")
        let orphan = CardImporter.manualTransaction(cardId: "gone", date: "2026-10-14", description: "Synthetic shop", amountINR: 700)
        let bytes = try JSONEncoder().encode(CardsWorkspace(profiles: seed(["a"]).profiles, transactions: [orphan]))
        try bytes.write(to: file)
        let store = CardsStore(directory: directory, seed: (seed(["a"]), true))
        XCTAssertEqual(store.workspace.transactions.map(\.id), [orphan.id])
        XCTAssertTrue(store.persistenceMessage?.contains("problem") == true, store.persistenceMessage ?? "")
        XCTAssertThrowsError(try store.setMaskTerms(["Synthetic Name"]), "a save that keeps the problem is refused")
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        try store.removeManualTransaction(id: orphan.id)
        XCTAssertTrue(try JSONDecoder().decode(CardsWorkspace.self, from: Data(contentsOf: file)).transactions.isEmpty,
                      "once the owner removes it, saving works again")
    }

    @MainActor func testInvalidChangeIsRefusedAndNothingChanges() throws {
        let directory = try temporaryDirectory()
        let store = CardsStore(directory: directory, seed: (seed(["a"]), true))
        let before = store.workspace
        XCTAssertThrowsError(try store.update { ws in
            var copy = ws
            copy.profiles[0].last4 = "12x4"
            return copy
        })
        XCTAssertEqual(store.workspace, before)
        XCTAssertNotNil(store.persistenceMessage)
    }

    @MainActor func testManualTransactionRoundTripsAndDuplicatesAreRefused() throws {
        let directory = try temporaryDirectory()
        let store = CardsStore(directory: directory, seed: (seed(["a"]), true))
        let row = CardImporter.manualTransaction(cardId: "a", date: "2026-11-10", description: "Synthetic shop", amountINR: 250)
        try store.addManualTransaction(row)
        XCTAssertThrowsError(try store.addManualTransaction(row))
        XCTAssertEqual(store.workspace.transactions.filter(\.isProvisional).count, 1)
        try store.removeManualTransaction(id: row.id)
        XCTAssertTrue(store.workspace.transactions.isEmpty)
    }

    func testBundledSeedIsTheExampleInTheTestBuild() async throws {
        let source = await MainActor.run { CardsStore.bundledSeed() }
        XCTAssertFalse(source.isPersonal, "CardsPersonal.json must never be in a non-personal build")
        XCTAssertNil(Bundle.main.url(forResource: "CardsPersonal", withExtension: "json"))
    }
}
