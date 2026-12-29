import Testing
import Foundation
@testable import HubCore

/// The headline figures assistants can read. Every plan here is invented.
@Suite struct LedgerSnapshotTests {
    static let today = "2026-12-28"

    static func plan() -> PlanData {
        var plan = PlanData()
        var finance = FinanceWorkspace()
        finance.bankCash = 1_770_507
        finance.asOf = "2026-12-20"
        finance.accounts = [
            BankAccount(id: "example-7731", bank: "Example Bank", last4: "7731", balance: 1_000_000, asOf: "2026-12-20", fromStatement: false),
            BankAccount(id: "example-8842", bank: "Example Bank", last4: "8842", balance: 770_507, asOf: "2026-12-19", fromStatement: true),
        ]
        var roadmap = FinanceRoadmap(reserveFloor: 500_000, events: [
            RoadmapEvent(id: "a", date: "2027-01-10", title: "Example payment", direction: .outflow, amount: 1_500_000),
            RoadmapEvent(id: "b", date: "2027-02-10", title: "Example salary", direction: .inflow, amount: 200_000),
        ])
        roadmap.asOf = "2026-12-20"
        finance.roadmap = roadmap
        plan.financeWorkspace = finance
        plan.holdings = [
            HoldingSnapshot(id: "h1", name: "Example index fund", value: 820_000, asOf: "2026-11-01", status: .providerSnapshot,
                            source: "secret-statement.pdf", note: "private remark", access: .anytime),
            HoldingSnapshot(id: "h2", name: "Example deposit", value: 500_000, asOf: "2026-12-01", status: .reported,
                            source: "x", note: "", access: .locked, availableOn: "2027-05-31"),
        ]
        plan.healthWorkspace = HealthWorkspace(
            startDate: "2026-12-28", durationDays: 100,
            habits: [HealthHabit(id: "s", title: "Strength training", time: "06:00", detail: "", category: "Training",
                                 weekdays: [2, 3, 5, 6], enabled: true, requiresClinicalConfirmation: false, durationMinutes: 60),
                     HealthHabit(id: "m", title: "Examplomide 5 mg", time: "08:00", detail: "", category: "Medication",
                                 weekdays: [], enabled: true, requiresClinicalConfirmation: false),
                     HealthHabit(id: "w", title: "Morning walk", time: "07:00", detail: "", category: "Movement",
                                 weekdays: [], enabled: true, requiresClinicalConfirmation: false)],
            milestones: [HealthMilestone(id: "c", title: "Examplomide review", fixedDate: "2027-01-04", time: "09:00",
                                         requiresClinicalConfirmation: true),
                         HealthMilestone(id: "d", title: "Week 4 check", fixedDate: "2027-01-25")])
        return plan
    }

    static func rows(_ plan: PlanData, cards: CardsWorkspace = CardsWorkspace(), today: String = today,
                     areas: HubAreas = HubAreas()) -> [LedgerSnapshotRow] {
        LedgerSnapshot.rows(plan: plan, cards: cards, today: today, areas: areas)
    }

    private func row(_ rows: [LedgerSnapshotRow], _ section: String, _ item: String) -> LedgerSnapshotRow? {
        rows.first { $0.section == section && $0.item == item }
    }

