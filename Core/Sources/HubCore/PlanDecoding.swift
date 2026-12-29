import Foundation

// How a saved plan is read. Synthesized Codable ignores property defaults and refuses a word it does
// not know, so one missing key or one value from a newer build rejected the whole plan. The plan is
// therefore read as a JSON tree first: an older version is upgraded, missing keys are filled and
// unknown words replaced, and only then are the types decoded. One table here rather than a decoder
// on each type, so a model file does not change when the rule does.

public enum PlanReadError: LocalizedError, Equatable {
    case notAPlan
    case newer(version: Int)

    public var errorDescription: String? {
        switch self {
        case .notAPlan: "This file is not a Hub plan."
        case .newer(let version): "This plan was saved by a newer Hub (plan version \(version)). Update Hub to open it."
        }
    }
}

extension PlanData {
    public static let currentSchemaVersion = 2

    public struct Reading: Sendable {
        public let plan: PlanData
        /// The version the file was written in, when it was older than this build's.
        public let upgradedFrom: Int?
        /// Where an unknown word was replaced or a row left out. The caller keeps a copy of the file
        /// when this is not empty, because the next save no longer holds what was there.
        public let replaced: [String]
    }

    /// Every saved, imported or bundled plan is read through this.
    public static func read(_ bytes: Data) throws -> Reading {
        struct Head: Decodable {
            struct Money: Decodable { var roadmap: Road? }
            struct Road: Decodable { var openingBalance: JSONValue? }
            var schemaVersion: Int?
            var financeWorkspace: Money?
        }
        // A current plan with nothing missing decodes as it is; only a failure pays for the repair.
        if let head = try? JSONDecoder().decode(Head.self, from: bytes),
           head.schemaVersion == currentSchemaVersion, head.financeWorkspace?.roadmap?.openingBalance == nil,
           let plan = try? JSONDecoder().decode(PlanData.self, from: bytes) {
            return Reading(plan: plan, upgradedFrom: nil, replaced: [])
        }
        guard case .object(var root) = try JSONDecoder().decode(JSONValue.self, from: bytes),
              root["schemaVersion"] != nil || root["inputs"] != nil else { throw PlanReadError.notAPlan }
        let version: Int = if case .number(let number) = root["schemaVersion"] { Int(saturating: number) } else { 1 }
        guard version <= currentSchemaVersion else { throw PlanReadError.newer(version: version) }
        if version < 2 { upgradeFromOne(&root) }
        root["schemaVersion"] = .number(Double(currentSchemaVersion))
        var replaced: [String] = []
        upgradeToOneBalance(&root, replaced: &replaced)
        let filled = PlanShape.plan().filling(root, path: "", replaced: &replaced) ?? root
        let plan = try JSONDecoder().decode(PlanData.self, from: JSONEncoder().encode(JSONValue.object(filled)))
        return Reading(plan: plan, upgradedFrom: version < currentSchemaVersion ? version : nil, replaced: replaced)
    }

    /// The phone's own saved plan, as a launch reads it. A quote no cover holds, or a second choice for
    /// one cover, is refused where a plan comes in (`PlanValidation`); here it is repaired and noted in
    /// `replaced`, so the file is copied aside before the next save and one bad quote never locks the
    /// whole plan out (29 Dec 2026).
    public static func readSaved(_ bytes: Data) throws -> Reading {
        let reading = try read(bytes)
        var plan = reading.plan
        guard var insurance = plan.insurance else { return reading }
        let repaired = insurance.repairQuotes()
        guard !repaired.isEmpty else { return reading }
        plan.insurance = insurance.isEmpty ? nil : insurance
        return Reading(plan: plan, upgradedFrom: reading.upgradedFrom, replaced: reading.replaced + repaired)
    }

