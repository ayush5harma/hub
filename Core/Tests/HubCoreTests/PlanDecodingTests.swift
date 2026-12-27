import XCTest
@testable import HubCore

/// A saved plan must open even when a key is missing or a word is one this build does not know, and
/// an older plan must be upgraded rather than refused. The two sweeps below need no upkeep: a new
/// stored field with no default, or a new enum with no fallback, fails them by name.
final class PlanDecodingTests: XCTestCase {
    /// The keys a row cannot do without: its identity, its money, its rates and the facts that would
    /// have to be invented to fill them. Everything else takes a default.
    private let required: Set<String> = [
        "banks.id", "evidence.id", "holdings.id", "holdings.value", "lots.id", "lots.units", "lots.unitCost",
        "tasks.id", "tasks.link.url", "tasks.liveCheck.landRecord.villageID", "tasks.liveCheck.landRecord.surveys.surveyNo",
        "furniture.id", "payments.grossAmount",
        "meetingPreparation.referenceBrief.id", "meetingPreparation.lenderRouteNotes.id",
        "meetingPreparation.liquidityTokenGuidance.id", "meetingPreparation.agreementAnnexureDraft.id",
        "propertyReview.reportSections.id", "propertyReview.comparables.id",
        // A row of an unknown kind is left out; one with no kind at all is not a row.
        "decisionWorkspace.protections.kind", "financeWorkspace.taxYear.documents.kind",
        "financeWorkspace.taxYear.payments.kind", "ledger.notices.tab",
        "decisionWorkspace.tokenOptions.id", "decisionWorkspace.protections.id", "decisionWorkspace.scenarios.id",
        "decisionWorkspace.scenarios.funding.id", "decisionWorkspace.bankTerms.id",
        "financeWorkspace.cards.id", "financeWorkspace.referenceSections.id",
        "financeWorkspace.heldMoney.id", "financeWorkspace.heldMoney.principal", "financeWorkspace.heldMoney.taxRatePercent",
        "financeWorkspace.heldMoney.rateTables.slabs.ratePercent",
        "financeWorkspace.heldMoney.payments.id", "financeWorkspace.heldMoney.payments.amount",
        "financeWorkspace.heldMoney.statement.balances.balance", "financeWorkspace.heldMoney.statement.interestCredits.amount",
        "financeWorkspace.accounts.id", "financeWorkspace.accounts.balance",
        "financeWorkspace.jobSwitch.leads.id",
        "financeWorkspace.roadmap.openingBalance.amount", "financeWorkspace.roadmap.assumptions.id",
        "financeWorkspace.roadmap.events.id",
        "financeWorkspace.taxYear.year", "financeWorkspace.taxYear.salary.taxableIncome",
        "financeWorkspace.taxYear.salary.taxForYear", "financeWorkspace.taxYear.salary.taxCutToDate",
        "financeWorkspace.taxYear.salary.source", "financeWorkspace.taxYear.payslips.netPay",
        "financeWorkspace.taxYear.payslips.incomeTax", "financeWorkspace.taxYear.payslips.source",
        "financeWorkspace.taxYear.lines.id", "financeWorkspace.taxYear.lines.entries.amount",
        "financeWorkspace.taxYear.lines.source", "financeWorkspace.taxYear.payments.id",
        "financeWorkspace.taxYear.payments.amount", "financeWorkspace.taxYear.payments.source",
        "financeWorkspace.taxYear.documents.id", "financeWorkspace.taxYear.debitNotes.amount",
        "homeStatus.phases.id", "homeStatus.ownership.id", "homeStatus.documents.id", "homeStatus.questions.id",
        "homeStatus.loan.sanctionedAmount", "homeStatus.loan.annualRate", "homeStatus.loan.tenureMonths",
        "homeStatus.loan.moratoriumMonths", "homeStatus.loan.emi", "homeStatus.loan.draws.id",
        "homeStatus.loan.draws.amount", "homeStatus.loan.account.outstanding",
        "homeStatus.loan.account.interest.id", "homeStatus.loan.account.interest.amount",
        "homeStatus.loan.account.payments.id", "homeStatus.loan.account.payments.amount",
        "homeStatus.loan.rateChanges.id", "homeStatus.loan.rateChanges.annualRate",
        "homeStatus.loan.rateLink.spreadOverRepo", "homeStatus.construction.contractAmount",
        "homeStatus.construction.stages.id", "homeStatus.construction.stages.amount",
        "healthWorkspace.habits.id", "healthWorkspace.milestones.id", "healthWorkspace.logs.id",
        "healthWorkspace.referenceSections.id", "healthWorkspace.archivedCycles.id",
        "healthWorkspace.archivedCycles.durationDays", "healthWorkspace.archivedCycles.milestones.id",
        "ledger.inbox.id", "moveIn.items.id", "moveIn.items.options.id", "moveIn.walkthrough.rooms.id",
        "pendingPatches.id", "pendingPatches.ops.op", "pendingPatches.ops.path", "appliedPatches.id",
    ]

