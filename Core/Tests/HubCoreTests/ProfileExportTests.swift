import Foundation
import Testing
@testable import HubCore

private let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("../../..").standardizedFileURL

private let tinyPDF = Data("%PDF-1.4\n%%EOF\n".utf8)

private func values(_ value: some Encodable) throws -> JSONValue {
    try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(value))
}

/// Everything a person can have in the app, invented, and the files that go with it.
private struct Rich {
    let files: ScratchProfile
    var export: ProfileExport
    let library: ResumeLibrary

    init() throws {
        files = try ScratchProfile()
        // The demo seed fills every part of the plan the app draws.
        var plan = try PlanData.read(Data(contentsOf: repository.appendingPathComponent("Hub/Resources/DemoRichPlan.json"))).plan
        plan.snags[0].photoNames = ["photo-1.jpg"]
        var ledger = LedgerState()
        ledger.sheetName = "Invented sheet"
        ledger.shareSnapshot = true
        plan.ledger = ledger
        plan.pendingPatches = [PlanPatchGroup(id: "waiting", summary: "Invented", ops: [])]

        var card = CardProfile(id: "sample-a", productKey: "axis-airtel", nickname: "Everyday", issuer: "Axis Bank",
                               network: .mastercard, last4: "4321", creditLimitINR: 200_000, cycleEndDay: 12)
        card.statementDay = 13
        card.dueOffsetDays = 20
        card.note = "Invented"
        card.hasStoredPassword = true
        var workspace = CardsWorkspace()
        workspace.profiles = [card, CardFixtures.profile("sample-b", "kiwi-neon", network: .rupay)]
        var fromStatement = CardFixtures.txn("sample-a", "2027-01-05", 1_250, merchant: "grocer")
        fromStatement.statementId = "sample-a-2027-01"
        workspace.statements = [CardStatement(
            id: "sample-a-2027-01", cardId: "sample-a", kind: .monthly, periodStart: "2026-12-13", periodEnd: "2027-01-12",
            statementDate: "2027-01-13", dueDate: "2027-02-02", importedAt: "2027-01-14T04:30:00Z",
            reconciliation: CardReconciliation(status: .ok, openingINR: 0, debitsINR: 1_250, creditsINR: 0,
                                               computedINR: 1_250, printedINR: 1_250, differenceINR: 0))]
        workspace.transactions = [fromStatement, CardFixtures.txn("sample-b", "2027-01-18", 300, manual: true)]
        workspace.ruleOverrides = [CardRuleOverride(productKey: "axis-airtel", current: CardFixtures.axis,
                                                    approvedOn: "2027-01-02", history: [CardFixtures.axis])]
        workspace.maskTerms = ["Invented Name"]
        workspace.lastRulesRefresh = "2027-01-02"
        workspace.seededIds = CardsSeedRecord(profiles: ["sample-a"])

        var export = ProfileExport(plan: plan, cards: workspace, today: "2027-01-20")
        export.settings = ProfileSettings(name: "Meera Rao", hiddenAreas: ["health"])
        export.connection = ProfileConnection(address: URL(string: "https://hub.example.com"),
                                              sheetAddress: URL(string: "https://script.google.com/macros/s/INVENTED/exec"))
        export.documents = [try files.write("app/Demo sanction letter.pdf", tinyPDF),
                            try files.write("app/DemoWalkthrough.mp4", Data("video".utf8))]
        export.media = [try files.write("app/PropertyPlan.jpg", Data("picture".utf8))]
        export.photos = [try files.write("app/photo-1.jpg", Data("snag".utf8))]
        export.resume = ["facts.json": try files.write("app/Resume/facts.json", #"{"mayClaim":["Swift"]}"#),
                         "name.txt": try files.write("app/Resume/name.txt", "Meera Rao\n"),
                         "resume.tex": try files.write("app/Resume/resume.tex", "main tex"),
                         "resume.pdf": try files.write("app/Resume/resume.pdf", tinyPDF)]
        var library = ResumeLibrary()
        _ = library.keepAsMain(ResumeCopy(id: "first", createdAt: "2027-01-01T00:00:00Z", label: "First",
                                          fileName: "Meera-Rao.pdf"), openLeadIDs: [])
        _ = library.keepAsMain(ResumeCopy(id: "second", createdAt: "2027-01-10T00:00:00Z", label: "Second",
                                          fileName: "Meera-Rao.pdf"), openLeadIDs: [])
        for id in ["first", "second"] {
            try files.write("app/Resume/versions/\(id).tex", "\(id) tex")
            try files.write("app/Resume/versions/\(id).pdf", tinyPDF)
        }
        try files.write("app/Resume/index.json", JSONEncoder().encode(library))
        export.resumeFolder = files.root.appendingPathComponent("app/Resume")
        self.export = export
        self.library = library
    }

    var folder: URL { files.root.appendingPathComponent("out") }
}

@Suite("Profile export")
struct ProfileExportTests {
    @Test("a full export reads back with nothing lost")
    func roundTrip() throws {
        let rich = try Rich(); defer { rich.files.remove() }
        let notes = try rich.export.write(to: rich.folder)
        #expect(notes == [])
        let profile = try ProfileFolder.read(rich.folder)
        #expect(profile.notes == [])
        #expect(profile.updated == "2027-01-20")

        var expected = rich.export.plan
        expected.ledger = nil
        expected.pendingPatches = nil
        let plan = try #require(profile.plan)
        #expect(try values(plan) == values(expected))

        let seed = try #require(profile.cards)
        for cards in [CardsWorkspace().importing(seed), CardsWorkspace().seeded(with: seed)] {
            var held = rich.export.cards
            held.profiles[0].hasStoredPassword = false
            #expect(cards.profiles == held.profiles)
            #expect(cards.statements == held.statements)
            #expect(cards.transactions == held.transactions)
            #expect(cards.ruleOverrides == held.ruleOverrides)
            #expect(cards.maskTerms == held.maskTerms)
            #expect(cards.lastRulesRefresh == held.lastRulesRefresh)
        }

        #expect(profile.settings == rich.export.settings)
        #expect(profile.connection == rich.export.connection)
        #expect(profile.documents.map(\.name) == ["Demo sanction letter.pdf"])
        #expect(Set(profile.media.map(\.name)) == ["DemoWalkthrough.mp4", "PropertyPlan.jpg"])
        #expect(profile.photos.map(\.name) == ["photo-1.jpg"])
        #expect(Set(profile.resume.map(\.name)) == Set(ProfileFolder.resumeNames))
        #expect(profile.resumeLibrary == rich.library)
        #expect(profile.resumeHistory.count == 5)
        #expect(profile.summary.photos == ["photo-1.jpg"])
        #expect(profile.summary.resumeCopies == 2)
        #expect(profile.summary.hasSettings)
    }