    /// Version 2 (Dec 2026): the first stage saves under a neutral word, and the two sentences an
    /// older build wrote as if they were facts are cleared.
    private static func upgradeFromOne(_ root: inout [String: JSONValue]) {
        if case .array(let tasks) = root["tasks"] {
            root["tasks"] = .array(tasks.map { task in
                guard case .object(var object) = task, object["stage"] == .string(PurchaseStage.firstMeetingWordBeforeVersion2) else { return task }
                object["stage"] = .string(PurchaseStage.meeting.rawValue)
                return .object(object)
            })
        }
        if root["propertyAddress"] == .string("Add a verified property address") { root["propertyAddress"] = .string("") }
        if case .object(var inputs) = root["inputs"],
           inputs["inputNotes"] == .string("Initial loan and rate are demonstration scenarios. Missing costs are not zero.") {
            inputs["inputNotes"] = .string("")
            root["inputs"] = .object(inputs)
        }
    }
}

extension PlanData {
    /// Cash in the bank is stored once (Dec 2026). A plan saved while the forecast kept its own starting
    /// balance, `financeWorkspace.roadmap.openingBalance`, is told apart by that key, which is no longer
    /// written; no new plan version, so an older build still opens what this one saves. The forecast's
    /// figure wins, with its own day, since it is the one that was shown as ahead.
    fileprivate static func upgradeToOneBalance(_ root: inout [String: JSONValue], replaced: inout [String]) {
        guard case .object(var money) = root["financeWorkspace"], case .object(var roadmap) = money["roadmap"],
              case .object(let opening) = roadmap["openingBalance"] else { return }
        roadmap["openingBalance"] = nil
        money["roadmap"] = .object(roadmap)
        if case .number(let amount) = opening["amount"] {
            let day = opening["asOf"] ?? .string("")
            let oldDay = money["asOf"] ?? .string("")
            if case .number(let cash) = money["bankCash"], cash != amount || oldDay != day {
                replaced.append("financeWorkspace.bankCash")
            }
            if case .number = money["cardDues"], oldDay != day { money["cardDuesAsOf"] = oldDay }
            money["bankCash"] = .number(amount)
            money["asOf"] = day
            if let source = opening["source"] { money["balanceSource"] = source }
        }
        root["financeWorkspace"] = .object(money)
    }
}

extension PurchaseStage {
    static let firstMeetingWordBeforeVersion2 = "18 October discussion"

    public init(from decoder: Decoder) throws {
        let word = try decoder.singleValueContainer().decode(String.self)
        if word == Self.firstMeetingWordBeforeVersion2 { self = .meeting }
        else if let stage = Self(rawValue: word) { self = stage }
        else { throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unknown stage")) }
    }

    /// What a screen calls the stage. The saved word is the raw value.
    public var title: String { self == .meeting ? "First discussion" : rawValue }
}

/// What one kind of object in the plan needs before it can be decoded. Numbers that are money or a
/// rate, identities and record owners are absent from `defaults` on purpose: filling them would
/// invent a fact, so a row without them is refused.
struct PlanShape {
    struct Word {
        var allowed: Set<String>
        /// Written when the key is absent; nil leaves it absent, for an optional field.
        var missing: String?
        /// Written over a word that is not allowed; nil leaves the whole row out.
        var unknown: String?
    }

    var defaults: [String: JSONValue] = [:]
    var words: [String: Word] = [:]
    var objects: [String: PlanShape] = [:]
    var lists: [String: PlanShape] = [:]
    var freshID = false
    var fix: (@Sendable (inout [String: JSONValue], String, inout [String]) -> Void)?

