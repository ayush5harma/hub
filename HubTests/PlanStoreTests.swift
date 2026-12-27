import Foundation
import XCTest
import HubCore
@testable import Hub

final class PlanStoreTests: XCTestCase {
    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testBundledPlansDecodeAndValidate() throws {
        for name in ["ExamplePlan", "PersonalPlan"] {
            guard let url = Bundle.main.url(forResource: name, withExtension: "json") else {
                if name == "ExamplePlan" { XCTFail("Required ExamplePlan.json is missing") }
                continue
            }
            let plan = try PlanData.read(Data(contentsOf: url)).plan
            try PlanValidation.validate(plan)
        }
    }

    func testExampleHomeStatusSummarisesAgainstItsOwnPayments() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "ExamplePlan", withExtension: "json"))
        let plan = try PlanData.read(Data(contentsOf: url)).plan
        let status = try XCTUnwrap(plan.homeStatus)
        let known = Set(plan.payments.map(\.id))
        XCTAssertTrue(Set(status.construction?.paymentIDs ?? []).isSubset(of: known))

        let summary = HomeStatusSummary(status: status, payments: plan.payments, today: "2026-11-16")
        XCTAssertEqual(summary.currentPhase?.id, "construction")
        XCTAssertEqual(summary.drawnTotal, 2_000_000)
        XCTAssertEqual(summary.remainingToDraw, 2_000_000)
        XCTAssertEqual(summary.nextDraw?.id, "draw-3")
        XCTAssertEqual(summary.constructionPaid, 500_000)
        XCTAssertEqual(summary.constructionRemaining, 1_500_000)
        XCTAssertEqual(summary.nextStage?.id, "stage-2")
        XCTAssertEqual(summary.openQuestions.count, 3)
        XCTAssertEqual(summary.overdue.map(\.id), ["draw:draw-2"])
    }

    @MainActor func testUnreadableSavedPlanPreservesOriginalBytes() throws {
        let directory = try temporaryDirectory()
        let original = Data("{broken plan data".utf8)
        let state = directory.appendingPathComponent("plan.json")
        try original.write(to: state)

        let store = PlanStore(directory: directory)
        XCTAssertNotNil(store.persistenceMessage)
        XCTAssertEqual(try Data(contentsOf: state), original)
        let backups = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("unreadable-") }
        XCTAssertEqual(backups.count, 1)
        XCTAssertEqual(try Data(contentsOf: backups[0]), original)
    }

    @MainActor func testEditedPlanSurvivesStoreRestart() throws {
        let directory = try temporaryDirectory()
        let store = PlanStore(directory: directory)
        var edited = store.data
        edited.propertyName = "Persistence check"
        store.data = edited

        XCTAssertNil(store.persistenceMessage)
        let restored = PlanStore(directory: directory)
        XCTAssertEqual(restored.data.propertyName, "Persistence check")
        XCTAssertNil(restored.persistenceMessage)
    }

    @MainActor func testInvalidImportKeepsExistingPlan() throws {
        let directory = try temporaryDirectory()
        let store = PlanStore(directory: directory)
        var edited = store.data
        edited.propertyName = "Existing plan"
        store.data = edited
        edited.schemaVersion = 999
        let incoming = directory.appendingPathComponent("invalid.json")
        try JSONEncoder().encode(edited).write(to: incoming)

        XCTAssertThrowsError(try store.importPlan(from: incoming))
        XCTAssertEqual(store.data.propertyName, "Existing plan")
        XCTAssertEqual(PlanStore(directory: directory).data.propertyName, "Existing plan")
    }

    @MainActor func testValidImportAndResetPreserveBackup() throws {
        let directory = try temporaryDirectory()
        let store = PlanStore(directory: directory)
        let bundledName = PlanStore.bundledPlan().propertyName
        var incomingPlan = store.data
        incomingPlan.propertyName = "Imported plan"
        let incoming = directory.appendingPathComponent("incoming.json")
        try JSONEncoder().encode(incomingPlan).write(to: incoming)

        try store.importPlan(from: incoming)
        XCTAssertEqual(PlanStore(directory: directory).data.propertyName, "Imported plan")
        try store.resetToBundledPlan()
        XCTAssertEqual(store.data.propertyName, bundledName)
        XCTAssertEqual(PlanStore(directory: directory).data.propertyName, bundledName)
        let backups = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertTrue(backups.contains { $0.hasPrefix("before-import-") })
        XCTAssertTrue(backups.contains { $0.hasPrefix("before-reset-") })
    }

    func testFinancialEntryPreservesPrecisionAndGrouping() {
        for number in [0.001, 0.000001, 123.456789, 1234567.891234] {
            XCTAssertEqual(NumericFieldText.parse(NumericFieldText.display(number), percentage: false), number)
        }
        XCTAssertEqual(NumericFieldText.parse("1,000", percentage: false), 1000)
        XCTAssertEqual(NumericFieldText.parse("1,00,000.25", percentage: false), 100000.25)
        XCTAssertEqual(NumericFieldText.parse("12,34,567.89", percentage: false), 1234567.89)
        XCTAssertNil(NumericFieldText.parse("1,5", percentage: false))
        XCTAssertNil(NumericFieldText.parse("nan", percentage: false))
        XCTAssertNil(NumericFieldText.parse("101", percentage: true))
        XCTAssertEqual(NumericFieldText.parse("0.001", percentage: true), 0.001)
    }

    @MainActor func testConsecutiveImportsHaveDistinctBackups() throws {
        let directory = try temporaryDirectory()
        let store = PlanStore(directory: directory)
        let incoming = directory.appendingPathComponent("next.json")
        for name in ["First", "Second", "Third"] {
            var changed = store.data
            changed.propertyName = name
            try JSONEncoder().encode(changed).write(to: incoming)
            try store.importPlan(from: incoming)
        }
        let backups = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            .filter { $0.hasPrefix("before-import-") }
        XCTAssertEqual(backups.count, 3)
        XCTAssertEqual(PlanStore(directory: directory).data.propertyName, "Third")
    }

    @MainActor func testPhotoPathRejectsTraversal() throws {
        let store = PlanStore(directory: try temporaryDirectory())
        XCTAssertNil(store.photoURL("../outside.jpg"))
        XCTAssertNil(store.photoURL("/tmp/outside.jpg"))
        XCTAssertNil(store.photoURL("image.png"))
        XCTAssertNotNil(store.photoURL("local.jpg"))
    }

}