    @Test("an empty app exports a folder that imports")
    func empty() throws {
        let scratch = try ScratchProfile(); defer { scratch.remove() }
        let export = ProfileExport(plan: PlanData.blank(today: "2027-01-20"), cards: CardsWorkspace(), today: "2027-01-20")
        let folder = scratch.root.appendingPathComponent("out")
        #expect(try export.write(to: folder) == [])
        let profile = try ProfileFolder.read(folder)
        #expect(profile.plan != nil && profile.cards == nil && profile.settings == nil && profile.connection == nil)
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("build.json").path))
    }

    @Test("no token, key, password flag or sheet switch is written")
    func secrets() throws {
        let rich = try Rich(); defer { rich.files.remove() }
        _ = try rich.export.write(to: rich.folder)
        let plan = try String(contentsOf: rich.folder.appendingPathComponent(ProfileFolder.planPath), encoding: .utf8)
        #expect(!plan.contains("\"ledger\""))
        #expect(!plan.contains("Invented sheet"))
        #expect(!plan.contains("pendingPatches"))
        let cards = try String(contentsOf: rich.folder.appendingPathComponent(ProfileFolder.cardsPath), encoding: .utf8)
        #expect(!cards.contains("\"hasStoredPassword\" : true"))
        let connection = try values(JSONDecoder().decode(
            [String: String].self, from: Data(contentsOf: rich.folder.appendingPathComponent("hub/connection.json"))))
        guard case .object(let fields) = connection else { Issue.record("not an object"); return }
        #expect(Set(fields.keys) == ["address", "sheetAddress"])
    }

    @Test("a file the plan names and nobody holds is said, not passed over")
    func missingFiles() throws {
        var rich = try Rich(); defer { rich.files.remove() }
        rich.export.documents = []
        rich.export.photos = []
        let notes = try rich.export.write(to: rich.folder)
        #expect(Set(notes.map(\.path)) == ["documents/Demo sanction letter.pdf", "media/DemoWalkthrough.mp4",
                                           "photos/photo-1.jpg"])
    }

    @Test("a résumé copy whose file is gone is left out, the others kept")
    func brokenCopy() throws {
        let rich = try Rich(); defer { rich.files.remove() }
        try FileManager.default.removeItem(at: rich.files.root.appendingPathComponent("app/Resume/versions/first.pdf"))
        let notes = try rich.export.write(to: rich.folder)
        #expect(notes.map(\.path) == ["resume/index.json"])
        let profile = try ProfileFolder.read(rich.folder)
        #expect(profile.resumeLibrary?.copies.map(\.id) == ["second"])
        #expect(profile.notes == [])
    }