    @Test func financeAndHealthFiguresAreTheScreensOwn() throws {
        let rows = Self.rows(Self.plan())
        let bank = try #require(row(rows, "Bank", "Bank balance"))
        #expect(bank.area == "Finance" && bank.value == "Rs 17,70,507" && bank.asOf == "2026-12-20")
        #expect(row(rows, "Bank", "Example Bank")?.value == "Rs 10,00,000")
        #expect(row(rows, "Bank", "Example Bank (2)")?.asOf == "2026-12-19")
        let roadmap = try #require(Self.plan().financeWorkspace?.roadmap)
        let trough = try #require(RoadmapEngine.lowestAhead(roadmap, today: Self.today))
        let lowest = try #require(row(rows, "Bank", "Lowest balance ahead"))
        #expect(lowest.value == LedgerSnapshot.rupees(trough.balance) && lowest.value == "Rs 2,70,507")
        #expect(lowest.note == "on 2027-01-10; below the reserve")
        #expect(row(rows, "Bank", "Reserve floor")?.value == "Rs 5,00,000")
        #expect(row(rows, "Investments", "Can sell any time")?.value == "Rs 8,20,000")
        #expect(row(rows, "Investments", "Locked or long term")?.value == "Rs 5,00,000")
        #expect(row(rows, "Investments", "Example deposit")?.note == "Locked or long term; available 2027-05-31")
        #expect(row(rows, "Investments", "All investments")?.asOf == "2026-11-01")
        #expect(row(rows, "Sprint", "Sprint day")?.value == "1 of 100")
        #expect(row(rows, "Sprint", "Sprint start")?.value == "2026-12-28")
        #expect(row(rows, "Sprint", "Sprint end")?.value == "2027-04-06")
        #expect(row(rows, "Week", "Training")?.value == "Mon Tue Thu Fri")
        #expect(row(rows, "Week", "Movement")?.value == "daily")
        #expect(!rows.contains { $0.item == "Strength training" || $0.item == "Morning walk" })
    }

    /// Medication names and clinical titles stay on the phone; the date is still the app's.
    @Test func medicationNamesStayOnThePhone() throws {
        let rows = Self.rows(Self.plan())
        #expect(!rows.contains { "\($0.item) \($0.value) \($0.note)".contains("Examplomide") })
        let next = try #require(row(rows, "Checkpoint", "Next checkpoint"))
        #expect(next.value == "2027-01-04" && next.note.isEmpty)
    }

    /// A title is typed freely and can name a weight or a drug, so a checkpoint is only its date, and a block
    /// that waits for a clinician is left out.
    @Test func bodyFiguresInTitlesStayOnThePhone() {
        var plan = Self.plan()
        plan.healthWorkspace?.milestones = [HealthMilestone(id: "w", title: "Reach 78 kg", fixedDate: "2027-01-04")]
        plan.healthWorkspace?.habits[0].requiresClinicalConfirmation = true
        let rows = Self.rows(plan)
        #expect(row(rows, "Checkpoint", "Next checkpoint")?.value == "2027-01-04")
        #expect(!rows.contains { "\($0.item) \($0.value) \($0.note)".contains("78 kg") || $0.item == "Training" })
    }

    @Test func anAccountWithNoInterestEntriesShowsNoTotals() throws {
        var plan = try Self.demo()
        plan.homeStatus?.loan?.account?.interest = []
        #expect(!Self.rows(plan, today: "2026-11-15").contains { $0.item.hasPrefix("Interest p") || $0.item == "Interest unpaid" })
    }

    @Test func aSurveyNumberTypedIntoATitleIsMasked() throws {
        var plan = try Self.demo()
        let index = try #require(plan.tasks.firstIndex { $0.liveCheck?.landRecord != nil })
        let survey = try #require(plan.tasks[index].liveCheck?.landRecord?.surveys.first?.surveyNo)
        plan.tasks[index].title = "Check plot \(survey) and \(survey)9"
        let item = try #require(Self.rows(plan, today: "2026-11-15").first { $0.item.hasPrefix("Check plot") }?.item)
        #expect(item == "Check plot [id] and \(survey)9")
    }

    /// Deleting a to-do takes its reference and case number off the list of things to mask, so another
    /// title that repeats one has to be caught by its shape.
    @Test func aDeletedToDosNumbersStayMasked() throws {
        var plan = try Self.demo()
        let landRecord = try #require(plan.tasks.first { $0.liveCheck?.landRecord != nil })
        let result = TaskLiveCheckResult(checkedAt: "2026-11-14T10:00:00Z", status: "InProces",
                                         caseNumber: "24/अ-6/2026-27")
        plan.tasks = [landRecord,
                      JourneyTask(id: "kept", stage: .funds, title: "Watch", detail: "",
                                  liveCheck: TaskLiveCheck(kind: .mpRCMSApplicationStatus, reference: "A-1",
                                                           lastResult: result)),
                      JourneyTask(id: "gone", stage: .funds, title: "Gone", detail: "",
                                  liveCheck: TaskLiveCheck(kind: .mpRCMSApplicationStatus,
                                                           reference: "0700000000000-APP-10000001", lastResult: result))]
        plan.tasks[1].title = "Case 24/अ-6/2026-27, application 0700000000000-APP-10000001, "
            + "khasra 12/3 and 14/1, survey no. 77, due 12/03/2026"
        let after = try plan.removingTask(id: landRecord.id).removingTask(id: "gone")
        let item = try #require(Self.rows(after, today: "2026-11-15").first { $0.item.hasPrefix("Case") }?.item)
        #expect(item == "Case [id], application [id], khasra [id], survey no. [id], due 12/03/[number]")
    }