    /// The object with the gaps filled, or nil when it holds a word with nothing safe to replace it.
    func filling(_ object: [String: JSONValue], path: String, replaced: inout [String]) -> [String: JSONValue]? {
        var object = object
        func child(_ key: String) -> String { path.isEmpty ? key : "\(path).\(key)" }
        for (key, value) in defaults where object[key] == nil || object[key] == .null { object[key] = value }
        if freshID, object["id"] == nil { object["id"] = .string(UUID().uuidString) }
        for (key, word) in words {
            switch object[key] {
            case nil, .null:
                if let missing = word.missing { object[key] = .string(missing) }
            case .string(let text) where !word.allowed.contains(text):
                replaced.append(child(key))
                guard let unknown = word.unknown else { return nil }
                object[key] = .string(unknown)
            default: break
            }
        }
        for (key, shape) in objects {
            guard case .object(let inner) = object[key] else { continue }
            if let filled = shape.filling(inner, path: child(key), replaced: &replaced) { object[key] = .object(filled) }
            else { object[key] = nil }
        }
        for (key, shape) in lists {
            guard case .array(let rows) = object[key] else { continue }
            object[key] = .array(rows.compactMap { row in
                guard case .object(let inner) = row else { return row }
                return shape.filling(inner, path: child(key), replaced: &replaced).map(JSONValue.object)
            })
        }
        fix?(&object, path, &replaced)
        return object
    }
}

extension PlanShape {
    private static func text(_ keys: String...) -> [String: JSONValue] {
        Dictionary(uniqueKeysWithValues: keys.map { ($0, JSONValue.string("")) })
    }

    private static func flags(_ keys: String...) -> [String: JSONValue] {
        Dictionary(uniqueKeysWithValues: keys.map { ($0, JSONValue.bool(false)) })
    }

    private static func empty(_ keys: String...) -> [String: JSONValue] {
        Dictionary(uniqueKeysWithValues: keys.map { ($0, JSONValue.array([])) })
    }

    /// A type with an `init()` supplies its own defaults, so a new field with a default is covered
    /// without a line here.
    private static func template(_ value: some Encodable, without: String...) -> [String: JSONValue] {
        guard let data = try? JSONEncoder().encode(value),
              case .object(var object) = try? JSONDecoder().decode(JSONValue.self, from: data) else { return [:] }
        for key in without { object[key] = nil }
        return object
    }

    private static func word<Value: RawRepresentable & CaseIterable>(_ type: Value.Type, _ fallback: Value, missing: Value? = nil) -> Word
    where Value.RawValue == String {
        Word(allowed: Set(type.allCases.map(\.rawValue)), missing: (missing ?? fallback).rawValue, unknown: fallback.rawValue)
    }

    static func plan() -> PlanShape {
        let status = word(EvidenceStatus.self, .pending)
        let inputs = PlanShape(defaults: template(PurchaseInputs()))
        var stage = word(PurchaseStage.self, .aftercare)
        stage.allowed.insert(PurchaseStage.firstMeetingWordBeforeVersion2)
        let snag = PlanShape(defaults: template(SnagItem(), without: "id"), words: ["status": word(SnagStatus.self, .open)], freshID: true)
        let reference = PlanShape(defaults: text("title", "summary", "asOf", "source"), words: ["status": status])

        var root = PlanShape(defaults: template(PlanData()))
        root.objects = [
            "inputs": inputs, "decisionWorkspace": decision(inputs: inputs, status: status),
            "financeWorkspace": finance(), "ledger": ledger(), "healthWorkspace": health(),
            "propertyReview": review(), "homeStatus": home(status: status), "insurance": insurance(),
            "meetingPreparation": PlanShape(defaults: template(MeetingPreparation()), lists: [
                "referenceBrief": reference, "lenderRouteNotes": reference, "liquidityTokenGuidance": reference,
                "agreementAnnexureDraft": reference, "recommendedSnags": snag]),
        ]
        root.lists = [
            "banks": PlanShape(defaults: text("name", "product", "quotedOn", "servicing", "structure", "costs", "notes")
                .merging(empty("questions", "sourceURLs")) { first, _ in first }, words: ["status": status]),
            "evidence": PlanShape(defaults: text("title", "summary", "asOf", "source")
                .merging(flags("important")) { first, _ in first }, words: ["status": status]),
            "holdings": PlanShape(defaults: text("name", "asOf", "source", "note"), words: ["status": status]),
            "lots": PlanShape(defaults: text("instrument", "folio", "acquiredOn")
                .merging(["exitLoadPercent": .number(0), "exitLoadDays": .number(0)]) { first, _ in first },
                words: ["taxClass": word(TaxClass.self, .unverified)]),
            "tasks": task(stage: stage),
            "snags": snag,
            "furniture": PlanShape(defaults: text("name")
                .merging(flags("confirmed")) { first, _ in first }
                .merging(["disposition": .string("To confirm"), "condition": .string("Inspect")]) { first, _ in first }),
            "payments": PlanShape(defaults: template(PaymentMilestone(), without: "id", "grossAmount"), freshID: true),
            "pendingPatches": PlanShape(defaults: text("summary").merging(empty("ops")) { first, _ in first }),
            "appliedPatches": PlanShape(defaults: text("date").merging(["result": .string("skipped")]) { first, _ in first }),
        ]
        return root
    }

