import Foundation
import Observation
import UIKit
import HubCore
import WidgetKit

@MainActor @Observable
final class PlanStore {
    static let shared = PlanStore(directory: PlanStore.launchDirectory())
    var widgetMessage: String?
    var data: PlanData {
        didSet {
            revision += 1
            guard !isLoading else { return }
            save()
            // A change to a linked item goes to its reminder or event a moment later.
            if self === PlanStore.shared { HubAppleSync.shared.schedule() }
        }
    }
    /// Goes up with every change of the plan, to tell work that waited whether it still holds.
    @ObservationIgnored private(set) var revision = 0
    var persistenceMessage: String?
    var lastSaved: Date?
    /// Why the saved plan cannot be used. While this is set nothing is written and the app shows the
    /// recovery screen instead of a plan.
    private(set) var recovery: String?
    /// True while the sample is on screen: it lives in a temporary folder and nothing about it is kept.
    private(set) var isSample = false
    /// What this store starts from when there is no saved plan.
    private(set) var policy: HubSeedPolicy
    private var isLoading = true
    private var recoveryBlocked = false
    private var directory: URL
    private let homeDirectory: URL
    private let homePolicy: HubSeedPolicy
    private var stateURL: URL { directory.appendingPathComponent("plan.json") }
    private let encoder: JSONEncoder

    /// nil (Application Support) except in a DEBUG build launched with `-HubPlanEphemeral <run id>`:
    /// plan.json then lives in the app's temporary directory under that id, so a UI test that
    /// relaunches the app keeps its plan between launches but starts from the bundled plan, instead
    /// of reading a simulator plan that earlier runs kept growing (DecisionFlowTests counted 7 cases
    /// where it had added one to 5). `-HubDemoRich` always gets a fresh directory of its own, so the
    /// fictional demo seed can never be written over a saved plan.
    nonisolated static func launchDirectory() -> URL? {
        #if DEBUG
        if let sandbox = HubBackupService.sandboxDataDirectory { return sandbox }
        if DemoSeed.isActive { return DemoSeed.launchDirectory() }
        let arguments = ProcessInfo.processInfo.arguments
        if let i = arguments.firstIndex(of: "-HubPlanEphemeral"), i + 1 < arguments.count,
           arguments[i + 1].range(of: #"^[A-Za-z0-9-]{1,64}$"#, options: .regularExpression) != nil {
            return FileManager.default.temporaryDirectory.appendingPathComponent("plan-\(arguments[i + 1])", isDirectory: true)
        }
        #endif
        return nil
    }

    /// What a launch starts from; see HubSeedPolicy.
    nonisolated static let launchPolicy: HubSeedPolicy = {
        #if DEBUG
        let debug = true
        #else
        let debug = false
        #endif
        return HubSeedPolicy.forLaunch(arguments: ProcessInfo.processInfo.arguments,
                                       underTest: NSClassFromString("XCTestCase") != nil,
                                       hasPersonalSeed: Bundle.main.url(forResource: "PersonalPlan", withExtension: "json") != nil,
                                       debug: debug)
    }()

    init(directory: URL? = nil, policy: HubSeedPolicy? = nil) {
        let base = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(HubBuildConfig.dataFolderName, isDirectory: true)
        let policy = policy ?? Self.launchPolicy
        self.directory = base
        homeDirectory = base
        homePolicy = policy
        self.policy = policy
        encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        self.data = PlanData()
        load()
    }

