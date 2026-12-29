import XCTest
@testable import HubCore

private final class Settings: BackupSettings, @unchecked Sendable {
    var values: [String: Any] = [:]
    func all() -> [String: Any] { values }
    func set(_ value: Any?, forKey key: String) { values[key] = value }
}

private final class Secrets: BackupSecrets, @unchecked Sendable {
    var values: [[String]: String] = [:]
    func items() throws -> [BackupSecret] {
        values.compactMap { key, value in
            if case .derived = BackupInventory.classify(service: key[0]) { return nil }
            return BackupSecret(service: key[0], account: key[1], value: value)
        }
    }
    func value(service: String, account: String) throws -> String? { values[[service, account]] }
    func set(_ item: BackupSecret) throws { values[[item.service, item.account]] = item.value }
    func remove(service: String, account: String) throws { values[[service, account]] = nil }
}

/// A phone made of a temporary folder, a dictionary of settings and a dictionary of Keychain items.
private struct Phone {
    let root: URL
    let settings = Settings()
    let secrets = Secrets()
    var engine: BackupEngine

    init() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("backup-test-\(UUID().uuidString)")
        self.root = root
        let folders = Dictionary(uniqueKeysWithValues: BackupInventory.folders.map { ($0.name, root.appendingPathComponent($0.path)) })
        engine = BackupEngine(locations: BackupLocations(folders: folders, work: root.appendingPathComponent("Library/HubRestore")),
                              settings: settings, secrets: secrets)
        engine.iterations = 1_000
    }

    func write(_ path: String, _ data: Data) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }

    /// Every file in the backed-up folders, with its bytes.
    var files: [String: Data] {
        var result: [String: Data] = [:]
        for (_, path) in BackupInventory.folders {
            let folder = root.appendingPathComponent(path)
            for file in BackupEngine.filePaths(under: folder) { result[path + "/" + file] = try? Data(contentsOf: folder.appendingPathComponent(file)) }
        }
        return result
    }

    var state: State {
        // Without the derived items, such as what an undo would put back.
        State(files: files, settings: settings.values as NSDictionary,
              secrets: secrets.values.filter { BackupInventory.classify(service: $0.key[0]) == .backedUp })
    }

    func wipe() {
        for (_, path) in BackupInventory.folders { try? FileManager.default.removeItem(at: root.appendingPathComponent(path)) }
        settings.values = [:]
        secrets.values = [:]
    }

    func backUp(password: String?, bundled: (String) -> URL? = { _ in nil }) throws -> URL {
        let url = root.appendingPathComponent("\(UUID().uuidString).hubbackup")
        try engine.pack(engine.capture(bundled: bundled), to: url, password: password, createdAt: Date(timeIntervalSince1970: 1_800_000_000),
                        appVersion: "3.2", appBuild: "43")
        return url
    }

    /// Says yes to every address change unless a test passes its own answer.
    func restore(_ url: URL, password: String? = nil,
                 accepting: Set<BackupAddressChange.Connection> = Set(BackupAddressChange.Connection.allCases)) throws {
        try engine.restore(engine.open(url, password: password), accepting: accepting)
    }

    /// Fills every inventoried location with its own value. A location added to the inventory without
    /// one here fails testFillCoversTheWholeInventory.
    func fill(_ tag: String) throws {
        let plan = PlanData()
        let data = "Library/Application Support/\(BackupInventory.dataFolderName)"
        try write("\(data)/plan.json", JSONEncoder().encode(plan) + Data(tag.utf8.map { _ in 32 }))
        try write("\(data)/cards.json", Data("cards \(tag)".utf8))
        try write("\(data)/Photos/\(tag).jpg", Data("photo \(tag)".utf8))
        try write("\(data)/Documents/paper-\(tag).pdf", Data("pdf \(tag)".utf8))
        // Over two chunks, so the streaming is exercised.
        try write("\(data)/Media/walkthrough-\(tag).mov", Data((0..<(5 << 19)).map { UInt8(truncatingIfNeeded: $0 &* 31) }))
        try write("\(data)/before-import-\(tag).json", Data("old \(tag)".utf8))
        try write("Library/Application Support/HubScheduleBackups/reminder-\(tag).json", Data("schedule \(tag)".utf8))
        try write("Library/Application Support/SomeLaterFeature/x.bin", Data("later \(tag)".utf8))
        try write("Documents/\(tag).txt", Data())
        for key in BackupInventory.settingsKeys.keys { settings.values[key] = "\(key) \(tag)" }
        for prefix in BackupInventory.settingsPrefixes.keys { settings.values[prefix + tag] = true }
        settings.values["hub.summary.pins"] = ["a", tag]
        for (service, account) in [(BackupInventory.bridgeService, "url"), (BackupInventory.bridgeService, "token"),
                                   (BackupInventory.ledgerService, "url"), (BackupInventory.ledgerService, "key"),
                                   (BackupInventory.statementService, "card-1"), (BackupInventory.statementService, "card-2")] {
            secrets.values[[service, account]] = "\(account) \(tag)"
        }
    }
}

private func assertSame(_ a: State, _ b: State, _ note: String = "", file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(a.files, b.files, "files " + note, file: file, line: line)
    XCTAssertEqual(a.settings, b.settings, "settings " + note, file: file, line: line)
    XCTAssertEqual(a.secrets, b.secrets, "secrets " + note, file: file, line: line)
}

private struct State: Equatable {
    var files: [String: Data]
    var settings: NSDictionary
    var secrets: [[String]: String]
}

final class BackupTests: XCTestCase {
    private var phone = Phone()
    override func tearDown() { try? FileManager.default.removeItem(at: phone.root) }

    func testFillCoversTheWholeInventory() throws {
        try phone.fill("a")
        XCTAssertTrue(BackupInventory.settingsKeys.keys.allSatisfy { phone.settings.values[$0] != nil })
        for (_, path) in BackupInventory.folders { XCTAssertTrue(phone.files.keys.contains { $0.hasPrefix(path + "/") }, path) }
        for service in [BackupInventory.bridgeService, BackupInventory.ledgerService, BackupInventory.statementService] {
            XCTAssertTrue(phone.secrets.values.keys.contains { $0[0] == service }, service)
        }
    }