#if os(macOS)
    /// The other side of the format: what the app writes must pass the script a person checks a folder with.
    @Test("the exported folder passes hub_profile.py check")
    func scriptAcceptsIt() throws {
        let rich = try Rich(); defer { rich.files.remove() }
        _ = try rich.export.write(to: rich.folder)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["python3", "-I", repository.appendingPathComponent("scripts/hub_profile.py").path,
                             "check", rich.folder.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        #expect(process.terminationStatus == 0, "\(output)")
        #expect(!output.contains("does not read this file"), "\(output)")
        for line in ["cards: 2", "settings: yes", "repair photos: 1", "résumé copies: 2", "hub: address, sheet address"] {
            #expect(output.contains(line), "\(line) missing from: \(output)")
        }
    }
#endif
}

@Suite("Importing cards onto a phone")
struct ProfileCardsTests {
    private var card: CardProfile {
        var card = CardProfile(id: "a", productKey: "kiwi-neon", nickname: "Phone name", issuer: "YES Bank",
                               network: .rupay, last4: "1111", creditLimitINR: 50_000, cycleEndDay: 4)
        card.hasStoredPassword = true
        return card
    }

    private var phone: CardsWorkspace {
        var phone = CardsWorkspace()
        phone.profiles = [card]
        var row = CardFixtures.txn("a", "2027-01-05", 100, manual: true)
        row.ownerEdited = true
        phone.transactions = [row]
        return phone
    }

    @Test("a card already here takes what the folder states and keeps the rest")
    func update() throws {
        var theirs = CardProfile(id: "a", productKey: "kiwi-neon", nickname: "a")
        theirs.creditLimitINR = 90_000
        var row = phone.transactions[0]
        row.description = "older words"
        let added = CardFixtures.txn("a", "2027-01-09", 40, manual: true)
        let result = phone.importing(CardsSeed(profiles: [theirs], transactions: [row, added]))
        #expect(result.profiles.count == 1)
        #expect(result.profiles[0].creditLimitINR == 90_000)
        #expect(result.profiles[0].nickname == "Phone name")
        #expect(result.profiles[0].last4 == "1111")
        #expect(result.profiles[0].network == .rupay)
        #expect(result.profiles[0].hasStoredPassword)
        #expect(result.transactions == phone.transactions + [added])
        #expect(result.importing(CardsSeed(profiles: [theirs], transactions: [row, added])) == result)
        try CardsValidation.validate(result)
    }