    func testAPlanLoadsWithAnyOneKeyMissing() throws {
        let full = trimmed(try tree(fullPlan()))
        var refused: Set<String> = []
        for path in keyPaths(full) {
            let cut = removing(path, from: full)
            if (try? read(cut)) == nil { refused.insert(path.compactMap(\.key).joined(separator: ".")) }
        }
        XCTAssertEqual(refused.subtracting(required).sorted(), [], "these keys need a default in PlanDecoding")
    }

    func testAPlanLoadsWithAnyOneWordItDoesNotKnow() throws {
        let full = trimmed(try tree(fullPlan()))
        var refused: Set<String> = []
        for path in stringPaths(full) {
            let changed = setting(.string("zz-unknown"), at: path, in: full)
            if (try? read(changed)) == nil { refused.insert(path.compactMap(\.key).joined(separator: ".")) }
        }
        XCTAssertEqual(refused.sorted(), [], "these words need a fallback in PlanDecoding")
    }

    func testAnUnknownWordFallsBackToTheValueThatClaimsTheLeast() throws {
        var full = try tree(fullPlan())
        for path in [["evidence", "0", "status"], ["tasks", "0", "stage"], ["snags", "0", "status"], ["lots", "0", "taxClass"],
                     ["homeStatus", "loan", "draws", "0", "status"], ["homeStatus", "phases", "0", "status"]] {
            full = setting(.string("Something newer"), at: path.map { Step($0) }, in: full)
        }
        let reading = try read(full)
        XCTAssertEqual(reading.plan.evidence[0].status, .pending)
        XCTAssertEqual(reading.plan.tasks[0].stage, .aftercare)
        XCTAssertEqual(reading.plan.snags[0].status, .open)
        XCTAssertEqual(reading.plan.lots[0].taxClass, .unverified)
        XCTAssertEqual(reading.plan.homeStatus?.loan?.draws[0].status, .unconfirmed)
        XCTAssertEqual(reading.plan.homeStatus?.phases[0].status, .upcoming)
        XCTAssertFalse(reading.replaced.isEmpty, "the caller keeps a copy of the file when a word was replaced")
    }

    func testARowWithNoSafeFallbackIsLeftOutAndReported() throws {
        var full = try tree(fullPlan())
        full = setting(.string("giftAid"), at: ["financeWorkspace", "taxYear", "payments", "0", "kind"].map { Step($0) }, in: full)
        let reading = try read(full)
        XCTAssertEqual(reading.plan.financeWorkspace?.taxYear?.payments.count, try fullPlan().financeWorkspace!.taxYear!.payments.count - 1)
        XCTAssertTrue(reading.replaced.contains { $0.hasPrefix("financeWorkspace.taxYear.payments") })
    }