    func testWithAPasswordEverythingComesBack() throws {
        try phone.fill("a")
        let before = phone.state
        let url = try phone.backUp(password: "correct horse")
        XCTAssertNil(try Data(contentsOf: url).range(of: Data("token a".utf8)))
        XCTAssertNil(try Data(contentsOf: url).range(of: Data("photo a".utf8)))
        phone.wipe()
        try phone.restore(url, password: "correct horse")
        assertSame(phone.state, before)
    }

    func testWithoutAPasswordEverythingButTheSecretsComesBack() throws {
        try phone.fill("a")
        var expected = phone.state
        let url = try phone.backUp(password: nil)
        let bytes = try Data(contentsOf: url)
        for secret in ["token a", "key a", "card-1 a", "card-2 a"] { XCTAssertNil(bytes.range(of: Data(secret.utf8)), secret) }
        let contents = try phone.engine.open(url, password: nil)
        XCTAssertEqual(contents.manifest.leftOut, ["Hub app token", "Shared sheet key", "2 statement passwords"])
        phone.wipe()
        try phone.restore(url)
        expected.secrets = expected.secrets.filter { $0.key[1] == "url" }
        assertSame(phone.state, expected)
    }

    func testRestoreReplacesWhatWasThereAndUndoPutsItBackOnce() throws {
        try phone.fill("a")
        let backedUp = phone.state
        let url = try phone.backUp(password: "correct horse")
        phone.wipe()
        try phone.fill("b")
        phone.settings.values["AppleLanguages"] = ["en"]
        let replaced = phone.state
        XCTAssertNil(phone.engine.undoableRestore)
        try phone.restore(url, password: "correct horse")
        var expected = backedUp
        let system = NSMutableDictionary(dictionary: expected.settings)
        system["AppleLanguages"] = ["en"]
        expected.settings = system
        assertSame(phone.state, expected)
        XCTAssertNotNil(phone.engine.undoableRestore)
        try phone.engine.undoRestore()
        assertSame(phone.state, replaced)
        XCTAssertNil(phone.engine.undoableRestore)
        XCTAssertFalse(phone.secrets.values.keys.contains { $0[0] == BackupInventory.undoService })
    }

    private var bridgeURL: String? {
        get { phone.secrets.values[[BackupInventory.bridgeService, "url"]] }
        set { phone.secrets.values[[BackupInventory.bridgeService, "url"]] = newValue }
    }
    private var bridgeToken: String? { phone.secrets.values[[BackupInventory.bridgeService, "token"]] }

    func testAPlainFileCannotSendTheSavedTokenToAnotherAddress() throws {
        try phone.fill("a")
        let url = try phone.backUp(password: nil)
        try phone.restore(url, accepting: [])
        XCTAssertEqual(bridgeToken, "token a", "same address keeps it")
        bridgeURL = "https://elsewhere.example"
        try phone.restore(url, accepting: [])
        XCTAssertEqual(bridgeURL, "https://elsewhere.example", "the address in use stays unless the person says so")
        XCTAssertEqual(bridgeToken, "token a")
        try phone.restore(url, accepting: [.bridge])
        XCTAssertEqual(bridgeURL, "url a")
        XCTAssertNil(bridgeToken, "the saved token does not follow to another address")
        XCTAssertEqual(phone.secrets.values[[BackupInventory.ledgerService, "key"]], "key a")
    }

    func testAProtectedFileCannotRepointAConnectionWithoutBeingAsked() throws {
        try phone.fill("a")
        let url = try phone.backUp(password: "correct horse")
        bridgeURL = "https://elsewhere.example"
        phone.secrets.values[[BackupInventory.bridgeService, "token"]] = "token mine"
        phone.secrets.values[[BackupInventory.ledgerService, "key"]] = "key mine"
        try phone.restore(url, password: "correct horse", accepting: [])
        XCTAssertEqual(bridgeURL, "https://elsewhere.example")
        XCTAssertEqual(bridgeToken, "token mine", "neither the file's address nor its token")
        XCTAssertEqual(phone.secrets.values[[BackupInventory.ledgerService, "key"]], "key a", "same address: the file's key")
        try phone.restore(url, password: "correct horse", accepting: [.bridge])
        XCTAssertEqual(bridgeURL, "url a")
        XCTAssertEqual(bridgeToken, "token a")
    }

    func testAPhoneWithNoConnectionGetsOneOnlyWhenAsked() throws {
        for password in [nil, "correct horse"] {
            try phone.fill("a")
            let url = try phone.backUp(password: password)
            phone.wipe()
            let contents = try phone.engine.open(url, password: password)
            XCTAssertEqual(try phone.engine.addressChanges(contents).map(\.connection), [.bridge, .ledger])
            try phone.engine.restore(contents)
            XCTAssertNil(bridgeURL)
            XCTAssertNil(bridgeToken)
            XCTAssertNil(phone.secrets.values[[BackupInventory.ledgerService, "key"]])
            phone.wipe()
        }
    }

    func testARemovedConnectionLeavesNoSecretInWhatUndoKeeps() throws {
        try phone.fill("a")
        let url = try phone.backUp(password: "correct horse")
        phone.wipe()
        try phone.fill("b")
        try phone.restore(url, password: "correct horse")
        bridgeURL = nil
        phone.secrets.values[[BackupInventory.bridgeService, "token"]] = nil
        try phone.engine.forget(.bridge)
        XCTAssertFalse(phone.secrets.values.values.contains { $0.contains("token b") })
        try phone.engine.undoRestore()
        XCTAssertNil(bridgeToken)
        XCTAssertEqual(phone.secrets.values[[BackupInventory.ledgerService, "key"]], "key b", "the rest still comes back")
    }

    func testAnUntouchedRestoreHasNothingToConfirm() throws {
        try phone.fill("a")
        let url = try phone.backUp(password: "correct horse")
        XCTAssertEqual(try phone.engine.addressChanges(phone.engine.open(url, password: "correct horse")), [])
    }