    @Test("a card removed earlier comes back with its rows when the folder is imported")
    func removedReturns() throws {
        let row = CardFixtures.txn("a", "2027-01-05", 100, manual: true)
        let seed = CardsSeed(profiles: [card], transactions: [row])
        let removed = try CardsWorkspace().seeded(with: seed).removingProfile(id: "a")
        #expect(removed.seeded(with: seed).profiles.isEmpty)
        let back = removed.importing(seed)
        #expect(back.profiles.map(\.id) == ["a"])
        #expect(back.transactions.map(\.id) == [row.id])
        #expect(!back.profiles[0].hasStoredPassword)
    }

    @Test("an older approved rule does not replace a later one")
    func laterRuleStays() {
        var phone = CardsWorkspace()
        phone.ruleOverrides = [CardRuleOverride(productKey: "axis-airtel", current: CardFixtures.axis, approvedOn: "2027-03-01")]
        let older = CardRuleOverride(productKey: "axis-airtel", current: CardFixtures.axis, approvedOn: "2027-01-01")
        #expect(phone.importing(CardsSeed(ruleOverrides: [older])).ruleOverrides == phone.ruleOverrides)
    }

    @Test("a launch never adds history to a card that is already here")
    func launchLeavesHistory() {
        var statement = CardFixtures.txn("a", "2027-01-07", 75)
        statement.statementId = "s"
        let seed = CardsSeed(profiles: [card], transactions: [statement], statements: [CardStatement(
            id: "s", cardId: "a", kind: .monthly, importedAt: "2027-01-10T00:00:00Z",
            reconciliation: CardReconciliation(status: .notApplicable, openingINR: nil, debitsINR: 75, creditsINR: 0,
                                               computedINR: nil, printedINR: nil, differenceINR: nil))])
        let launched = phone.seeded(with: seed)
        #expect(launched.statements.isEmpty)
        #expect(launched.transactions == phone.transactions)
    }

    private func statement(_ id: String, _ rows: [Double]) -> (CardStatement, [CardTransaction]) {
        let statement = CardStatement(id: id, cardId: "a", kind: .monthly, periodStart: "2026-12-13", periodEnd: "2027-01-12",
                                      statementDate: "2027-01-13", importedAt: "2027-01-14T00:00:00Z",
                                      reconciliation: CardReconciliation(status: .notApplicable, openingINR: nil, debitsINR: 0,
                                                                         creditsINR: 0, computedINR: nil, printedINR: nil,
                                                                         differenceINR: nil))
        return (statement, rows.map { amount in
            var row = CardFixtures.txn("a", "2027-01-05", amount)
            row.statementId = id
            return row
        })
    }

    @Test("a typed charge a statement replaced, or the owner removed, does not come back from an older folder")
    func removedRowsStayGone() throws {
        let typed = CardFixtures.txn("a", "2027-01-05", 100, manual: true)
        let mistake = CardFixtures.txn("a", "2027-01-06", 7, manual: true)
        var before = phone
        before.transactions = [typed, mistake]
        let exported = before.profileSeed()

        var after = before.removingManualRow(id: mistake.id)
        let (held, rows) = statement("s", [100])
        after.statements = [held]
        after.transactions = rows
        after.removedRowIds = (after.removedRowIds ?? []) + [typed.id]
        for result in [after.importing(exported), after.seeded(with: exported)] {
            #expect(result.transactions == rows)
        }
        // The record survives the cards file.
        let read = try JSONDecoder().decode(CardsWorkspace.self, from: JSONEncoder().encode(after))
        #expect(read.removedRowIds == after.removedRowIds)
    }

    @Test("a launch after a card was removed adds no row for it, so the cards still save")
    func rowsOfARemovedCard() throws {
        let typed = CardFixtures.txn("a", "2027-01-05", 100, manual: true)
        var before = phone
        before.transactions = [typed]
        let exported = before.profileSeed()
        let removed = try before.removingProfile(id: "a")
        let launched = removed.seeded(with: exported)
        #expect(launched.transactions.isEmpty)
        try CardsValidation.validate(launched)
    }

