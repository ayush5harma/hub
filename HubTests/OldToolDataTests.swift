import Foundation
import XCTest
import HubCore
@testable import Hub

/// The purchase tools are gone; everything they saved must survive them. Fictional values only.
final class OldToolDataTests: XCTestCase {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    /// A plan carrying something in every field the removed screens wrote.
    @MainActor private func fullPlan() throws -> PlanData {
        var plan = PlanStore(directory: try directory()).data
        plan.meetingDate = "2026-10-18"
        plan.meetingNotes = "Fictional meeting note"
        plan.generalNotes = "Fictional general note"
        plan.negotiationTarget = 9_000_000
        plan.maximumOffer = 9_500_000
        plan.selectedBankID = "fictional-bank"
        plan.inputs.stampDuty = 700_000
        plan.inputs.registrationFee = 300_000
        plan.inputs.tokenRequested = 100_000
        plan.inputs.alreadyPaid = 100_000
        plan.inputs.registeredAgreement = true
        plan.inputs.isPromoterSale = false
        plan.banks = [BankOffer(id: "fictional-bank", name: "Example Bank", product: "Home loan", rate: 8.5, quotedOn: "2026-10-01",
                                questions: ["Is the rate floating?"], sourceURLs: ["https://example.com"], notes: "Fictional")]
        plan.evidence = [EvidenceItem(id: "e1", title: "Fictional deed", summary: "Seen", status: .documentVerified,
                                      asOf: "2026-10-02", source: "Fictional advocate", important: true)]
        plan.furniture = [FurnitureItem(id: "f1", name: "Wardrobe", disposition: "Included", agreedValue: 20_000, confirmed: true,
                                        notes: "Fictional")]
        var payment = PaymentMilestone()
        payment.id = "p1"; payment.title = "Token"; payment.date = "2026-10-19"; payment.grossAmount = 100_000
        payment.tdsWithheld = 1_000; payment.paid = true; payment.receipt = "R-1"; payment.note = "Fictional"
        plan.payments = [payment]
        var snag = SnagItem()
        snag.id = "s1"; snag.room = "Kitchen"; snag.issue = "Loose tile"
        plan.snags = [snag]
        plan.tasks = [JourneyTask(id: "t1", stage: .meeting, title: "Old check", detail: "Fictional", complete: true,
                                  notes: "Seen", retired: true)]
        var workspace = DecisionWorkspace.empty
        workspace.tokenOptions = [TokenOption(id: "o1", title: "Builder's request", amount: 200_000, refundable: false,
                                              refundTerms: "Fictional")]
        workspace.protections[0].evidence = "Fictional letter"
        workspace.protections[0].confirmed = true
        workspace.scenarios = [PurchaseScenario(id: "c1", title: "Case 1", notes: "Fictional", asOf: "2026-10-03", inputs: plan.inputs,
                                                funding: [ScenarioFunding(id: "r1", title: "Savings", amount: 500_000)])]
        workspace.bankTerms = [BankDecisionTerms(id: "b1", bankID: "fictional-bank", processingFee: 5_000, conditions: "Fictional")]
        workspace.meetingOutcome = "Await the written clause"
        workspace.nextAction = "Send the draft"
        plan.decisionWorkspace = workspace
        var preparation = MeetingPreparation()
        preparation.referenceBrief = [MeetingReference(id: "m1", title: "Brief", summary: "Fictional", asOf: "2026-10-04",
                                                       status: .reported, source: "Fictional")]
        preparation.outcome = "Agreed"
        preparation.nextAction = "Register"
        plan.meetingPreparation = preparation
        var review = PropertyReviewData()
        review.status = "Reviewed"; review.asOf = "2026-10-05"; review.summary = "Fictional"
        review.approvedPlotSqM = 100
        review.reportSections = [PropertyReviewSection(id: "a1", title: "Layout approval", body: "Fictional")]
        review.comparables = [PropertyComparable(id: "k1", title: "Fictional listing", askingPrice: 9_800_000)]
        review.valuationInputs.landAreaSqFt = 1_000
        plan.propertyReview = review
        return plan
    }

    @MainActor func testAPlanWithEveryOldToolsDataSavesBackByteForByte() throws {
        let folder = try directory()
        let file = folder.appendingPathComponent("plan.json")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        // The first load may add the modules this build ships; the plan it saves is the starting point.
        try encoder.encode(try fullPlan()).write(to: file)
        let first = PlanStore(directory: folder)
        first.data = first.data
        let saved = try Data(contentsOf: file)

        let second = PlanStore(directory: folder)
        second.data = second.data
        XCTAssertNil(second.persistenceMessage)
        XCTAssertEqual(try Data(contentsOf: file), saved)

        let kept = second.data
        XCTAssertEqual(kept.decisionWorkspace?.scenarios.first?.funding.first?.amount, 500_000)
        XCTAssertEqual(kept.decisionWorkspace?.tokenOptions.first?.amount, 200_000)
        XCTAssertEqual(kept.meetingPreparation?.referenceBrief.first?.id, "m1")
        XCTAssertEqual(kept.propertyReview?.comparables.first?.askingPrice, 9_800_000)
        XCTAssertEqual(kept.banks.first?.questions, ["Is the rate floating?"])
        XCTAssertEqual(kept.negotiationTarget, 9_000_000)
    }

    @MainActor func testBeforeYouBoughtShowsWhatTheOldToolsSaved() throws {
        let sections = PurchaseResearchPage.sections(try fullPlan())
        XCTAssertEqual(sections.map(\.title), ["Price and advance", "Banks compared", "Meeting papers", "Safeguards",
                                              "Property review and prices", "Purchase cases"])
        let words = sections.flatMap(\.entries).map { $0.title + " " + $0.text }.joined(separator: "\n")
        for expected in ["Builder's request", "Stated not refundable", "Fictional letter", "Is the rate floating?",
                         "Processing fee", "Fictional listing", "Savings", "Highest offer"] {
            XCTAssertTrue(words.contains(expected), expected)
        }
        var nothingWeighed = PlanData()
        nothingWeighed.inputs.requestedLoan = 0
        XCTAssertFalse(PurchaseResearchPage.hasContent(nothingWeighed))
    }

    @MainActor func testMeetingExportStillIncludesDecisionTermsAndOutcome() throws {
        let store = PlanStore(directory: try directory())
        var workspace = DecisionWorkspace.empty
        workspace.tokenOptions = [TokenOption(id: "test-token", title: "Builder request", amount: 2_000_000, refundable: false)]
        workspace.meetingOutcome = "Await written refund clause"
        store.data.decisionWorkspace = workspace
        let report = try String(contentsOf: store.exportReport(), encoding: .utf8)
        XCTAssertTrue(report.contains("DECISION TOOLS"))
        XCTAssertTrue(report.contains("Await written refund clause"))
        XCTAssertTrue(report.localizedCaseInsensitiveContains("nonrefundable"))
    }
}