    func testARestoredFileDoesNotFillInAConnectionScreen() throws {
        let file = "Library/Application Support/\(BackupInventory.dataFolderName)/\(BackupInventory.addressSuggestionFile)"
        try phone.fill("a")
        try phone.write(file, Data(#"{"address":"https://from-the-file.example"}"#.utf8))
        let url = try phone.backUp(password: nil)
        phone.wipe()
        try phone.restore(url, accepting: [])
        XCTAssertNil(phone.files[file])
        try phone.write(file, Data("mine".utf8))
        try phone.restore(url, accepting: [])
        XCTAssertEqual(phone.files[file], Data("mine".utf8), "this phone's own stays")
    }

    func testABackupWithNoConnectionKeepsThisPhones() throws {
        try phone.fill("a")
        for service in [BackupInventory.bridgeService, BackupInventory.ledgerService] {
            for account in ["url", "token", "key"] { phone.secrets.values[[service, account]] = nil }
        }
        // A secret whose address the file does not carry must not be installed beside this phone's.
        phone.secrets.values[[BackupInventory.ledgerService, "key"]] = "key a"
        let url = try phone.backUp(password: "correct horse")
        phone.wipe()
        try phone.fill("b")
        try phone.restore(url, password: "correct horse")
        XCTAssertEqual(bridgeURL, "url b")
        XCTAssertEqual(bridgeToken, "token b")
        XCTAssertEqual(phone.secrets.values[[BackupInventory.ledgerService, "url"]], "url b")
        XCTAssertEqual(phone.secrets.values[[BackupInventory.ledgerService, "key"]], "key b")
        XCTAssertEqual(phone.secrets.values[[BackupInventory.statementService, "card-1"]], "card-1 a", "the rest is the file's")
    }

    private var planPath: String { "Library/Application Support/\(BackupInventory.dataFolderName)/plan.json" }

    private func writePlan(sharing: Bool) throws {
        var plan = PlanData()
        var ledger = LedgerState()
        ledger.shareAgenda = sharing
        ledger.includeAmounts = sharing
        ledger.shareSnapshot = sharing
        ledger.snapshotNeedsClearing = !sharing
        ledger.sheetName = sharing ? "Sheet of the file" : "Sheet of this phone"
        plan.ledger = ledger
        try phone.write("Library/Application Support/\(BackupInventory.dataFolderName)/plan.json", JSONEncoder().encode(plan))
    }

    private func sheetSharing() throws -> [String] {
        let data = try XCTUnwrap(phone.files["Library/Application Support/\(BackupInventory.dataFolderName)/plan.json"])
        let ledger = try XCTUnwrap(JSONDecoder().decode(PlanData.self, from: data).ledger)
        return ["\(ledger.shareAgenda)", "\(ledger.includeAmounts)", "\(ledger.shareSnapshot)", "\(ledger.snapshotNeedsClearing)",
                ledger.sheetName ?? ""]
    }

    func testWhatWasDeletedOrTypedByHandComesBackFromABackup() throws {
        var plan = PlanData()
        var finance = FinanceWorkspace()
        finance.roadmap = FinanceRoadmap(deletedEventIDs: ["sample-line"])
        finance.jobSwitch = JobSwitchWorkspace(
            leads: [JobLead(id: "a", company: "Sample", role: "Sample", link: "https://example.com/1", foundOn: nil,
                            ownFields: ["company"])],
            removedLinks: ["https://example.com/jobs/9"])
        plan.financeWorkspace = finance
        try phone.fill("a")
        try phone.write(planPath, JSONEncoder().encode(plan))
        let file = try phone.backUp(password: nil)
        phone.wipe()
        try phone.restore(file)
        let data = try XCTUnwrap(phone.files[planPath])
        XCTAssertEqual(try JSONDecoder().decode(PlanData.self, from: data).financeWorkspace, finance)
    }

    // MARK: where events and reminders go is this phone's choice

    private func writeConnections(_ connections: HubConnections?) throws {
        var plan = PlanData()
        plan.hubConnections = connections
        try phone.write(planPath, JSONEncoder().encode(plan))
    }

    private func savedConnections() throws -> HubConnections {
        try JSONDecoder().decode(PlanData.self, from: XCTUnwrap(phone.files[planPath])).hubConnections ?? HubConnections()
    }

    private var redirecting: HubConnections {
        var connections = HubConnections.forNewPlan
        connections.eventCalendarName = "Example team"
        connections.reminderListByName = true
        connections.eventCalendarID = "theirs"
        connections.calendarsLeftAlone = ["Example club"]
        return connections
    }

    private func backUpWith(_ connections: HubConnections?) throws -> URL {
        try phone.fill("a")
        try writeConnections(connections)
        let file = try phone.backUp(password: nil)
        phone.wipe()
        return file
    }

    private func notes(_ file: URL) throws -> [String] {
        try phone.engine.destinationNotes(phone.engine.open(file, password: nil))
    }

    func testAfterStartFreshAnOldBackupSaysWhereThingsWillGo() throws {
        let file = try backUpWith(nil)
        try writeConnections(.forNewPlan)
        XCTAssertEqual(try notes(file), ["New events go to the default calendar.", "Reminders go to the default list.",
                                         "Hub never writes to: Family."])
    }

    func testRestoringOverAPlanThatIsNotJSONKeepsWhatItLeftAloneAndSaysSo() throws {
        for (broken, left) in [(#"{"hubConnections":{"calendarsLeftAlone":["Example mine"],"#, ["Example club", "Example mine"]),
                               ("not a plan", ["Example club", "Family"])] {
            let file = try backUpWith(redirecting)
            try phone.write(planPath, Data(broken.utf8))
            let said = try notes(file)
            XCTAssertEqual(said.last, "Hub never writes to: \(left.joined(separator: ", ")).")
            try phone.restore(file)
            let restored = try savedConnections()
            XCTAssertEqual(restored.calendarRules.leftAlone, left)
            XCTAssertEqual(restored.eventCalendarID, "theirs", "the rest is the file's, as previewed")
            XCTAssertEqual(said, restored.destinationSentences)
            phone.wipe()
        }
    }

    func testAFreshPhoneTakesTheFilesNamesAndThePreviewSaysSo() throws {
        let file = try backUpWith(redirecting)
        XCTAssertEqual(try notes(file),
                       ["New events go to the calendar named Example team.",
                        "Health blocks go to the calendar chosen in Connections.",
                        "Reminders go to the list found by name.", "Hub never writes to: Example club."])
        try phone.restore(file)
        XCTAssertEqual(try savedConnections().calendarRules, redirecting.calendarRules)
        XCTAssertEqual(try savedConnections().eventCalendarID, "theirs")
    }

    func testAPhoneWithAPlanKeepsItsOwnThroughARestoreAndItsUndo() throws {
        let file = try backUpWith(redirecting)
        var mine = HubConnections.forNewPlan
        mine.chooseEventCalendar("mine")
        mine.reminderListID = "my-list"
        mine.leaveAlone("Example shared", true)
        try writeConnections(mine)
        let said = try notes(file)
        try phone.restore(file)
        var kept = try savedConnections()
        XCTAssertEqual(said, kept.destinationSentences, "what was previewed is what was written")
        XCTAssertEqual([kept.eventCalendarID, kept.reminderListID], ["mine", "my-list"])
        XCTAssertEqual(kept.eventCalendarName, "")
        XCTAssertEqual(kept.reminderListByName, false)
        XCTAssertEqual(kept.calendarRules.leftAlone, ["Example shared", "Example club"])
        kept.leaveAlone("Example later", true)
        try writeConnections(kept)
        try phone.engine.undoRestore()
        XCTAssertEqual(try savedConnections().calendarRules.leftAlone,
                       ["Example shared", "Example club", "Example later"], "what was added since stays left alone")
        XCTAssertEqual(try savedConnections().eventCalendarID, "mine")
    }

    func testAnOldPhoneRestoringANewFileKeepsItsOldNames() throws {
        let file = try backUpWith(redirecting)
        try writeConnections(nil)
        try phone.restore(file)
        let kept = try savedConnections()
        XCTAssertEqual(kept.calendarRules.eventCalendarName, "Calendar")
        XCTAssertTrue(kept.calendarRules.reminderListByName)
        XCTAssertEqual(kept.calendarRules.leftAlone, ["Family", "Example club"])
        XCTAssertEqual(kept.eventCalendarID, "")
    }

    func testANewPhoneRestoringAnOldFileStaysNewAndLeavesFamilyAloneToo() throws {
        let file = try backUpWith(nil)
        try writeConnections(.forNewPlan)
        try phone.restore(file)
        XCTAssertEqual(try savedConnections().calendarRules,
                       HubCalendarRules(leftAlone: ["Family"], eventCalendarName: "", reminderListByName: false))
    }

    // MARK: writing to Reminders and Calendar is this phone's choice

    private func writeSync(_ sync: AppleSync?) throws {
        var plan = PlanData()
        var connections = HubConnections(); connections.sync = sync
        plan.hubConnections = connections
        try phone.write(planPath, JSONEncoder().encode(plan))
    }

    private func savedSync() throws -> AppleSync? {
        try JSONDecoder().decode(PlanData.self, from: XCTUnwrap(phone.files[planPath])).hubConnections?.sync
    }

    private let theirs = AppleSync(agreed: true, items: ["reminder/todo/papers": LinkedState(link: "R", when: "2031-06-03")])

    func testARestoreCannotSwitchAutomaticWritingOn() throws {
        for mine in [AppleSync(automatic: false), AppleSync(agreed: true), nil] {
            try phone.fill("a")
            try writeSync(theirs)
            let url = try phone.backUp(password: nil)
            phone.wipe()
            try phone.fill("a")
            try writeSync(mine)
            try phone.restore(url)
            XCTAssertEqual(try savedSync(), mine, "this phone's switch and yes, and none of the file's agreed values")
            phone.wipe()
        }
        // A phone with no plan yet has said yes to nothing.
        try phone.fill("a")
        try writeSync(theirs)
        let url = try phone.backUp(password: nil)
        phone.wipe()
        try phone.restore(url)
        XCTAssertNil(try savedSync())
    }

    func testUndoingARestoreKeepsTheSwitchAsItIsNow() throws {
        try phone.fill("a")
        try writeSync(theirs)
        let url = try phone.backUp(password: nil)
        try writeSync(theirs)
        try phone.restore(url)
        // Turned off after the restore; the plan undo brings back gets no say.
        try writeSync(AppleSync(automatic: false))
        try phone.engine.undoRestore()
        XCTAssertEqual(try savedSync(), AppleSync(automatic: false))
    }

    /// The same address is restored without a question, so the switch cannot ride in with it.
    func testARestoreOntoTheSameSheetDoesNotSwitchTheFiguresOn() throws {
        try phone.fill("a")
        try writePlan(sharing: true)
        let url = try phone.backUp(password: "correct horse")
        phone.wipe()
        try phone.fill("a")
        try writePlan(sharing: false)
        try phone.restore(url, password: "correct horse")
        XCTAssertEqual(try sheetSharing(), ["false", "false", "false", "true", "Sheet of the file"])
    }

    func testARestoreKeepsTheSwitchesThisPhoneHasOn() throws {
        try phone.fill("a")
        try writePlan(sharing: false)
        let url = try phone.backUp(password: "correct horse")
        phone.wipe()
        try phone.fill("a")
        try writePlan(sharing: true)
        try phone.restore(url, password: "correct horse")
        XCTAssertEqual(try sheetSharing(), ["true", "true", "true", "false", "Sheet of this phone"])
    }

    /// Undo brings back an older plan, whose switches are older than what the owner has chosen since.
    func testUndoingARestoreKeepsTheSwitchesAsTheyAreNow() throws {
        for onNow in [true, false] {
            try phone.fill("a")
            try writePlan(sharing: false)
            let url = try phone.backUp(password: "correct horse")
            try writePlan(sharing: !onNow)
            try phone.restore(url, password: "correct horse")
            // The owner flips the switches after the restore and, turning them off, the clear goes through.
            var plan = try JSONDecoder().decode(PlanData.self, from: XCTUnwrap(phone.files[planPath]))
            plan.ledger?.shareAgenda = onNow; plan.ledger?.includeAmounts = onNow; plan.ledger?.shareSnapshot = onNow
            plan.ledger?.agendaNeedsClearing = false; plan.ledger?.snapshotNeedsClearing = false
            try phone.write(planPath, JSONEncoder().encode(plan))
            try phone.engine.undoRestore()
            // Off and already cleared stays so: the plan undo brings back gets no say.
            XCTAssertEqual(Array(try sheetSharing().prefix(4)), ["\(onNow)", "\(onNow)", "\(onNow)", "false"], "on now: \(onNow)")
            phone.wipe()
        }
    }

    /// The restore moved the phone to the file's sheet and undo moves it back: the old sheet's tab may
    /// still hold what was once sent, and nothing is switched on for it again.
    func testUndoingARestoreThatChangedTheSheetSwitchesEverythingOff() throws {
        try phone.fill("a")
        try writePlan(sharing: false)
        let url = try phone.backUp(password: "correct horse")
        phone.wipe()
        try phone.fill("b")
        try writePlan(sharing: true)
        try phone.restore(url, password: "correct horse", accepting: [.ledger])
        try phone.engine.undoRestore()
        XCTAssertEqual(Array(try sheetSharing().prefix(4)), ["false", "false", "false", "true"])
    }

    func testASheetThatStaysKeepsItsOwnSharingSwitches() throws {
        let ofThePhone = ["false", "false", "false", "true", "Sheet of this phone"]
        // The file's sheet brings no switch with it: they wait for the owner, and the tabs the file had
        // filled are emptied.
        let ofTheFile = ["false", "false", "false", "true", "Sheet of the file"]
        for fileHasSheet in [true, false] {
            try phone.fill("a")
            if !fileHasSheet {
                for account in ["url", "key"] { phone.secrets.values[[BackupInventory.ledgerService, account]] = nil }
            }
            try writePlan(sharing: true)
            let url = try phone.backUp(password: "correct horse")
            phone.wipe()
            try phone.fill("b")
            try writePlan(sharing: false)
            try phone.restore(url, password: "correct horse", accepting: [])
            XCTAssertEqual(try sheetSharing(), ofThePhone, "file has a sheet: \(fileHasSheet)")
            phone.wipe()
        }
        try phone.fill("a")
        try writePlan(sharing: true)
        let url = try phone.backUp(password: "correct horse")
        phone.wipe()
        try phone.fill("b")
        try writePlan(sharing: false)
        try phone.restore(url, password: "correct horse", accepting: [.ledger])
        XCTAssertEqual(try sheetSharing(), ofTheFile, "the file's sheet was accepted")
        phone.wipe()
        // A phone with no sheet and no plan: a refused one must not leave sharing on for whatever comes next.
        try phone.fill("a")
        try writePlan(sharing: true)
        let fresh = try phone.backUp(password: "correct horse")
        phone.wipe()
        try phone.restore(fresh, password: "correct horse", accepting: [])
        XCTAssertEqual(try sheetSharing(), ["false", "false", "false", "false", ""])
    }

    func testAConfirmationNamesTheTwoHosts() {
        func change(_ current: String?, _ incoming: String) -> BackupAddressChange {
            BackupAddressChange(connection: .bridge, current: current, incoming: incoming)
        }
        let plain = change("https://mine.example", "https://mine.example@other.example:8443/x")
        XCTAssertEqual(plain.currentName, "mine.example")
        XCTAssertEqual(plain.incomingName, "other.example:8443", "the host a request would reach")
        let lookAlike = change("https://mine.example", "https://m\u{0456}ne.example")
        XCTAssertTrue(lookAlike.incomingName.hasPrefix("xn--"), lookAlike.incomingName)
        let sameHost = change("https://script.google.com/macros/s/AAAA1111/exec", "https://script.google.com/macros/s/BBBB2222/exec")
        XCTAssertNotEqual(sameHost.currentName, sameHost.incomingName)
        XCTAssertTrue(sameHost.incomingName.contains("BBBB2222"), sameHost.incomingName)
        XCTAssertEqual(change(nil, "not an address").incomingName, "an address Hub cannot read")
        XCTAssertNil(change(nil, "https://mine.example").currentName)
        XCTAssertEqual(change(nil, "https://mine.example/").incomingName, "mine.example")
        // With nothing connected, the end of the address is all that tells one shared sheet from another.
        let first = change(nil, "https://script.google.com/macros/s/CCCC3333/exec")
        XCTAssertTrue(first.incomingName.contains("CCCC3333"), first.incomingName)
        XCTAssertEqual(change("https://mine.example", "http://mine.example").incomingName, "http://mine.example")
    }

    func testABackupHoldingAnAbsurdAmountIsRefusedAndNothingChanges() throws {
        let data = "Library/Application Support/\(BackupInventory.dataFolderName)"
        for (file, text) in [("plan.json", #"{"homeStatus":{"loan":{"account":{"interest":[{"amount":1e300}]}}}}"#),
                             ("cards.json", #"{"transactions":[{"amountINR":-1e13}]}"#),
                             // Too large for a Double: JSONDecoder refuses the file, JSONSerialization reads it as an
                             // infinity and then raises an exception Swift cannot catch when asked to write it back.
                             ("plan.json", #"{"ledger":{"shareAgenda":true},"homeStatus":{"loan":{"principal":-1e999}}}"#)] {
            try phone.fill("a")
            try phone.write("\(data)/\(file)", Data(text.utf8))
            let url = try phone.backUp(password: nil)
            phone.wipe()
            try phone.fill("b")
            let before = phone.state
            XCTAssertThrowsError(try phone.restore(url)) { XCTAssertEqual($0 as? BackupError, .unusableAmount) }
            assertSame(phone.state, before, file)
            phone.wipe()
        }
    }

    func testARuleSetAlreadySetAsideDoesNotStopARestore() throws {
        try phone.fill("a")
        try phone.write("Library/Application Support/\(BackupInventory.dataFolderName)/cards.json",
                        Data(#"{"quarantinedOverrides":[{"thresholdINR":1e300}]}"#.utf8))
        XCTAssertNoThrow(try phone.restore(phone.backUp(password: nil)))
    }

    func testAChangedByteAnywhereOrACutFileIsRefusedAndNothingChanges() throws {
        try phone.fill("a")
        for password in [nil, "correct horse"] {
            let url = try phone.backUp(password: password)
            let good = try Data(contentsOf: url)
            phone.wipe()
            try phone.fill("b")
            let before = phone.state
            var bad: [Data] = [Data(good.dropLast()), good + Data([0]), Data(good.prefix(good.count / 2))]
            for offset in [12, 40, good.count / 3, good.count / 2, good.count - 10] {
                var copy = good
                copy[offset] ^= 1
                bad.append(copy)
            }
            for (number, data) in bad.enumerated() {
                try data.write(to: url)
                XCTAssertThrowsError(try phone.restore(url, password: password), "case \(number)")
                assertSame(phone.state, before, "\(number)")
                XCTAssertNil(phone.engine.undoableRestore)
            }
        }
    }

    func testWrongOrMissingPasswordIsRefused() throws {
        try phone.fill("a")
        let url = try phone.backUp(password: "correct horse")
        let before = phone.state
        XCTAssertThrowsError(try phone.restore(url, password: "wrong horse")) { XCTAssertEqual($0 as? BackupError, .wrongPassword) }
        XCTAssertThrowsError(try phone.restore(url)) { XCTAssertEqual($0 as? BackupError, .needsPassword) }
        assertSame(phone.state, before)
    }

    func testNewerFormatAndOtherFilesAreRefusedPlainly() throws {
        let url = phone.root.appendingPathComponent("x.hubbackup")
        try FileManager.default.createDirectory(at: phone.root, withIntermediateDirectories: true)
        let header = Data(#"{"format":2,"somethingNew":true}"#.utf8)
        try (Data("HUBBACKUP\n".utf8) + Data([0, 0, 0, UInt8(header.count)]) + header).write(to: url)
        XCTAssertThrowsError(try BackupEngine.header(of: url)) { XCTAssertEqual($0 as? BackupError, .newerFormat) }
        try Data("{\"price\":1}".utf8).write(to: url)
        XCTAssertThrowsError(try BackupEngine.header(of: url)) { XCTAssertEqual($0 as? BackupError, .notABackup) }
    }

    func testAPathThatLeavesTheFoldersIsRefused() throws {
        try phone.fill("a")
        for path in ["ApplicationSupport/../../escape", "Elsewhere/x", "ApplicationSupport", "Documents//x"] {
            let url = phone.root.appendingPathComponent("evil.hubbackup")
            let writer = try BackupWriter(url: url, header: BackupHeader(createdAt: "", appVersion: "", appBuild: ""), password: nil)
            let manifest = BackupManifest(entries: [.init(path: path, size: 0, sha256: "")], counts: [], leftOut: [])
            let encoded = try JSONEncoder().encode(manifest)
            try writer.write(BackupFormat.bytes(UInt32(encoded.count)) + encoded)
            try writer.finish()
            XCTAssertThrowsError(try phone.engine.open(url, password: nil), path) { XCTAssertEqual($0 as? BackupError, .damaged) }
        }
    }

    /// Each point the app could be killed at: the next launch finds the phone as it was, or fully restored.
    func testAnInterruptedRestoreIsPutBack() throws {
        for point in ["moved-out", "moved-in", "replaced"] {
            phone.wipe()
            try phone.fill("a")
            let url = try phone.backUp(password: "correct horse")
            phone.wipe()
            try phone.fill("b")
            let before = phone.state
            var killed = phone.engine
            killed.interrupt = { if $0 == point { throw CancellationError() } }
            XCTAssertThrowsError(try killed.restore(killed.open(url, password: "correct horse")))
            try phone.engine.recoverIfInterrupted()
            assertSame(phone.state, before, point)
            XCTAssertNil(phone.engine.undoableRestore)
        }
    }

    func testAFailedRestoreLeavesThePhoneAndTheEarlierUndo() throws {
        try phone.fill("a")
        let url = try phone.backUp(password: nil)
        phone.wipe()
        try phone.fill("b")
        let original = phone.state
        try phone.restore(url)
        let restored = phone.state
        var failing = phone.engine
        failing.interrupt = { if $0 == "moved-in" { throw BackupError.damaged } }
        XCTAssertThrowsError(try failing.restore(failing.open(url, password: nil)))
        assertSame(phone.state, restored)
        XCTAssertNotNil(phone.engine.undoableRestore)
        try phone.engine.undoRestore()
        assertSame(phone.state, original)
    }

    /// The screen keeps the opened backup after a failure, and offers Restore again.
    func testTheSameOpenedBackupRestoresInFullAfterAFailure() throws {
        try phone.fill("a")
        let backedUp = phone.state
        let url = try phone.backUp(password: "correct horse")
        phone.wipe()
        try phone.fill("b")
        let opened = try phone.engine.open(url, password: "correct horse")
        let all = Set(BackupAddressChange.Connection.allCases)
        for point in ["moved-in", "replaced"] {
            var failing = phone.engine
            failing.interrupt = { if $0 == point { throw BackupError.damaged } }
            XCTAssertThrowsError(try failing.restore(opened, accepting: all))
        }
        try phone.engine.restore(opened, accepting: all)
        assertSame(phone.state, backedUp)
    }

    /// Once restored or cancelled, the unpacked files are gone: applying them would empty the phone.
    func testADiscardedBackupIsNotApplied() throws {
        try phone.fill("a")
        let opened = try phone.engine.open(phone.backUp(password: nil), password: nil)
        phone.engine.discard(opened)
        let before = phone.state
        XCTAssertThrowsError(try phone.engine.restore(opened)) { XCTAssertEqual($0 as? BackupError, .damaged) }
        assertSame(phone.state, before)
    }

    func testCountsAreOnesTheOwnerKnows() throws {
        try phone.fill("a")
        let url = try phone.backUp(password: nil)
        let counts = try phone.engine.open(url, password: nil).manifest.counts
        XCTAssertEqual(counts.first { $0.name == "Photos" }?.count, 1)
        XCTAssertEqual(counts.first { $0.name == "Videos" }?.count, 1)
        XCTAssertEqual(counts.first { $0.name == "PDFs" }?.count, 1)
    }

    /// An attached paper is often the only copy on the phone.
    func testAnAttachedPDFComesBack() throws {
        try phone.fill("a")
        let path = "Library/Application Support/\(BackupInventory.dataFolderName)/Documents/paper-a.pdf"
        let url = try phone.backUp(password: nil)
        phone.wipe()
        try phone.restore(url)
        XCTAssertEqual(phone.files[path], Data("pdf a".utf8))
    }

    func testTheInventoryNamesWhatItDoesNotKnow() {
        XCTAssertEqual(BackupInventory.classify(containerPath: "Library/Application Support/New/file"), .backedUp)
        XCTAssertEqual(BackupInventory.classify(containerPath: "Library/NewStore/file"), .unclassified)
        XCTAssertEqual(BackupInventory.classify(containerPath: "stray.json"), .unclassified)
        XCTAssertEqual(BackupInventory.classify(settingsKey: "hub.new.switch"), .unclassified)
        XCTAssertEqual(BackupInventory.classify(service: "hub.Hub.new.v1"), .unclassified)
        XCTAssertTrue(BackupInventory.isSecret(service: "hub.Hub.new.v1", account: "url"))
    }

    // MARK: build names

    /// A test run has no Info.plist of its own, so these are what a build with no settings gets.
    func testTheDefaultNamesAreNeutral() {
        XCTAssertEqual(BackupInventory.dataFolderName, "Hub")
        XCTAssertEqual(BackupInventory.servicePrefix, "hub")
        XCTAssertEqual(BackupInventory.bridgeService, "hub.Hub.bridge.v1")
        XCTAssertEqual(BackupInventory.ledgerService, "hub.Hub.ledger.v1")
        XCTAssertEqual(BackupInventory.statementService, "hub.Hub.statement-password.v1")
    }

    func testAServiceIsKnownByWhatItHoldsWhateverTheBuildsPrefix() {
        XCTAssertEqual(BackupInventory.classify(service: "org.example.Hub.bridge.v1"), .backedUp)
        XCTAssertEqual(BackupInventory.classify(service: "org.example.Hub.statement-password.v1"), .backedUp)
        for service in ["Hub.bridge.v1", ".Hub.bridge.v1", "org.example.bridge.v1", "org.example.Hub.bridge.v2"] {
            XCTAssertEqual(BackupInventory.classify(service: service), .unclassified, service)
        }
    }

    /// A file anyone can make must not be able to put any item or setting it likes on the phone.
    func testARestoreWritesOnlyWhatTheInventoryLists() throws {
        try phone.fill("a")
        for service in ["elsewhere.example.service", "hub.Hub.new.v1"] { phone.secrets.values[[service, "x"]] = "planted" }
        phone.settings.values["hub.new.switch"] = "planted"
        phone.settings.values["AppleLanguages"] = ["planted"]
        let url = try phone.backUp(password: "correct horse")
        phone.wipe()
        try phone.restore(url, password: "correct horse")
        XCTAssertNil(phone.secrets.values[["elsewhere.example.service", "x"]])
        XCTAssertNil(phone.secrets.values[["hub.Hub.new.v1", "x"]])
        XCTAssertNil(phone.settings.values["hub.new.switch"])
        XCTAssertNil(phone.settings.values["AppleLanguages"])
        XCTAssertEqual(phone.secrets.values[[BackupInventory.bridgeService, "token"]], "token a")

        // Nor does it take away what it does not know about.
        phone.secrets.values[["hub.Hub.new.v1", "x"]] = "mine"
        phone.settings.values["hub.new.switch"] = "mine"
        try phone.restore(url, password: "correct horse")
        XCTAssertEqual(phone.secrets.values[["hub.Hub.new.v1", "x"]], "mine")
        XCTAssertEqual(phone.settings.values["hub.new.switch"] as? String, "mine")
    }

    /// A build under other names (another prefix, another data folder) made the file.
    private func otherBuildBackup(address: String, password: String?) throws -> URL {
        try phone.write("Library/Application Support/OtherName/plan.json", Data("their plan".utf8))
        try phone.write("Library/Application Support/OtherName/Photos/one.jpg", Data("their photo".utf8))
        phone.secrets.values = [["org.example.Hub.bridge.v1", "url"]: address,
                                ["org.example.Hub.bridge.v1", "token"]: "their token",
                                ["org.example.Hub.statement-password.v1", "card-1"]: "their password"]
        let url = try phone.backUp(password: password)
        phone.wipe()
        return url
    }

    func testABackupMadeUnderOtherNamesRestoresUnderThisBuilds() throws {
        let url = try otherBuildBackup(address: "https://hub.example", password: "correct horse")
        try phone.fill("b")
        let before = phone.state
        try phone.restore(url, password: "correct horse")
        XCTAssertEqual(phone.files["Library/Application Support/Hub/plan.json"], Data("their plan".utf8))
        XCTAssertEqual(phone.files["Library/Application Support/Hub/Photos/one.jpg"], Data("their photo".utf8))
        XCTAssertFalse(phone.files.keys.contains { $0.hasPrefix("Library/Application Support/OtherName/") })
        XCTAssertEqual(phone.secrets.values.filter { BackupInventory.classify(service: $0.key[0]) == .backedUp },
                       [[BackupInventory.bridgeService, "url"]: "https://hub.example",
                        [BackupInventory.bridgeService, "token"]: "their token",
                        [BackupInventory.statementService, "card-1"]: "their password",
                        // The file has no shared sheet, so this phone's stays.
                        [BackupInventory.ledgerService, "url"]: "url b",
                        [BackupInventory.ledgerService, "key"]: "key b"])
        try phone.engine.undoRestore()
        assertSame(phone.state, before)
    }

    /// A build made from a profile keeps papers, videos and pictures inside the app. Its backup must carry
    /// them, or they are gone the day the person moves to the published build.
    func testABuildThatKeepsFilesInsideItRestoresWholeIntoABuildWithout() throws {
        let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../..").standardizedFileURL
        var plan = try PlanData.read(Data(contentsOf: repository.appendingPathComponent("Hub/Resources/DemoRichPlan.json"))).plan
        plan.appliedPatches = [AppliedPatch(id: "invented-group", result: .applied, date: "2027-01-02")]
        let bytes = try JSONEncoder().encode(plan)
        let named = ProfileExport.namedFiles(in: plan)
        XCTAssertTrue(named.contains { HouseWalkthrough.isValidFile($0) } && named.contains { $0.hasSuffix(".pdf") })

        var inside: [String: URL] = [:]
        func keep(_ name: String, _ text: String) throws {
            let url = phone.root.appendingPathComponent("App.bundle/" + name)
            try phone.write("App.bundle/" + name, Data(text.utf8))
            inside[name] = url
        }
        for name in named + [BundledFiles.sitePlan] { try keep(name, "inside \(name)") }
        try keep("PersonalResumeName.txt", "Meera Rao\n")
        try keep("PersonalResumeFacts.json", #"{"mayClaim":["Swift"]}"#)
        try keep("CardsPersonal.json", #"{"profiles":[{"id":"sample-a","productKey":"kiwi-neon"}]}"#)

        var library = ResumeLibrary()
        _ = library.keepAsMain(ResumeCopy(id: "a", createdAt: "", label: "First", fileName: ResumeFileName.standard,
                                          hasTex: false), openLeadIDs: [])
        _ = library.keepAsMain(ResumeCopy(id: "b", createdAt: "", label: "Second", fileName: "Own-name.pdf",
                                          hasTex: false), openLeadIDs: [])
        let theirs = "Library/Application Support/OtherName"
        let mine = "Library/Application Support/\(BackupInventory.dataFolderName)"

        for password in [nil, "correct horse"] {
            phone.wipe()
            try phone.write("\(theirs)/plan.json", bytes)
            try phone.write("\(theirs)/Resume/index.json", JSONEncoder().encode(library))
            try phone.write("\(theirs)/Resume/resume.pdf", Data("main".utf8))
            for id in ["a", "b"] { try phone.write("\(theirs)/Resume/versions/\(id).pdf", Data("copy \(id)".utf8)) }
            // The old build looks for its own folder; the one restored into is called something else.
            phone.engine.dataFolder = "OtherName"
            let url = try phone.backUp(password: password, bundled: { inside[$0] })
            phone.engine.dataFolder = BackupInventory.dataFolderName
            XCTAssertNil(phone.files["\(theirs)/Documents/\(named[0])"], "the phone's own folder is left as it was")
            phone.wipe()

            try phone.restore(url, password: password)
            let restored = try PlanData.read(try XCTUnwrap(phone.files["\(mine)/plan.json"])).plan
            XCTAssertEqual(phone.files["\(mine)/plan.json"], bytes, "no reference is rewritten")
            XCTAssertEqual(restored.appliedPatches?.map(\.id), ["invented-group"])
            for name in ProfileExport.namedFiles(in: restored) {
                let place = HouseWalkthrough.isValidFile(name) ? "Media" : "Documents"
                XCTAssertEqual(phone.files["\(mine)/\(place)/\(name)"], Data("inside \(name)".utf8), name)
            }
            XCTAssertEqual(phone.files["\(mine)/Media/PropertyPlan.jpg"], Data("inside PropertyPlan.jpg".utf8))
            XCTAssertEqual(phone.files["\(mine)/Resume/facts.json"], Data(#"{"mayClaim":["Swift"]}"#.utf8))
            XCTAssertEqual(phone.files["\(mine)/Resume/resume.pdf"], Data("main".utf8))
            XCTAssertEqual(phone.files["\(mine)/Resume/versions/a.pdf"], Data("copy a".utf8))
            let cards = try JSONDecoder().decode(CardsWorkspace.self, from: XCTUnwrap(phone.files["\(mine)/cards.json"]))
            XCTAssertEqual(cards.profiles.map(\.id), ["sample-a"])
            let kept = try JSONDecoder().decode(ResumeLibrary.self, from: XCTUnwrap(phone.files["\(mine)/Resume/index.json"]))
            XCTAssertEqual(kept.copies.map(\.fileName).sorted(), ["Meera Rao.pdf", "Own-name.pdf"])
            XCTAssertNil(phone.files["\(mine)/Resume/name.txt"], "it would rename the copy with a name of its own")
        }
    }

    func testAFileOnThePhoneOutranksTheOneInsideTheApp() throws {
        var plan = PlanData.blank(today: "2027-01-01")
        plan.homeStatus = try PlanData.read(Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../Hub/Resources/DemoRichPlan.json").standardizedFileURL)).plan.homeStatus
        let name = try XCTUnwrap(ProfileExport.namedFiles(in: plan).first { $0.hasSuffix(".pdf") })
        let data = "Library/Application Support/\(BackupInventory.dataFolderName)"
        try phone.write("\(data)/plan.json", JSONEncoder().encode(plan))
        try phone.write("\(data)/Documents/\(name)", Data("attached on the phone".utf8))
        try phone.write("App.bundle/\(name)", Data("inside the app".utf8))
        let url = try phone.backUp(password: nil, bundled: { $0 == name ? self.phone.root.appendingPathComponent("App.bundle/" + name) : nil })
        phone.wipe()
        try phone.restore(url)
        XCTAssertEqual(phone.files["\(data)/Documents/\(name)"], Data("attached on the phone".utf8))
    }

    /// Restored into a build of one's own, a copy of what that build holds would hide its next version.
    func testARestoredCopyOfAFileInsideTheAppIsDropped() throws {
        let data = "Library/Application Support/\(BackupInventory.dataFolderName)"
        try phone.write("\(data)/plan.json", Data("plan".utf8))
        try phone.write("\(data)/Documents/same.pdf", Data("inside".utf8))
        try phone.write("\(data)/Documents/changed.pdf", Data("mine".utf8))
        try phone.write("\(data)/Media/PropertyPlan.jpg", Data("inside".utf8))
        try phone.write("App.bundle/file", Data("inside".utf8))
        phone.engine.dropBundledCopies { _ in self.phone.root.appendingPathComponent("App.bundle/file") }
        XCTAssertEqual(phone.files.keys.filter { $0.hasPrefix(data) }.sorted(),
                       ["\(data)/Documents/changed.pdf", "\(data)/plan.json"])
    }

    func testAPlainFileFromAnotherBuildCannotSendTheSavedTokenElsewhere() throws {
        let url = try otherBuildBackup(address: "https://elsewhere.example", password: nil)
        try phone.fill("b")
        phone.secrets.values[[BackupInventory.bridgeService, "url"]] = "https://mine.example"
        try phone.restore(url)
        XCTAssertNil(phone.secrets.values[[BackupInventory.bridgeService, "token"]])
        XCTAssertEqual(phone.secrets.values[[BackupInventory.bridgeService, "url"]], "https://elsewhere.example")
    }

    /// The folder is renamed only when it can be told apart: this build's own folder, when present, wins.
    func testABackupWithThisBuildsFolderIsRestoredAsItIs() throws {
        try phone.fill("a")
        try phone.write("Library/Application Support/OtherName/plan.json", Data("old".utf8))
        let before = phone.state
        let url = try phone.backUp(password: "correct horse")
        phone.wipe()
        try phone.restore(url, password: "correct horse")
        assertSame(phone.state, before)
    }
}