    /// A rating with a part missing, or a basis Hub does not know, is dropped and the job is kept:
    /// a score filled in from nothing would read as a real one.
    func testAnIncompleteFitRatingIsDroppedAndTheJobKept() throws {
        let full = try tree(fullPlan())
        let lead = ["financeWorkspace", "jobSwitch", "leads", "0"]
        XCTAssertNotNil(try read(full).plan.financeWorkspace?.jobSwitch?.leads.first?.fit, "the full plan carries a rating")
        for change in [removing((lead + ["fit", "score"]).map { Step($0) }, from: full),
                       setting(.string("hearsay"), at: (lead + ["fit", "basis"]).map { Step($0) }, in: full)] {
            let reading = try read(change)
            let leads = try XCTUnwrap(reading.plan.financeWorkspace?.jobSwitch?.leads)
            XCTAssertEqual(leads.count, try fullPlan().financeWorkspace!.jobSwitch!.leads.count)
            XCTAssertNil(leads.first?.fit)
            XCTAssertTrue(reading.replaced.contains { $0.hasPrefix("financeWorkspace.jobSwitch.leads") && $0.hasSuffix(".fit") })
        }
    }

    func testAKnownPlanReportsNothingReplaced() throws {
        let reading = try read(try tree(fullPlan()))
        XCTAssertEqual(reading.replaced, [])
        XCTAssertNil(reading.upgradedFrom)
    }

    // MARK: versions