    @Test(arguments: [
        ("khasra number 12/3", "khasra number [id]"),
        ("khasra nos. 12/3 and 14", "khasra nos. [id]"),
        ("khasra: 12/3", "khasra: [id]"),
        ("खसरा नं. 12/3", "खसरा नं. [id]"),
        ("survey numbers 12/3, 14/1", "survey numbers [id]"),
        ("खसरा क्रमांक- 12/3 एवं 14 व 15", "खसरा क्रमांक- [id]"),
        // A number the record holds is already masked when the word is looked at.
        ("Khasra No [id] & 14", "Khasra No [id]"),
        ("Pay Rs 25,000 for the plot", "Pay Rs 25,000 for the plot"),
        ("Registry on 12/03/2026", "Registry on 12/03/2026"),
    ])
    func everyNumberAfterTheSurveyWordIsMasked(text: String, shared: String) {
        #expect(LedgerSnapshot.clean(text) == shared)
    }

    @Test func anUnknownFigureHasNoRow() {
        #expect(Self.rows(PlanData()).isEmpty)
        var plan = Self.plan()
        plan.financeWorkspace?.bankCash = nil
        plan.financeWorkspace?.accounts = nil
        plan.financeWorkspace?.roadmap?.reserveFloor = nil
        plan.holdings = []
        plan.healthWorkspace?.startDate = ""
        let rows = Self.rows(plan)
        #expect(!rows.contains { $0.section == "Bank" || $0.section == "Investments" || $0.section == "Sprint" })
        #expect(!rows.contains { $0.value == "Rs 0" || $0.value.isEmpty })
    }

    @Test func aHiddenAreaIsNotWritten() {
        var areas = HubAreas()
        areas.set(.investments, shown: false)
        areas.set(.health, shown: false)
        let rows = Self.rows(Self.plan(), areas: areas)
        #expect(!rows.contains { $0.section == "Investments" || $0.area == "Health" })
        #expect(rows.contains { $0.section == "Bank" })
    }

    private static func demo() throws -> PlanData {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../Hub/Resources/DemoRichPlan.json").standardized
        return try PlanData.read(Data(contentsOf: file)).plan
    }

    private static func exampleCards() throws -> CardsWorkspace {
        CardsWorkspace().seeded(with: try CardsSeed.bundledExample())
    }