    @Test("one statement read on two phones is added once, and accounts for what was typed")
    func sameStatementOtherId() {
        let (mine, myRows) = statement("s-here", [100])
        let (theirs, theirRows) = statement("s-there", [100])
        var phone = phone
        phone.statements = [mine]
        phone.transactions = myRows
        let typed = CardFixtures.txn("a", "2027-01-04", 100, manual: true)
        let result = phone.importing(CardsSeed(profiles: [card], transactions: theirRows + [typed], statements: [theirs]))
        #expect(result.statements.map(\.id) == ["s-here"])
        #expect(result.transactions.filter { $0.statementId == "s-there" }.isEmpty)

        // A folder that never saw this phone's statement: its typed row is that charge.
        #expect(phone.importing(CardsSeed(profiles: [card], transactions: [typed])).transactions == myRows)

        // And the other way round: an arriving statement replaces the row typed here.
        var typedHere = self.phone
        typedHere.transactions = [typed]
        let arrived = typedHere.importing(CardsSeed(profiles: [card], transactions: theirRows, statements: [theirs]))
        #expect(arrived.transactions == theirRows)
        #expect(arrived.removedRowIds == [typed.id])
    }

    @Test("an annual statement from another phone adds no row for a month already here")
    func monthlyWinsAcrossPhones() {
        let (monthly, rows) = statement("month", [100])
        var (annual, yearRows) = statement("year", [100, 40])
        annual.kind = .annual
        annual.periodStart = "2026-04-01"
        annual.periodEnd = "2027-03-31"
        yearRows[1].date = "2026-08-05"
        var here = phone
        here.statements = [monthly]
        here.transactions = rows
        let result = here.importing(CardsSeed(profiles: [card], transactions: yearRows, statements: [annual]))
        #expect(result.transactions == rows + [yearRows[1]])
    }

    @Test("a month's statement arriving over the year's keeps every charge once")
    func monthlyArrivesOverAnnual() {
        let (monthly, rows) = statement("month", [100])
        var (annual, yearRows) = statement("year", [100])
        annual.kind = .annual
        annual.periodStart = "2026-04-01"
        annual.periodEnd = "2027-03-31"
        // The same charge has the same id in both statements.
        yearRows[0].id = rows[0].id
        var here = phone
        here.statements = [annual]
        here.transactions = yearRows
        let folder = CardsSeed(profiles: [card], transactions: rows, statements: [monthly])
        let result = here.importing(folder)
        #expect(result.transactions == rows)
        #expect(result.importing(folder).transactions == rows)

        // A typed charge beside the month is not used up by a year's row the month already covers.
        let typed = CardFixtures.txn("a", "2027-01-13", 100, manual: true)
        var mine = phone
        mine.statements = [monthly]
        mine.transactions = rows + [typed]
        var other = yearRows[0]
        other.id = "read-differently"
        other.date = "2027-01-12"
        let merged = mine.importing(CardsSeed(profiles: [card], transactions: [other], statements: [annual]))
        #expect(merged.transactions == rows + [typed])
    }

    @Test("a card removed and imported again comes back with its typed charges")
    func removedCardReturnsWhole() throws {
        let typed = CardFixtures.txn("a", "2027-01-05", 100, manual: true)
        var before = phone
        before.transactions = [typed]
        let exported = before.profileSeed()
        var after = before
        after.removedRowIds = [typed.id]
        after.transactions = []
        let back = try after.removingProfile(id: "a").importing(exported)
        #expect(back.transactions == [typed])
        #expect(back.removedRowIds?.isEmpty != false)
    }