    private static func insurance() -> PlanShape {
        // An unknown status reads as still to buy, which never claims anyone is covered.
        let cover = PlanShape(words: ["kind": word(CoverKind.self, .other), "status": word(CoverStatus.self, .toBuy),
                                      "assignmentStatus": word(AssignmentStatus.self, .none)], freshID: true)
        let answer = word(PolicyAnswer.self, .unknown)
        let quote = PlanShape(words: ["restoration": answer, "disabilityWaiver": answer, "criticalIllnessRider": answer],
                              freshID: true)
        return PlanShape(lists: ["covers": cover, "quotes": quote])
    }

    private static func task(stage: Word) -> PlanShape {
        let land = PlanShape(defaults: empty("surveys", "lookFor"))
        let check = PlanShape(defaults: text("kind", "reference"),
                              objects: ["landRecord": land, "lastResult": PlanShape(defaults: text("checkedAt", "status"))])
        return PlanShape(defaults: text("title", "detail", "dueDate", "notes")
            .merging(["required": .bool(true), "complete": .bool(false)]) { first, _ in first },
            words: ["stage": stage], objects: ["link": PlanShape(defaults: text("title")), "liveCheck": check])
    }

    private static func decision(inputs: PlanShape, status: Word) -> PlanShape {
        var protection = PlanShape(defaults: text("evidence").merging(flags("confirmed")) { first, _ in first })
        // No other protection would be true of the row, so an unknown one is left out.
        protection.words = ["kind": Word(allowed: Set(ProtectionKind.allCases.map(\.rawValue)), missing: nil, unknown: nil)]
        var funding = PlanShape(defaults: text("title", "availableOn", "note").merging(["purchaseUsable": .bool(true)]) { first, _ in first })
        // Unknown money is conditional, which is never counted as spendable.
        funding.words = ["availability": word(FundingAvailability.self, .conditional, missing: .expected), "status": status]
        return PlanShape(defaults: text("meetingOutcome", "nextAction")
            .merging(empty("tokenOptions", "protections", "scenarios", "bankTerms")) { first, _ in first },
            lists: [
                "tokenOptions": PlanShape(defaults: text("title", "refundTerms"), words: ["status": status]),
                "protections": protection,
                "scenarios": PlanShape(defaults: text("title", "notes", "asOf")
                    .merging(["funding": .array([]), "inputs": .object(inputs.defaults)]) { first, _ in first },
                    objects: ["inputs": inputs], lists: ["funding": funding]),
                "bankTerms": PlanShape(defaults: text("bankID", "quotedOn", "conditions"), words: ["quoteStatus": status]),
            ])
    }