    @Test func theSamplePlanFillsEverySectionItHas() throws {
        let plan = try Self.demo()
        let rows = Self.rows(plan, cards: try Self.exampleCards(), today: "2026-11-15")
        let sections = Set(rows.map(\.section))
        for section in ["Bank", "Investments", "Tax", "Cards", "Held for others", "Job switch", "Construction", "Loan",
                        "Draws", "Mutation", "Move-in", "Sprint", "Week", "Checkpoint"] {
            #expect(sections.contains(section), "\(section) is missing")
        }
        #expect(rows.count <= LedgerSnapshot.maxRows)
        #expect(rows.allSatisfy { !$0.area.isEmpty && !$0.item.isEmpty && !$0.value.isEmpty })

        let status = try #require(plan.homeStatus)
        let loan = LoanPlan(loan: status.loan, finance: plan.financeWorkspace, today: "2026-11-15")
        #expect(row(rows, "Loan", "Debt-free on your plan")?.value == loan.onPlan?.closeMonth)
        #expect(row(rows, "Loan", "Debt-free on EMI only")?.value == loan.emiOnly?.closeMonth)
        #expect(row(rows, "Loan", "Released so far")?.value == loan.drawnSoFar.map(LedgerSnapshot.rupees))
        let record = try #require(plan.financeWorkspace?.taxYear)
        let estimate = try #require(TaxEngine.estimate(record, today: "2026-11-15"))
        #expect(row(rows, "Tax", "Tax left to pay")?.value
                == TaxPage.headline(record, estimate).leftToPay.map(LedgerSnapshot.rupees))
        let held = try #require(plan.financeWorkspace?.heldMoney?.first)
        #expect(row(rows, "Held for others", "\(held.person), to pay today")?.value
                == LedgerSnapshot.rupees(HeldMoneyEngine.settlement(held, payOn: "2026-11-15").amountToPay))
    }

    /// Account and card numbers, references, addresses, files and links never reach the sheet, whether
    /// they sit in their own field or were typed into a name that a row carries.
    @Test func noIdentifierIsWritten() throws {
        var plan = try Self.demo()
        plan.propertyAddress = "12 Example Lane, Sampletown"
        plan.mapURL = "https://maps.example.com/private-pin"
        plan.financeWorkspace?.accounts = [BankAccount(id: "acct-99887766554", bank: "Example Bank 7731", last4: "7731",
                                                       balance: 5, asOf: "2026-11-01", fromStatement: true)]
        plan.financeWorkspace?.cards = [FinanceCard(id: "c", name: "Noted card 6620", outstanding: 10)]
        plan.financeWorkspace?.heldMoney?[0].person = "Sample Person 5519"
        plan.financeWorkspace?.heldMoney?[0].accountLabel = "Private label account"
        plan.homeStatus?.loan?.account?.source = "private-statement.xlsx"
        plan.homeStatus?.loan?.rateBasis = "Floating, ref 80441234"
        plan.homeStatus?.construction?.stages[0].title = "Slab for 12 Example Lane, Sampletown"
        for index in plan.tasks.indices where plan.tasks[index].liveCheck != nil {
            plan.tasks[index].liveCheck?.reference = "REF-PRIVATE-0042"
            plan.tasks[index].liveCheck?.lastResult?.caseNumber = "CASE-PRIVATE-7/2026"
            plan.tasks[index].title += " REF-PRIVATE-0042 CASE-PRIVATE-7/2026 account 123456789012"
        }
        plan.holdings[0].name = "Example fund folio 12345678 ABCDE1234F someone@example.com 1234 5678 9012"
        plan.holdings[0].source = "private-holdings.pdf"
        plan.holdings[0].note = "private holding note"
        plan.healthWorkspace?.habits = [HealthHabit(id: "w", title: "Walk until 78 kg", time: "07:00", detail: "",
                                                    category: "Movement", weekdays: [], enabled: true,
                                                    requiresClinicalConfirmation: false)]
        var cards = try Self.exampleCards()
        for index in cards.profiles.indices { cards.profiles[index].nickname = "Card 4417"; cards.profiles[index].last4 = "4417" }

        let rows = Self.rows(plan, cards: cards, today: "2026-11-15")
        let text = rows.map { [$0.area, $0.section, $0.item, $0.value, $0.asOf, $0.note].joined(separator: " | ") }
        // Each typed name did reach a row, masked.
        for section in ["Bank", "Card dues noted", "Held for others", "Cards", "Investments", "Mutation"] {
            #expect(rows.contains { $0.section == section && $0.item.contains("[number]") }, "\(section)")
        }
        #expect(row(rows, "Loan", "Rate type")?.value == "Floating, ref [number]")
        #expect(row(rows, "Construction", "Current phase") != nil || row(rows, "Construction", "Next stage") != nil)
        let digits = /[0-9]{9,}/
        let secrets = ["Example Lane", "private-pin", "99887766554", "7731", "6620", "5519", "4417", "Private label",
                       "private-statement", "REF-PRIVATE", "CASE-PRIVATE", "123456789012", "12345678", "1234 5678",
                       "80441234", "ABCDE1234F", "someone@example.com", "private-holdings", "private holding note", "78 kg"]
        for line in text {
            #expect(line.firstMatch(of: digits) == nil, "\(line)")
            for secret in secrets { #expect(!line.contains(secret), "\(secret) in \(line)") }
        }
    }

    /// Past the script's cap the longest lists are cut, never a whole part of the app, and the cut is said.
    @Test func rowsPastTheCapAreCountedAndNoAreaIsLost() throws {
        var plan = try Self.demo()
        let one = plan.holdings[0]
        plan.holdings = (0..<250).map { index in
            var holding = one
            holding.id = "h\(index)"; holding.name = "Example holding"
            return holding
        }
        let rows = Self.rows(plan, today: "2026-11-15")
        #expect(rows.count == LedgerSnapshot.maxRows)
        #expect(Set(rows.dropLast().map(\.area)) == ["Finance", "Home", "Health"])
        for section in ["Loan", "Sprint", "Checkpoint", "Move-in"] { #expect(rows.contains { $0.section == section }) }
        #expect(row(rows, "Investments", "All investments") != nil)
        let last = try #require(rows.last)
        #expect(last.item == "Rows left out")
        var few = plan
        few.holdings = []
        let others = Self.rows(few, today: "2026-11-15").count
        // The holdings, their total and their group's total, less what the sheet had room for.
        #expect(Int(last.value) == others + 252 - (LedgerSnapshot.maxRows - 1))
    }

    @Test func switchedOffItIsClearedOnce() {
        var state = LedgerState()
        #expect(state.snapshot { [] } == nil, "off from the start: the tab is left alone")
        state.setSnapshotSharing(true)
        let row = LedgerSnapshotRow(area: "Finance", section: "Bank", item: "Bank balance", value: "Rs 1")
        #expect(state.snapshot { [row] } == [row])
        state.snapshotSent([row], written: 1)
        state.setSnapshotSharing(false)
        #expect(state.snapshot { [row] } == [])
        // A failed sync calls nothing, and an older script answers without a count: both send the clear again.
        state.snapshotSent([], written: nil)
        #expect(state.snapshot { [row] } == [])
        state.snapshotSent([], written: 0)
        #expect(state.snapshot { [row] } == nil)
    }

    @Test func anOlderScriptIsNoticedOnlyWhileSharing() {
        var state = LedgerState()
        #expect(!state.scriptIgnoredSnapshot(sent: nil, written: nil))
        #expect(!state.scriptIgnoredSnapshot(sent: [], written: nil))
        state.setSnapshotSharing(true)
        #expect(state.scriptIgnoredSnapshot(sent: [], written: nil))
        #expect(!state.scriptIgnoredSnapshot(sent: [], written: nil, problem: "The Snapshot tab has no column."))
        #expect(!state.scriptIgnoredSnapshot(sent: [], written: 0))
        #expect(!state.scriptIgnoredSnapshot(sent: nil, written: nil))
    }

    @Test func aPlanSavedBeforeTheSwitchHasItOff() throws {
        let text = #"{"schemaVersion":2,"ledger":{"shareAgenda":true,"includeAmounts":true}}"#
        let ledger = try #require(try PlanData.read(Data(text.utf8)).plan.ledger)
        #expect(!ledger.shareSnapshot && !ledger.snapshotNeedsClearing && ledger.shareAgenda)
    }

    @Test func theRequestSaysLeaveClearOrReplace() throws {
        func snapshot(_ rows: [LedgerSnapshotRow]?) throws -> [[String: String]]? {
            let data = try JSONEncoder().encode(LedgerRequest.sync(key: "k", today: Self.today, snapshot: rows))
            let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            return object["snapshot"] as? [[String: String]]
        }
        #expect(try snapshot(nil) == nil)
        #expect(try snapshot([]) == [])
        let row = LedgerSnapshotRow(area: "Health", section: "Sprint", item: "Sprint day", value: "1 of 100", asOf: Self.today)
        #expect(try snapshot([row]) == [["area": "Health", "section": "Sprint", "item": "Sprint day", "value": "1 of 100",
                                         "asOf": Self.today, "note": ""]])
        let old = try LedgerAnswer.read(Data(#"{"ok":true,"wrote":{"agendaRows":null}}"#.utf8))
        #expect(old.wrote?.snapshotRows == nil)
        let new = try LedgerAnswer.read(Data(#"{"ok":true,"wrote":{"snapshotRows":4}}"#.utf8))
        #expect(new.wrote?.snapshotRows == 4)
        let problem = try LedgerAnswer.read(Data(#"{"ok":true,"snapshotProblem":"No Value column."}"#.utf8))
        #expect(problem.snapshotProblem == "No Value column.")
    }
}