    @Test("a hand-written card that leaves a setting out does not change it")
    func unstatedSettings() throws {
        var phone = phone
        phone.profiles[0].active = false
        phone.profiles[0].isDebit = true
        phone.profiles[0].datesEstimated = true
        let short = try JSONDecoder().decode(CardsSeed.self, from: Data(#"{"profiles":[{"id":"a","productKey":"kiwi-neon"}]}"#.utf8))
        let kept = phone.importing(short).profiles[0]
        #expect(!kept.active && kept.isDebit && kept.datesEstimated)
        let said = try JSONDecoder().decode(CardsSeed.self, from: Data(
            #"{"profiles":[{"id":"a","productKey":"kiwi-neon","active":true,"isDebit":false,"datesEstimated":false}]}"#.utf8))
        let changed = phone.importing(said).profiles[0]
        #expect(changed.active && !changed.isDebit && !changed.datesEstimated)
    }

    @Test("a cards file written before history was exported still reads")
    func olderFile() throws {
        let seed = try JSONDecoder().decode(CardsSeed.self, from: Data(contentsOf:
            templateProfile.appendingPathComponent("cards/CardsPersonal.json")))
        #expect(seed.statements == nil && seed.ruleOverrides == nil && seed.quarantinedOverrides == nil)
        #expect(CardsWorkspace().importing(seed).profiles.count == 2)
    }
}

@Suite("Parts of a profile folder that may be refused")
struct ProfileExportReadTests {
    @Test("settings must be a name and known areas")
    func settings() throws {
        let scratch = try ScratchProfile(); defer { scratch.remove() }
        try scratch.write("settings.json", #"{"name":"Meera","hiddenAreas":["health","made-up"]}"#)
        let profile = try ProfileFolder.read(scratch.root)
        #expect(profile.settings == ProfileSettings(name: "Meera", hiddenAreas: ["health"]))
        #expect(profile.notes.map(\.path) == ["settings.json"])
        try scratch.copyTemplate("cards/CardsPersonal.json")
        try scratch.write("settings.json", #"{"name":7}"#)
        let refused = try ProfileFolder.read(scratch.root)
        #expect(refused.settings == nil)
        #expect(refused.notes.map(\.path) == ["settings.json"])
    }

    @Test("a résumé list naming a path, or a missing file, brings in no copies", arguments: ["../../plan", "gone"])
    func unsafeHistory(id: String) throws {
        let scratch = try ScratchProfile(); defer { scratch.remove() }
        try scratch.copyTemplate("cards/CardsPersonal.json")
        var library = ResumeLibrary()
        _ = library.keepAsMain(ResumeCopy(id: id, createdAt: "", label: "", fileName: "r.pdf"), openLeadIDs: [])
        try scratch.write("resume/index.json", JSONEncoder().encode(library))
        let profile = try ProfileFolder.read(scratch.root)
        #expect(profile.resumeLibrary == nil && profile.resumeHistory.isEmpty)
        #expect(profile.notes.map(\.path) == ["resume/index.json"])
    }

    @Test("a résumé copy whose file name is a path brings in no copies", arguments: ["../../plan.json", "a/b.pdf", ".hidden"])
    func unsafeFileName(name: String) throws {
        let scratch = try ScratchProfile(); defer { scratch.remove() }
        try scratch.copyTemplate("cards/CardsPersonal.json")
        var library = ResumeLibrary()
        _ = library.keepAsMain(ResumeCopy(id: "a", createdAt: "", label: "", fileName: name, hasTex: false, hasPDF: false),
                               openLeadIDs: [])
        try scratch.write("resume/index.json", JSONEncoder().encode(library))
        let profile = try ProfileFolder.read(scratch.root)
        #expect(profile.resumeLibrary == nil)
        #expect(profile.notes.map(\.path) == ["resume/index.json"])
        #expect(ResumeFileName.safe(name) == ResumeFileName.standard)
    }

    @Test("an amount too large to be real refuses the cards file")
    func hugeAmount() throws {
        let scratch = try ScratchProfile(); defer { scratch.remove() }
        try scratch.copyTemplate("plan/PersonalPlan.json")
        try scratch.write("cards/CardsPersonal.json", #"""
        {"profiles":[{"id":"a","productKey":"p"}],
         "statements":[{"id":"s","cardId":"a","totals":{"totalDue":1e30},"reconciliation":{}}]}
        """#)
        let profile = try ProfileFolder.read(scratch.root)
        #expect(profile.cards == nil)
        #expect(profile.notes.map(\.path) == ["cards/CardsPersonal.json"])
    }
}

@Suite("Nothing is left out of an export without being decided")
struct ProfileExportInventoryTests {
    private func labels(_ value: Any) -> Set<String> { Set(Mirror(reflecting: value).children.compactMap(\.label)) }

    @Test("every part of the plan is exported or left out on purpose")
    func plan() {
        #expect(labels(PlanData.blank(today: "2027-01-20")) == Set(ProfileExportInventory.planKeys.keys))
    }

    @Test("every part of the cards is exported or left out on purpose")
    func cards() {
        #expect(labels(CardsWorkspace()) == Set(ProfileExportInventory.cardKeys.keys))
    }

    @Test("every setting a backup carries is exported or left out on purpose")
    func settings() {
        let listed = Array(BackupInventory.settingsKeys.keys) + Array(BackupInventory.settingsPrefixes.keys)
        #expect(Set(listed) == Set(ProfileExportInventory.settingsKeys.keys))
    }

    @Test("two exports on one day do not share a folder name")
    func folderNames() {
        let first = Date(timeIntervalSince1970: 1_000_000)
        let name = ProfileExport.folderName(today: "2027-01-05", at: first)
        #expect(name.hasPrefix("Hub profile 2027-01-05 "))
        #expect(name != ProfileExport.folderName(today: "2027-01-05", at: first.addingTimeInterval(1)))
    }

    /// Names the code builds paths from that are not files of the person's data.
    private static let notData: Set<String> = [
        // Temporary files, shares and test stand-ins.
        "Hub-saved-plan.json", "Hub-Private-Plan.json", "Hub-Meeting-Report.txt", "Hub-saved-cards.json",
        "Hub-Pending-Import-", "hub-profile-", "hub-test-documents", "plan-", "plan-demo-", "plan-sample-", "cards-",
        "picked-", "resume-share", "resume-share/proposal-", "Hub backup ", "picked.hubbackup", "sandbox-",
        "Hub profile ", "hub-export-",
        // The backup's own workings.
        "Library/HubRestore", "Library/Application Support/", "ApplicationSupport", "undo", "undo.earlier", "journal",
        "capture-", "partial-", "incoming", "done.json", "files", "id", "settings.plist",
    ]

    @Test("every file name the code writes is classified")
    func files() throws {
        let pattern = #/appending(?:PathComponent|Path)?\((?:component: |path: )?"([^"]*)/#
        var found: [String: String] = [:]
        for folder in ["Hub", "Core/Sources", "Shared", "HubWidgets"] {
            let walk = FileManager.default.enumerator(at: repository.appendingPathComponent(folder), includingPropertiesForKeys: nil)
            while let url = walk?.nextObject() as? URL {
                guard url.pathExtension == "swift" else { continue }
                for match in try String(contentsOf: url, encoding: .utf8).matches(of: pattern) {
                    // Up to the first interpolation, which is what stays the same from file to file.
                    var name = String(match.output.1)
                    if let cut = name.range(of: "\\(") { name = String(name[..<cut.lowerBound]) }
                    if !name.isEmpty { found[name] = url.lastPathComponent }
                }
            }
        }
        #expect(found["plan.json"] != nil, "the scan found nothing")
        let known = Set(ProfileExportInventory.dataEntries.keys).union(Self.notData)
        for (name, file) in found.sorted(by: { $0.key < $1.key }) {
            let folder = name.hasSuffix("/") ? String(name.dropLast()) : name
            #expect(known.contains(name) || known.contains(folder),
                    "\(file) writes \(name): add it to ProfileExportInventory.dataEntries (and export it) or to notData")
        }
    }
}