    private static func finance() -> PlanShape {
        let balance = PlanShape(defaults: text("date"))
        let statement = PlanShape(defaults: text("importedOn", "periodFrom", "periodTo")
            .merging(empty("balances", "interestCredits")) { first, _ in first },
            lists: ["balances": balance, "interestCredits": balance])
        let held = PlanShape(defaults: text("person", "accountLabel", "heldFrom"), objects: ["statement": statement], lists: [
            "rateTables": PlanShape(defaults: text("effectiveFrom").merging(empty("slabs")) { first, _ in first }),
            "payments": balance])
        var leads = PlanShape(defaults: text("company", "role", "link"), words: [
            "workMode": word(JobWorkMode.self, .unknown), "status": word(JobLeadStatus.self, .new)])
        // A fit rating is whole or absent: a score, a basis Hub knows, a day and a résumé stamp. One that
        // lacks any of them is dropped, never filled in, because a made-up score would read as a real one.
        leads.fix = { lead, path, replaced in
            guard let fit = lead["fit"] else { return }
            let bases: Set<String> = ["listing", "pasted", "title"]
            if case .object(let rating) = fit, case .number = rating["score"], case .string(let basis) = rating["basis"],
               bases.contains(basis), case .string = rating["ratedOn"], case .string = rating["resumeStamp"] { return }
            lead["fit"] = nil
            replaced.append("\(path).fit")
        }
        let jobs = PlanShape(objects: ["lastSearch": PlanShape(defaults: text("at").merging(["added": .number(0)]) { first, _ in first })],
                             lists: ["leads": leads])
        let roadmap = PlanShape(lists: [
            "assumptions": PlanShape(defaults: text("text").merging(["status": .string("toConfirm")]) { first, _ in first }),
            "events": PlanShape(defaults: text("date", "title"))])
        return PlanShape(defaults: template(FinanceWorkspace()),
                         objects: ["repayment": PlanShape(defaults: template(RepaymentInputs())),
                                   "roadmap": roadmap, "taxYear": tax(), "jobSwitch": jobs],
                         lists: ["cards": PlanShape(defaults: text("name", "note")),
                                 "referenceSections": PlanShape(defaults: text("title", "body")),
                                 "heldMoney": held,
                                 "accounts": PlanShape(defaults: text("bank", "asOf").merging(flags("fromStatement")) { first, _ in first })])
    }

    private static func tax() -> PlanShape {
        let documents = ["payrollStatement", "payslip", "annualInformationStatement", "bankStatement", "brokerGains",
                         "consolidatedTaxReport"]
        // A source this build cannot name reads as typed by hand, which a later import never overwrites.
        let source = PlanShape(defaults: text("importedOn"), words: [
            "kind": Word(allowed: Set(documents.map { "document:" + $0 } + ["manual"]), missing: "manual", unknown: "manual")])
        let dated = PlanShape(defaults: text("date"))
        let shape = PlanShape(objects: ["salary": PlanShape(defaults: text("asOfMonth"), objects: ["source": source])], lists: [
            "payslips": PlanShape(defaults: text("month"), objects: ["source": source]),
            "lines": PlanShape(defaults: text("kind", "label").merging(empty("entries")) { first, _ in first },
                               objects: ["source": source], lists: ["entries": dated]),
            // A payment of an unknown kind is not claimed as tax already paid.
            "payments": PlanShape(defaults: text("date"), words: ["kind": Word(
                allowed: ["advanceTax", "selfAssessment", "taxDeductedElsewhere", "foreignTax"], missing: nil, unknown: nil)],
                objects: ["source": source]),
            "documents": PlanShape(defaults: text("title", "importedOn"),
                                   words: ["kind": Word(allowed: Set(documents), missing: nil, unknown: nil)]),
            "debitNotes": PlanShape(defaults: text("date").merging(flags("byOwner")) { first, _ in first }, words: [
                "answer": word(ImportAnswer.self, .somethingElse)]),
        ])
        var record = shape
        record.defaults = empty("payslips", "lines", "payments", "documents", "debitNotes")
        // The old regime draws a warning, so an unknown one is never read as the rules these figures use.
        record.words = ["regime": Word(allowed: ["new", "old"], missing: "new", unknown: "old")]
        return record
    }