    /// Reads the folder this store points at, running the migrations a launch runs.
    private func load() {
        isLoading = true
        defer { isLoading = false }
        recovery = nil; recoveryBlocked = false; persistenceMessage = nil; lastSaved = nil
        // A build whose own seed is broken is a fault to show, never a reason to show something else.
        var seed: (plan: PlanData, isPersonal: Bool)?
        var seedProblem: String?
        do { seed = try Self.seed(for: policy) } catch { seedProblem = error.localizedDescription }
        var next = seed?.plan ?? PlanData.blank(today: Self.today)
        var loadedSavedPlan = false
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
            if FileManager.default.fileExists(atPath: stateURL.path) {
                let bytes = try Data(contentsOf: stateURL)
                let reading = try PlanData.readSaved(bytes)
                try PlanValidation.validate(reading.plan)
                // The next save writes this build's words, so the file as it was is kept first.
                if reading.upgradedFrom != nil || !reading.replaced.isEmpty { try keepCopy(of: bytes, named: "before-upgrade") }
                next = reading.plan
                loadedSavedPlan = true
            } else if seed == nil {
                block("The plan inside this build of Hub could not be read, and there is no saved plan yet. \(seedProblem ?? "")")
            }
        } catch {
            if FileManager.default.fileExists(atPath: stateURL.path) {
                next = PlanData.blank(today: Self.today)
                var kept = " A copy of it was made beside it."
                do { try keepCopy(of: Data(contentsOf: stateURL), named: "unreadable") } catch { kept = "" }
                block("Your saved plan could not be read. It is kept as it is and nothing is written over it.\(kept) \(error.localizedDescription)")
            } else {
                persistenceMessage = "Local storage is unavailable. Changes may not save. \(error.localizedDescription)"
            }
        }
        if recovery != nil {
            data = next
            return
        }
        guard let seed else {
            data = next
            persistenceMessage = persistenceMessage ?? "The plan inside this build of Hub could not be read, so nothing from it was applied. \(seedProblem ?? "")"
            return
        }
        // Facts patches first (they test the plan as saved), then new modules only when absent.
        // Existing deal edits and module drafts win in both steps.
        // Only the personal seed may patch or extend a saved plan: the example's fictional rows exist
        // for the simulator and tests, and must never reach real data.
        let patched = Self.applyingFactsPatches(to: next, from: seed.plan, seedIsPersonal: seed.isPersonal,
                                                today: Self.today)
        let migrated = Self.addingMissingHubModules(to: patched.plan, from: seed.plan, seedIsPersonal: seed.isPersonal)
        let roadmapAdded = next.financeWorkspace?.roadmap == nil && migrated.financeWorkspace?.roadmap != nil
        data = migrated
        isLoading = false
        if loadedSavedPlan && (!patched.decided.isEmpty || roadmapAdded) {
            // Only a plan that was read back is rewritten, so recovery paths never touch the original bytes.
            save()
        }
    }

    private static var today: String { HealthEngine.dateString(Date()) }

    private func block(_ reason: String) {
        recovery = reason
        recoveryBlocked = true
        persistenceMessage = reason
    }

    /// Keeps one copy of the given bytes beside the plan; a second launch adds no second copy.
    private func keepCopy(of bytes: Data, named prefix: String) throws {
        let kept = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        if kept.contains(where: { $0.lastPathComponent.hasPrefix("\(prefix)-") && (try? Data(contentsOf: $0)) == bytes }) { return }
        try bytes.write(to: directory.appendingPathComponent("\(prefix)-\(UUID().uuidString).json"),
                        options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// Reads the files again, after a restore replaced them or to try an unreadable one once more.
    /// Always the person's own folder, so a restore made while the sample is up also ends the sample.
    func reload() {
        directory = homeDirectory
        policy = homePolicy
        isSample = false
        load()
    }

    /// Puts the fictional sample on screen from a new temporary folder. The saved plan is not touched.
    func showSample(in folder: URL) {
        directory = folder
        policy = .sample
        isSample = true
        load()
    }

    /// The first run's "Start fresh": a blank plan, written only where none is saved.
    func startBlank() throws {
        guard !hasSavedPlan else { return }
        try replaceSaved(with: PlanData.blank(today: Self.today))
    }

    /// The recovery screen's last resort: the unreadable file is set aside, never deleted, and a blank
    /// plan takes its place.
    func startEmpty() throws {
        var blank = PlanData.blank(today: Self.today)
        if hasSavedPlan {
            // The calendars it leaves alone outlast a file that cannot be read as a plan.
            let bytes = (try? Data(contentsOf: stateURL)) ?? Data()
            blank.hubConnections = blank.hubConnections?.keepingDestinations(of: .saved(in: bytes))
            try FileManager.default.moveItem(at: stateURL, to: directory.appendingPathComponent("set-aside-\(UUID().uuidString).json"))
        }
        recovery = nil; recoveryBlocked = false
        try replaceSaved(with: blank)
    }

    /// The unreadable saved plan exactly as it is on disk, for the person to keep or send.
    func exportSavedFile() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Hub-saved-plan.json")
        try Data(contentsOf: stateURL).write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }

    private func replaceSaved(with replacement: PlanData) throws {
        let plan = replacement.keepingSharing(of: data, hasPlan: hasSavedPlan)
        try PlanValidation.validate(plan)
        try encoder.encode(plan).write(to: stateURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        isLoading = true; data = plan; isLoading = false
        persistenceMessage = nil; lastSaved = Date(); publishWidget()
    }

    /// A personal build shows what it never wrote: a plan not changed yet, and sections its bundle has
    /// that an older saved plan lacks. A backup copies files, so both are written first. The example is
    /// never written: a later personal build would take it for the owner's.
    func saveBeforeBackup() {
        guard !isSample, recovery == nil else { return }
        if policy == .personal || !hasSavedPlan && DemoSeed.isActive { save() }
    }

    var hasSavedPlan: Bool { FileManager.default.fileExists(atPath: stateURL.path) }

    /// Whether the plan on screen is invented example data rather than the person's own.
    var showsExample: Bool { !policy.isOwnData }

    /// Runs the seed's pending patch groups against the saved plan; see PlanPatchEngine.
    /// An example seed runs nothing; pendingPatches is cleared either way.
    static func applyingFactsPatches(to plan: PlanData, from seed: PlanData, seedIsPersonal: Bool, today: String) -> PlanPatchEngine.Outcome {
        PlanPatchEngine.apply(groups: seedIsPersonal ? (seed.pendingPatches ?? []) : [], to: plan, today: today)
    }

    static func addingMissingHubModules(to plan: PlanData, from seed: PlanData, seedIsPersonal: Bool = true) -> PlanData {
        // Nothing of the example's or of a blank seed's belongs in a plan that is the person's own.
        guard seedIsPersonal else { return plan }
        var result = plan
        let seedFinance = seed.financeWorkspace
        if result.financeWorkspace == nil { result.financeWorkspace = seedFinance }
        else if result.financeWorkspace?.roadmap == nil { result.financeWorkspace?.roadmap = seedFinance?.roadmap }
        if result.healthWorkspace == nil { result.healthWorkspace = seed.healthWorkspace }
        if result.propertyReview == nil { result.propertyReview = seed.propertyReview }
        if result.homeStatus == nil { result.homeStatus = seed.homeStatus }
        if result.moveIn == nil { result.moveIn = seed.moveIn }
        if result.meetingPreparation == nil, let preparation = seed.meetingPreparation {
            result.meetingPreparation = preparation
            var knownIDs = Set(
                result.banks.map(\.id) + result.evidence.map(\.id) + result.holdings.map(\.id) +
                result.lots.map(\.id) + result.tasks.map(\.id) + result.snags.map(\.id) +
                result.furniture.map(\.id) + result.payments.map(\.id)
            )
            for snag in preparation.recommendedSnags where knownIDs.insert(snag.id).inserted {
                result.snags.append(snag)
            }
        }
        return result
    }

    static func bundledPlan() -> PlanData { bundledSeed().plan }

    /// What this launch starts from and whether it is the owner's own; blank when the bundled file
    /// cannot be read, which `load()` reports on its own.
    static func bundledSeed() -> (plan: PlanData, isPersonal: Bool) {
        (try? seed(for: launchPolicy)) ?? (PlanData.blank(today: today), false)
    }

    /// The seed a policy names. Throws rather than standing something else in for a broken file.
    static func seed(for policy: HubSeedPolicy) throws -> (plan: PlanData, isPersonal: Bool) {
        switch policy {
        case .blank:
            return (PlanData.blank(today: today), false)
        case .sample:
            guard let plan = DemoSeed.plan(today: DemoSeed.today) else { throw StoreError.message("The sample data is missing or damaged.") }
            return (plan, false)
        case .example, .personal:
            let name = policy == .personal ? "PersonalPlan" : "ExamplePlan"
            guard let url = Bundle.main.url(forResource: name, withExtension: "json") else {
                throw StoreError.message("\(name).json is missing.")
            }
            return (try seedPlan(Data(contentsOf: url)), policy == .personal)
        }
    }

    /// A bundled plan as a launch may start from it. Its ledger state was written on another phone: what
    /// goes to a sheet is chosen on this one (`LedgerState.keepSharing`), so none of it is taken, and a
    /// connection the Keychain kept through a reinstall starts as a new one, which owes the tab a clear.
    static func seedPlan(_ bytes: Data) throws -> PlanData {
        var plan = try PlanData.read(bytes).plan
        try PlanValidation.validate(plan)
        plan.ledger = nil
        // Writing to Reminders and Calendar is agreed on this phone too (`AppleSync.kept`).
        plan.hubConnections?.sync = nil
        return plan
    }

    var financeWorkspace: FinanceWorkspace {
        get { data.financeWorkspace ?? FinanceWorkspace() }
        set { data.financeWorkspace = newValue }
    }
    /// Marks one roadmap event done, skipped or planned; the owner's choice persists like any edit.
    func setRoadmapStatus(_ eventID: String, _ status: RoadmapStatus) {
        guard var finance = data.financeWorkspace, var roadmap = finance.roadmap,
              let index = roadmap.events.firstIndex(where: { $0.id == eventID }) else { return }
        roadmap.events[index].status = status
        finance.roadmap = roadmap
        data.financeWorkspace = finance
    }
    // MARK: Home status edits
    // Each one goes through HomeStatus's own edit, which ignores an unknown id or an unreal day, and
    // writes only when something changed, so a stale tap neither saves nor bumps the widget.

    /// Records a loan draw as drawn on `day` (YYYY-MM-DD), or as planned or unconfirmed.
    func setDrawStatus(_ drawID: String, _ status: HomeDrawStatus, on day: String? = nil) {
        updateHomeStatus { $0.settingDrawStatus(id: drawID, status: status, on: day) }
    }

    /// Moves one construction stage to not started, in progress or complete.
    func setStageStatus(_ stageID: String, _ status: ConstructionStageStatus) {
        updateHomeStatus { $0.settingStageStatus(id: stageID, status: status) }
    }

    /// Adds or replaces a month's interest entry on the loan account; the statement's balance stays.
    func saveInterestEntry(_ entry: HomeLoanInterestEntry) {
        updateHomeStatus { $0.savingInterestEntry(entry) }
    }

    func removeInterestEntry(_ entryID: String) {
        updateHomeStatus { $0.removingInterestEntry(id: entryID) }
    }

    /// Saves what an uploaded loan statement changes: worked out against the plan as it is now, not the
    /// preview's copy, checked whole, then written once. Throws and changes nothing on any failure.
    func importLoanStatement(_ statement: LoanStatement) throws {
        guard let loan = data.homeStatus?.loan else { throw LoanStatementError.noLoan }
        let review = try LoanStatementReview.make(loan: loan, statement: statement)
        guard !review.olderThanHub else { throw LoanStatementError.olderThanHub }
        guard review.loan != loan else { return }
        var next = data
        next.homeStatus?.loan = review.loan
        try PlanValidation.validate(next)
        data = next
    }

    /// The owner's tick on an open question; resolving is a record, not a fact about the house.
    func setQuestionResolved(_ questionID: String, _ resolved: Bool) {
        updateHomeStatus { $0.settingQuestionResolved(id: questionID, resolved: resolved) }
    }

    /// Records the lender's new loan rate from `effectiveFrom` (YYYY-MM-DD) and that it was checked on
    /// `checkedOn`. The payoff plan's rate moves with it only when it was following the loan, so a
    /// planning rate the owner set apart stays (PlanData.recordingLoanRate). One write, one save.
    func recordLoanRate(effectiveFrom: String, annualRate: Double, note: String?, checkedOn: String) {
        let next = data.recordingLoanRate(effectiveFrom: effectiveFrom, annualRate: annualRate, note: note, checkedOn: checkedOn)
        if next.homeStatus != data.homeStatus { data = next }
    }

    /// Takes a loan rate change recorded by mistake off the plan; the payoff plan's rate moves back
    /// with it by the same following rule (PlanData.removingLoanRate). One write, one save.
    func removeLoanRate(id: String) {
        let next = data.removingLoanRate(id: id)
        if next.homeStatus != data.homeStatus { data = next }
    }

    /// The owner checked the loan rate with the lender on `day` and it had not changed.
    func markLoanRateChecked(on day: String) {
        updateHomeStatus { $0.markingLoanRateChecked(on: day) }
    }

    private func updateHomeStatus(_ edit: (HomeStatus) -> HomeStatus) {
        guard let current = data.homeStatus else { return }
        let next = edit(current)
        if next != current { data.homeStatus = next }
    }

    // MARK: Held money edits (HeldMoney)
    // Each one is checked as the plan is on load (HubValidation), so a save can never leave a plan that the
    // next launch sets aside. They return whether the plan changed.

    @discardableResult func saveHeldMoney(_ entry: HeldMoney) -> Bool {
        updateFinance { $0.savingHeldMoney(entry) }
    }

    func deleteHeldMoney(id: String) {
        updateFinance { $0.removingHeldMoney(id: id) }
    }

    @discardableResult func recordHeldPayment(_ payment: HeldMoneyPayment, entryID: String) -> Bool {
        updateHeldMoney(entryID) { $0.recordingPayment(payment) }
    }

    func removeHeldPayment(id: String, entryID: String) {
        updateHeldMoney(entryID) { $0.removingPayment(id: id) }
    }

    /// Joins a checked statement's kept window to the entry's record; throws when it leaves a gap.
    @discardableResult func importHeldStatement(_ kept: HeldMoneyStatement, entryID: String) throws -> Bool {
        guard let entry = financeWorkspace.heldMoney?.first(where: { $0.id == entryID }) else { return false }
        let next = try entry.importing(kept)
        return updateFinance { $0.savingHeldMoney(next) }
    }

    @discardableResult private func updateHeldMoney(_ entryID: String, _ edit: (HeldMoney) -> HeldMoney) -> Bool {
        guard let entry = financeWorkspace.heldMoney?.first(where: { $0.id == entryID }) else { return false }
        return updateFinance { $0.savingHeldMoney(edit(entry)) }
    }

    // MARK: Job switch edits (JobSwitchWorkspace)
    // Checked and saved as the held money edits are; each returns whether the plan changed.

    @discardableResult func setUpJobSwitch(today: String) -> Bool {
        updateFinance { $0.settingUpJobSwitch(today: today) }
    }

    @discardableResult func saveJobProfile(_ profile: JobSearchProfile, today: String) -> Bool {
        updateFinance { $0.savingJobProfile(profile, today: today) }
    }

    @discardableResult func addJobLeads(_ leads: [JobLead], today: String) -> Bool {
        updateFinance { $0.addingJobLeads(leads, today: today) }
    }

    @discardableResult func updateJobLead(id: String, status: JobLeadStatus, note: String?, nextDate: String?, today: String) -> Bool {
        updateFinance { $0.updatingJobLead(id: id, status: status, note: note, nextDate: nextDate, today: today) }
    }

    /// The number of new leads, or nil when what the hub found could not be saved.
    func recordJobSearch(_ found: [JobFoundLead], remarks: [String], at: String, today: String) -> Int? {
        let before = jobLeads.count
        guard updateFinance({ $0.recordingJobSearch(found, remarks: remarks, at: at, today: today) }) else { return nil }
        return jobLeads.count - before
    }

    @discardableResult func saveJobPackage(_ package: JobCurrentPackage, today: String) -> Bool {
        updateFinance { $0.savingJobPackage(package, today: today) }
    }

    @discardableResult private func updateFinance(_ edit: (FinanceWorkspace) -> FinanceWorkspace) -> Bool {
        let current = financeWorkspace
        let next = edit(current)
        guard next != current, (try? HubValidation.validate(next)) != nil else { return false }
        var plan = data
        plan.financeWorkspace = next
        // In the same save as the edit, so a change is never kept without the mark that the sheet is owed it.
        plan.ledger?.noteLeadEdits(before: current.jobSwitch?.leads ?? [], after: next.jobSwitch?.leads ?? [],
                                   removed: Set(current.jobSwitch?.removedLinks ?? []))
        data = plan
        return true
    }

    // MARK: Shared ledger (LedgerState)

    var jobLeads: [JobLead] { data.financeWorkspace?.jobSwitch?.leads ?? [] }
    var removedJobLinks: Set<String> { Set(data.financeWorkspace?.jobSwitch?.removedLinks ?? []) }

    @discardableResult func saveJobLead(_ draft: JobLeadDraft, status: JobLeadStatus, note: String?, nextDate: String?,
                                        today: String) -> Bool {
        updateFinance {
            let saved = $0.savingJobLead(draft, today: today)
            // A new job is found by the id the save gave it.
            guard let id = draft.leadID ?? saved.jobSwitch?.leads.last?.id else { return saved }
            return saved.updatingJobLead(id: id, status: status, note: note, nextDate: nextDate, today: today)
        }
    }

    @discardableResult func addJobLead(_ draft: JobLeadDraft, today: String) -> Bool {
        updateFinance { $0.savingJobLead(draft, today: today) }
    }

    @discardableResult func removeJobLead(id: String, today: String) -> Bool {
        updateFinance { $0.removingJobLead(id: id, today: today) }
    }

    func startLedger() {
        if data.ledger == nil { data.ledger = .newConnection }
    }

    /// For a new connection. A plan imported or restored may carry another connection's state, whose switches
    /// and links say nothing about this sheet; only the edits still owed are kept.
    func restartLedger() {
        var fresh = LedgerState.newConnection
        fresh.changes = data.ledger?.changes ?? [:]
        data.ledger = fresh
    }

    func endLedger() {
        if data.ledger != nil { data.ledger = nil }
    }

    func updateLedger(_ edit: (inout LedgerState) -> Void) {
        guard var state = data.ledger else { return }
        edit(&state)
        if state != data.ledger { data.ledger = state }
    }

    /// Takes in a sync answer. A job record is started only when the sheet has leads to put in it.
    func applyLedger(_ answer: LedgerAnswer, today: String, time: String) -> Bool {
        guard let state = data.ledger else { return false }
        let merged = LedgerMerge.apply(answer, to: jobLeads, state: state, at: time, removed: removedJobLinks)
        var plan = data
        plan.ledger = merged.state
        if merged.leads != jobLeads {
            var finance = financeWorkspace.settingUpJobSwitch(today: today)
            finance.jobSwitch?.leads = merged.leads
            finance.jobSwitch?.updatedOn = today
            guard (try? HubValidation.validate(finance)) != nil else { return false }
            plan.financeWorkspace = finance
        }
        data = plan
        return true
    }

    func acceptSuggestion(_ id: String) {
        var plan = data
        plan.acceptSuggestion(id)
        guard plan.ledger != data.ledger else { return }
        data = plan
    }

    func declineSuggestion(_ id: String) {
        var plan = data
        plan.declineSuggestion(id)
        guard plan.ledger != data.ledger else { return }
        data = plan
    }

    var healthWorkspace: HealthWorkspace {
        get { data.healthWorkspace ?? HealthWorkspace() }
        set { data.healthWorkspace = newValue }
    }
    var propertyReview: PropertyReviewData {
        get { data.propertyReview ?? PropertyReviewData() }
        set { data.propertyReview = newValue }
    }
    var connections: HubConnections {
        get { data.hubConnections ?? HubConnections() }
        set { data.hubConnections = newValue }
    }
    var purchase: PurchaseResult? { try? FinanceEngine.purchase(data.purchaseInputs) }
    var calculationError: String? {
        do { _ = try FinanceEngine.purchase(data.purchaseInputs); return nil }
        catch { return error.localizedDescription }
    }
    /// Retired checks count neither as done nor as open.
    var completedCount: Int { data.tasks.filter { $0.complete && !$0.isRetired }.count }
    var activeTaskCount: Int { data.tasks.filter { !$0.isRetired }.count }
    var requiredOpenCount: Int { data.tasks.filter { $0.required && $0.isOpen }.count }
    var openSnagCount: Int { data.snags.filter { $0.status != .accepted }.count }

    func save() {
        guard !recoveryBlocked else { return }
        do {
            try PlanValidation.validate(data)
            try encoder.encode(data).write(to: stateURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            lastSaved = Date()
            persistenceMessage = nil
            publishWidget()
        } catch {
            persistenceMessage = "Changes are visible but could not be saved. The previous saved plan is intact. \(error.localizedDescription)"
        }
    }

    func exportPlan() throws -> URL {
        try PlanValidation.validate(data)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Hub-Private-Plan.json")
        try encoder.encode(data).write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }

    func importPlan(from url: URL) throws {
        guard !recoveryBlocked else { throw StoreError.message("Import is blocked while the saved plan cannot be read.") }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let fileSize = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard fileSize < 10_000_000 else { throw StoreError.message("The plan file is too large.") }
        let bytes = try Data(contentsOf: url)
        guard bytes.count < 10_000_000 else { throw StoreError.message("The plan file is too large.") }
        // As it is in the file: an import is never topped up from the example, and only the owner's own
        // bundled plan may add the parts an older export lacks.
        let decoded = try PlanData.read(bytes).plan
        let source = try? Self.seed(for: policy)
        var incoming = source.map { Self.addingMissingHubModules(to: decoded, from: $0.plan, seedIsPersonal: $0.isPersonal) } ?? decoded
        incoming.pendingPatches = nil
        incoming = incoming.keepingSharing(of: data, hasPlan: hasSavedPlan)
        try PlanValidation.validate(incoming)
        let backup = directory.appendingPathComponent("before-import-\(UUID().uuidString).json")
        try encoder.encode(data).write(to: backup, options: [.atomic, .completeFileProtection])
        let encoded = try encoder.encode(incoming)
        try encoded.write(to: stateURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        isLoading = true; data = incoming; isLoading = false
        persistenceMessage = nil; lastSaved = Date(); publishWidget()
    }

    func resetToBundledPlan() throws {
        guard !recoveryBlocked else { throw StoreError.message("Reset is blocked while the saved plan cannot be read.") }
        let backup = directory.appendingPathComponent("before-reset-\(UUID().uuidString).json")
        try encoder.encode(data).write(to: backup, options: [.atomic, .completeFileProtection])
        var replacement = try Self.seed(for: policy).plan
        replacement.pendingPatches = nil
        try replaceSaved(with: replacement)
    }

    func addPhoto(_ bytes: Data) throws -> String {
        guard bytes.count < 24_000_000, let image = UIImage(data: bytes), let jpeg = image.jpegData(compressionQuality: 0.75) else {
            throw StoreError.message("Choose a valid photo smaller than 24 MB.")
        }
        let photos = directory.appendingPathComponent("Photos", isDirectory: true)
        try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
        let name = UUID().uuidString + ".jpg"
        try jpeg.write(to: photos.appendingPathComponent(name), options: [.atomic, .completeFileProtection])
        return name
    }

    /// Videos the owner added from the phone (the house walkthrough), beside plan.json; Application
    /// Support/Hub/Media in the real app, the test's own folder in a test.
    var mediaDirectory: URL { HouseMedia.folder(in: directory) }

    func photoURL(_ name: String) -> URL? {
        guard name == URL(fileURLWithPath: name).lastPathComponent, name.hasSuffix(".jpg") else { return nil }
        return directory.appendingPathComponent("Photos", isDirectory: true).appendingPathComponent(name)
    }

    func exportReport() throws -> URL {
        let result = try? FinanceEngine.purchase(data.purchaseInputs)
        // A figure or a date that was never entered is left out, never printed as zero.
        var lines = [data.propertyName]
        if !data.asOf.isEmpty { lines.append("Planning snapshot: \(data.asOf)") }
        if !data.meetingDate.isEmpty { lines.append("Meeting: \(data.meetingDate)") }
        if data.inputs.price > 0 { lines.append("Price discussed: \(HubFormat.fullRupees(data.inputs.price))") }
        if let sanctioned = data.inputs.sanctionedLoan { lines.append("Sanctioned loan: \(HubFormat.fullRupees(sanctioned))") }
        else if data.inputs.requestedLoan > 0 { lines.append("Loan target (not sanction): \(HubFormat.fullRupees(data.inputs.requestedLoan))") }
        lines += ["", "MEETING NOTES", data.meetingNotes, "", "MONEY"]
        if let result {
            lines += ["Illustrative monthly EMI: \(HubFormat.fullRupees(result.emi))", "Known acquisition cost: \(HubFormat.fullRupees(result.knownAcquisitionCost))", "Cash still needed using loan scenario: \(HubFormat.fullRupees(result.remainingCashRequired))", "Missing inputs: " + result.missingInputs.joined(separator: "; "), "Warnings: " + result.warnings.joined(separator: "; ")]
        }
        if data.decisionWorkspace != nil {
            do { lines += ["", "DECISION TOOLS", try DecisionEngine.meetingSummary(plan: data)] }
            catch { lines += ["", "DECISION TOOLS", "Decision summary needs correction: \(error.localizedDescription)"] }
        }
        lines += ["", "OPEN CHECKS"]
        lines += data.tasks.filter(\.isOpen).map { "[\($0.stage.title)] \($0.title): \($0.detail) \($0.notes)" }
        lines += ["", "REPAIRS & HANDOVER"]
        lines += data.snags.map { "\($0.room): \($0.issue) — \($0.status.rawValue). Fix: \($0.agreedFix). Due: \($0.dueDate). \($0.notes)" }
        lines += ["", "FURNITURE"]
        lines += data.furniture.map { "\($0.name): \($0.disposition); \($0.condition); confirmed: \($0.confirmed ? "yes" : "no")" }
        lines += ["", "EVIDENCE"]
        lines += data.evidence.map { "\($0.title) [\($0.status.rawValue), \($0.asOf)]\n\($0.summary)\nSource: \($0.source) \($0.url ?? "")" }
        lines += ["", "Private planning report. Estimates are not a bank sanction, title opinion or tax filing. Photographs stay on this device and are not included in this text export."]
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Hub-Meeting-Report.txt")
        try lines.joined(separator: "\n\n").write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
        return url
    }

    /// Kept only as a forward for HubIntents.swift and HubWidgetPublisher.swift, which a parallel branch
    /// owns; new code calls `HubFormat.fullRupees`. Delete once those two have moved.
    static func rupees(_ value: Double) -> String { HubFormat.fullRupees(value) }
}

enum StoreError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let message) = self { return message }; return nil }
}