    func testAVersionOnePlanIsUpgraded() throws {
        let old = #"""
        {"schemaVersion": 1, "propertyAddress": "Add a verified property address",
         "inputs": {"price": 100, "inputNotes": "Initial loan and rate are demonstration scenarios. Missing costs are not zero."},
         "tasks": [{"id": "a", "stage": "18 October discussion", "title": "Ask", "detail": "", "required": true,
                    "complete": false, "dueDate": "", "notes": "kept"}]}
        """#
        let reading = try PlanData.read(Data(old.utf8))
        XCTAssertEqual(reading.upgradedFrom, 1)
        XCTAssertEqual(reading.plan.schemaVersion, PlanData.currentSchemaVersion)
        XCTAssertEqual(reading.plan.tasks.first?.stage, .meeting)
        XCTAssertEqual(reading.plan.tasks.first?.notes, "kept")
        XCTAssertEqual(reading.plan.propertyAddress, "")
        XCTAssertEqual(reading.plan.inputs.inputNotes, "")
        XCTAssertEqual(reading.plan.inputs.price, 100)
        let written = try XCTUnwrap(String(data: JSONEncoder().encode(reading.plan), encoding: .utf8))
        XCTAssertFalse(written.contains("October discussion"))
    }

    func testTheStageSavesUnderANeutralWordAndStillReadsTheOldOne() throws {
        XCTAssertEqual(PurchaseStage.meeting.rawValue, "meeting")
        XCTAssertEqual(PurchaseStage.meeting.title, "First discussion")
        XCTAssertEqual(PurchaseStage.agreement.title, PurchaseStage.agreement.rawValue)
        let old = try JSONDecoder().decode([PurchaseStage].self, from: Data(#"["18 October discussion"]"#.utf8))
        XCTAssertEqual(old, [.meeting])
    }

    func testAPlanWrittenByANewerHubIsRefused() throws {
        XCTAssertThrowsError(try PlanData.read(Data(#"{"schemaVersion": 3, "inputs": {}}"#.utf8))) { error in
            XCTAssertEqual(error as? PlanReadError, .newer(version: 3))
        }
    }

    /// Defaults fill any missing key, so a file that is no plan at all would otherwise read as a blank
    /// one and be saved over.
    func testAFileThatIsNotAPlanIsRefused() {
        for text in ["{}", #"{"profiles": []}"#, "[]", "not json", ""] {
            XCTAssertThrowsError(try PlanData.read(Data(text.utf8)), text)
        }
    }

    // MARK: the sample with every kind of row

    private var cached: PlanData?

    /// The rich demo seed, plus one of every row it lacks, so the sweeps reach every stored type.
    private func fullPlan() throws -> PlanData {
        if let cached { return cached }
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../Hub/Resources/DemoRichPlan.json").standardized
        var plan = try PlanData.read(Data(contentsOf: file)).plan
        let reference = MeetingReference(id: "r", title: "t", summary: "s", asOf: "2026-01-01", status: .reported, source: "x", url: "https://example.com")
        var preparation = MeetingPreparation()
        preparation.referenceBrief = [reference]
        preparation.lenderRouteNotes = [reference]
        preparation.liquidityTokenGuidance = [reference]
        preparation.agreementAnnexureDraft = [reference]
        preparation.recommendedSnags = [SnagItem()]
        plan.meetingPreparation = preparation
        plan.hubConnections = HubConnections()
        var ledger = LedgerState()
        ledger.changes = ["https://example.com/job": [.status]]
        ledger.known = ["https://example.com/job"]
        ledger.inbox = [LedgerInboxItem(id: "i", kind: "note", title: "t", date: "2026-01-01")]
        ledger.decisions = ["i": .taken]
        ledger.notices = [LedgerRowNotice(tab: .leads, row: 2, reason: "r")]
        plan.ledger = ledger
        plan.decisionWorkspace?.scenarios = [PurchaseScenario(id: "s", title: "t", inputs: plan.inputs,
                                                              funding: [ScenarioFunding(id: "f", title: "t", amount: 1)])]
        plan.decisionWorkspace?.bankTerms = [BankDecisionTerms(id: "b", bankID: plan.banks[0].id)]
        plan.financeWorkspace?.referenceSections = [FinanceReferenceSection(id: "r", title: "t", body: "b")]
        plan.financeWorkspace?.accounts = [BankAccount(id: "a", bank: "Example", balance: 1, asOf: "2026-01-01", fromStatement: false)]
        plan.financeWorkspace?.heldMoney?[0].payments = [HeldMoneyPayment(id: "p", date: "2026-01-01", amount: 1)]
        plan.financeWorkspace?.heldMoney?[0].statement?.interestCredits = [HeldMoneyCredit(date: "2026-01-01", amount: 1)]
        plan.financeWorkspace?.jobSwitch?.lastSearch = JobSearchRun(at: "2026-01-01T00:00:00Z", added: 1, remarks: ["r"])
        let source = TaxSource(kind: .manual, importedOn: "2026-01-01")
        plan.financeWorkspace?.taxYear?.payslips = [TaxPayslip(month: "2026-04", netPay: 1, incomeTax: 1, source: source)]
        plan.financeWorkspace?.taxYear?.debitNotes = [TaxDebitNote(date: "2026-04-01", amount: 1, answer: .somethingElse, byOwner: true, debit: "d")]
        plan.homeStatus?.loan?.rateChanges = [HomeLoanRateChange(id: "c", effectiveFrom: "2026-01-01", annualRate: 8)]
        plan.homeStatus?.loan?.account?.payments = [HomeLoanPayment(id: "p", paidOn: "2026-01-01", amount: 1)]
        plan.healthWorkspace?.logs = [HealthLog(date: "2026-01-01", completedHabitIDs: ["h1"])]
        plan.healthWorkspace?.archivedCycles = [HealthCycleArchive(startDate: "2026-01-01", durationDays: 10,
                                                                   milestones: [HealthMilestone(title: "m")])]
        plan.pendingPatches = [PlanPatchGroup(id: "g", summary: "s", ops: [PlanPatchOp(op: "test", path: "/title", value: .string("t"))])]
        plan.appliedPatches = [AppliedPatch(id: "g", result: .applied, date: "2026-01-01")]
        cached = plan
        return plan
    }

    // MARK: JSON tree helpers

    private struct Step: Equatable {
        var key: String?
        var index: Int?
        init(_ text: String) { if let number = Int(text) { index = number } else { key = text } }
        init(key: String) { self.key = key }
        init(index: Int) { self.index = index }
    }

    private func tree(_ plan: PlanData) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(plan))
    }

    private func read(_ tree: JSONValue) throws -> PlanData.Reading {
        try PlanData.read(JSONEncoder().encode(tree))
    }

    /// Keeps, of each list, only the rows that hold a key no earlier row holds, so the sweeps reach
    /// every field without reading the whole sample thousands of times.
    private func trimmed(_ tree: JSONValue) -> JSONValue {
        switch tree {
        case .object(let object): return .object(object.mapValues(trimmed))
        case .array(let list):
            var seen: Set<String> = []
            return .array(list.enumerated().compactMap { index, row -> JSONValue? in
                let small = trimmed(row)
                let keys = keyNames(small)
                guard index == 0 || !keys.isSubset(of: seen) else { return nil }
                seen.formUnion(keys)
                return small
            })
        default: return tree
        }
    }

    private func keyNames(_ tree: JSONValue, under prefix: String = "") -> Set<String> {
        switch tree {
        case .object(let object):
            return object.reduce(into: []) { found, pair in
                found.insert(prefix + pair.key)
                found.formUnion(keyNames(pair.value, under: prefix + pair.key + "."))
            }
        case .array(let list): return list.reduce(into: []) { $0.formUnion(keyNames($1, under: prefix)) }
        default: return []
        }
    }

    private func keyPaths(_ tree: JSONValue, under path: [Step] = []) -> [[Step]] {
        switch tree {
        case .object(let object):
            return object.keys.sorted().flatMap { key -> [[Step]] in
                let next = path + [Step(key: key)]
                return [next] + (isOpaque(next) ? [] : keyPaths(object[key]!, under: next))
            }
        case .array(let list):
            return list.enumerated().flatMap { keyPaths($0.element, under: path + [Step(index: $0.offset)]) }
        default: return []
        }
    }

    private func stringPaths(_ tree: JSONValue, under path: [Step] = []) -> [[Step]] {
        switch tree {
        case .object(let object):
            return object.keys.sorted().flatMap { key -> [[Step]] in
                let next = path + [Step(key: key)]
                return isOpaque(next) ? [] : stringPaths(object[key]!, under: next)
            }
        case .array(let list):
            return list.enumerated().flatMap { stringPaths($0.element, under: path + [Step(index: $0.offset)]) }
        case .string: return [path]
        default: return []
        }
    }

    /// Maps keyed by the owner's own ids, and patch values: their keys are data, not fields.
    private func isOpaque(_ path: [Step]) -> Bool {
        let joined = path.compactMap(\.key).joined(separator: ".")
        return joined == "ledger.changes" || joined == "ledger.decisions" || joined == "pendingPatches.ops.value"
    }

    private func removing(_ path: [Step], from tree: JSONValue) -> JSONValue {
        editing(path, in: tree) { _ in nil }
    }

    private func setting(_ value: JSONValue, at path: [Step], in tree: JSONValue) -> JSONValue {
        editing(path, in: tree) { _ in value }
    }

    private func editing(_ path: [Step], in tree: JSONValue, _ change: (JSONValue?) -> JSONValue?) -> JSONValue {
        guard let step = path.first else { return tree }
        let rest = Array(path.dropFirst())
        switch tree {
        case .object(var object):
            guard let key = step.key else { return tree }
            if rest.isEmpty { object[key] = change(object[key]) }
            else if let child = object[key] { object[key] = editing(rest, in: child, change) }
            return .object(object)
        case .array(var list):
            guard let index = step.index, list.indices.contains(index) else { return tree }
            if rest.isEmpty { if let value = change(list[index]) { list[index] = value } else { list.remove(at: index) } }
            else { list[index] = editing(rest, in: list[index], change) }
            return .array(list)
        default: return tree
        }
    }
}