    private static func home(status: Word) -> PlanShape {
        let account = PlanShape(defaults: text("asOf").merging(empty("interest")) { first, _ in first }, lists: [
            "interest": PlanShape(defaults: text("appliedOn")), "payments": PlanShape(defaults: text("paidOn"))])
        var draw = PlanShape(defaults: text("plannedDate"))
        draw.words = ["status": word(HomeDrawStatus.self, .unconfirmed, missing: .planned)]
        let loan = PlanShape(defaults: text("lender", "scheme", "sanctionedOn", "rateBasis", "firstEMIDate")
            .merging(empty("draws", "drawRequirements")) { first, _ in first },
            objects: ["account": account, "rateLink": PlanShape(defaults: text("benchmark").merging(empty("sources")) { first, _ in first })],
            lists: ["draws": draw, "rateChanges": PlanShape(defaults: text("effectiveFrom"))])
        let construction = PlanShape(defaults: text("builder", "agreementDate", "durationNote")
            .merging(flags("signedByAllParties")) { first, _ in first }
            .merging(empty("stages", "paymentIDs")) { first, _ in first },
            lists: ["stages": PlanShape(defaults: text("title", "condition"),
                                        words: ["status": word(ConstructionStageStatus.self, .notStarted)])])
        return PlanShape(defaults: text("asOf", "headline").merging(empty("phases", "ownership", "documents", "questions")) { first, _ in first },
                         objects: ["loan": loan, "construction": construction],
                         lists: [
                             "phases": PlanShape(defaults: text("title", "summary"), words: ["status": word(HomePhaseStatus.self, .upcoming)]),
                             "ownership": PlanShape(defaults: text("label", "value", "source"), words: ["status": status]),
                             "documents": PlanShape(defaults: text("title", "location"), words: [
                                 "kind": word(HomeDocumentKind.self, .other), "status": status]),
                             "questions": PlanShape(defaults: text("title", "detail").merging(flags("resolved")) { first, _ in first }),
                         ])
    }

    private static func health() -> PlanShape {
        let milestone = PlanShape(defaults: text("title", "time", "detail")
            .merging(flags("completed", "requiresClinicalConfirmation")) { first, _ in first })
        let habit = PlanShape(defaults: text("title", "time", "detail")
            .merging(["category": .string("Routine"), "weekdays": .array([]), "enabled": .bool(true),
                      "requiresClinicalConfirmation": .bool(false)]) { first, _ in first })
        return PlanShape(defaults: text("startDate", "sourceTitle", "sourceDate", "sourceNotes")
            .merging(empty("habits", "milestones", "logs", "referenceSections", "archivedCycles")) { first, _ in first }
            .merging(["durationDays": .number(100)]) { first, _ in first },
            lists: [
                "habits": habit, "milestones": milestone,
                "logs": PlanShape(defaults: text("date", "cycleStartDate", "note").merging(empty("completedHabitIDs")) { first, _ in first }),
                "referenceSections": PlanShape(defaults: text("title", "body")),
                "archivedCycles": PlanShape(defaults: text("startDate").merging(empty("milestones")) { first, _ in first },
                                            lists: ["milestones": milestone]),
            ])
    }

    private static func review() -> PlanShape {
        PlanShape(defaults: template(PropertyReviewData()),
                  objects: ["valuationInputs": PlanShape(defaults: template(PropertyValuationInputs()))],
                  lists: [
                      "reportSections": PlanShape(defaults: text("title", "body")
                          .merging(["status": .string("To verify"), "sourceURLs": .array([])]) { first, _ in first }),
                      "comparables": PlanShape(defaults: text("title", "areaBasis", "sourceURL", "checkedAt", "caveats")),
                  ])
    }

    private static func ledger() -> PlanShape {
        var shape = PlanShape(lists: [
            "inbox": PlanShape(defaults: text("kind", "title")),
            "notices": PlanShape(defaults: text("reason").merging(["row": .number(0)]) { first, _ in first },
                                 words: ["tab": Word(allowed: ["Leads", "Inbox"], missing: nil, unknown: nil)]),
        ])
        // Two maps keyed by the owner's own ids, holding words.
        shape.fix = { object, path, replaced in
            if case .object(let changes) = object["changes"] {
                object["changes"] = .object(changes.mapValues { fields in
                    guard case .array(let words) = fields else { return fields }
                    let known = words.filter { word in
                        guard case .string(let text) = word else { return false }
                        return LedgerLeadField(rawValue: text) != nil
                    }
                    if known.count != words.count { replaced.append("\(path).changes") }
                    return .array(known)
                })
            }
            if case .object(let decisions) = object["decisions"] {
                let known = decisions.filter { $0.value == .string("taken") || $0.value == .string("declined") }
                if known.count != decisions.count { replaced.append("\(path).decisions") }
                object["decisions"] = .object(known)
            }
        }
        return shape
    }
}
