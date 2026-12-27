import Foundation
import Testing
@testable import HubCore

// The stored job search record: how it decodes, what validation refuses, the edits the store makes and that a
// data group can write it. Every company, name and figure here is invented.

private func lead(_ id: String = "lead-1", company: String = "Example Systems", role: String = "Platform Engineer",
                  link: String = "https://example.com/jobs/1", status: JobLeadStatus = .new) -> JobLead {
    JobLead(id: id, company: company, role: role, link: link, foundOn: "2026-12-01", status: status)
}

private func finance(_ jobSwitch: JobSwitchWorkspace?) -> FinanceWorkspace {
    var workspace = FinanceWorkspace()
    workspace.jobSwitch = jobSwitch
    return workspace
}

@Suite("Job switch: stored record")
struct JobSwitchModelTests {
    @Test("A plan saved without the key decodes and validates as before, and writes no key back")
    func absentKey() throws {
        var plan = PlanData()
        plan.financeWorkspace = FinanceWorkspace()
        let bytes = try JSONEncoder().encode(plan)
        // The quotes matter: the repayment inputs have their own jobSwitchDelayMonths.
        #expect(!String(decoding: bytes, as: UTF8.self).contains(#""jobSwitch""#))
        let decoded = try JSONDecoder().decode(PlanData.self, from: bytes)
        #expect(decoded.financeWorkspace?.jobSwitch == nil)
        try PlanValidation.validate(decoded)
    }

    @Test("A record survives a round trip unchanged")
    func roundTrip() throws {
        let record = JobSwitchWorkspace(
            profile: JobSearchProfile(roles: ["Platform Engineer"], skills: ["Swift"], minFixedAnnual: 3_000_000,
                                      targetFixedAnnual: 3_600_000, remotePreferred: true, officeCities: ["Pune"],
                                      officeExtraAnnual: 300_000, exclude: ["Example Staffing"], notes: "No night shifts."),
            current: JobCurrentPackage(fixedAnnual: 2_400_000, bonusAnnual: 200_000, monthlyInHand: 150_000,
                                       joinedOn: "2026-04-01", noticeDays: 60, paybackAmount: 100_000,
                                       paybackUntil: "2027-03-31", source: "Offer letter"),
            leads: [lead()], updatedOn: "2026-12-25")
        let decoded = try JSONDecoder().decode(JobSwitchWorkspace.self, from: JSONEncoder().encode(record))
        #expect(decoded == record)
        try record.validate()
    }

    @Test("A hand-written record may leave out lists and every unknown, which stay unknown")
    func sparse() throws {
        let decoded = try JSONDecoder().decode(JobSwitchWorkspace.self, from: Data("{}".utf8))
        #expect(decoded == JobSwitchWorkspace())
        #expect(decoded.current == nil && decoded.leads.isEmpty && decoded.profile.roles.isEmpty)
        let package = try JSONDecoder().decode(JobCurrentPackage.self, from: Data("{}".utf8))
        #expect(package.fixedAnnual == nil && package.monthlyInHand == nil && package.noticeDays == nil)
        let hand = #"{"id":"a","company":"Example Systems","role":"Engineer","link":"https://example.com/a","foundOn":"2026-12-01"}"#
        let read = try JSONDecoder().decode(JobLead.self, from: Data(hand.utf8))
        #expect(read.status == .new && read.workMode == .unknown && read.payText == nil)
    }

    @Test("Validation refuses bad dates, links that are not web addresses, repeated ids and negative amounts")
    func refusals() {
        func refused(_ record: JobSwitchWorkspace) -> Bool {
            (try? record.validate()) == nil && (try? HubValidation.validate(finance(record))) == nil
        }
        var bad = lead()
        bad.foundOn = "2026-02-30"
        #expect(refused(JobSwitchWorkspace(leads: [bad])))
        bad = lead()
        bad.nextDate = "soon"
        #expect(refused(JobSwitchWorkspace(leads: [bad])))
        for link in ["", "example.com/jobs", "ftp://example.com/a", "https://", "https://exa mple.com", "javascript:alert(1)"] {
            #expect(refused(JobSwitchWorkspace(leads: [lead(link: link)])), "\(link)")
        }
        #expect(refused(JobSwitchWorkspace(leads: [lead(), lead()])))
        #expect(refused(JobSwitchWorkspace(leads: [lead(" ")])))
        #expect(refused(JobSwitchWorkspace(leads: [lead(company: " ")])))
        #expect(refused(JobSwitchWorkspace(leads: [lead(role: "")])))
        #expect(refused(JobSwitchWorkspace(profile: JobSearchProfile(minFixedAnnual: -1))))
        #expect(refused(JobSwitchWorkspace(profile: JobSearchProfile(targetFixedAnnual: .infinity))))
        #expect(refused(JobSwitchWorkspace(profile: JobSearchProfile(officeExtraAnnual: -1))))
        #expect(refused(JobSwitchWorkspace(current: JobCurrentPackage(fixedAnnual: -1))))
        #expect(refused(JobSwitchWorkspace(current: JobCurrentPackage(bonusAnnual: -1))))
        #expect(refused(JobSwitchWorkspace(current: JobCurrentPackage(monthlyInHand: -1))))
        #expect(refused(JobSwitchWorkspace(current: JobCurrentPackage(paybackAmount: -1))))
        #expect(refused(JobSwitchWorkspace(current: JobCurrentPackage(noticeDays: -1))))
        #expect(refused(JobSwitchWorkspace(current: JobCurrentPackage(joinedOn: "1 April"))))
        #expect(refused(JobSwitchWorkspace(current: JobCurrentPackage(paybackUntil: "2027-13-01"))))
        #expect(refused(JobSwitchWorkspace(updatedOn: "today")))
        #expect((try? JobSwitchWorkspace(leads: [lead(link: "http://example.com/a")]).validate()) != nil)
    }

    @Test("A data group adds the whole record to a plan that has none, and later adds and replaces inside it")
    func patchGroup() throws {
        var plan = PlanData()
        plan.financeWorkspace = FinanceWorkspace()
        let whole = #"""
        {"profile": {"roles": ["Platform Engineer"], "remotePreferred": true, "targetFixedAnnual": 3600000},
         "current": {"fixedAnnual": 2400000, "paybackAmount": 100000, "paybackUntil": "2027-03-31"},
         "leads": [], "updatedOn": "2026-12-25"}
        """#
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(whole.utf8))
        let first = PlanPatchGroup(id: "job-1", summary: "Job search record",
                                   ops: [PlanPatchOp(op: "add", path: "/financeWorkspace/jobSwitch", value: value)])
        let added = PlanPatchEngine.apply(groups: [first], to: plan, today: "2026-12-25")
        #expect(added.decided.map(\.result) == [.applied])
        #expect(added.plan.financeWorkspace?.jobSwitch?.profile.targetFixedAnnual == 3_600_000)
        #expect(added.plan.financeWorkspace?.jobSwitch?.current?.paybackUntil == "2027-03-31")
        try PlanValidation.validate(added.plan)

        let newLead = JSONValue.object(["id": .string("lead-9"), "company": .string("Example Labs"), "role": .string("Engineer"),
                                        "link": .string("https://example.com/9"), "foundOn": .string("2026-12-25")])
        let second = PlanPatchGroup(id: "job-2", summary: "A lead and a new target", ops: [
            PlanPatchOp(op: "add", path: "/financeWorkspace/jobSwitch/leads/-", value: newLead),
            PlanPatchOp(op: "replace", path: "/financeWorkspace/jobSwitch/profile/targetFixedAnnual", value: .number(4_000_000)),
        ])
        let next = PlanPatchEngine.apply(groups: [second], to: added.plan, today: "2026-12-26")
        #expect(next.decided.map(\.result) == [.applied])
        #expect(next.plan.financeWorkspace?.jobSwitch?.leads.map(\.id) == ["lead-9"])
        #expect(next.plan.financeWorkspace?.jobSwitch?.profile.targetFixedAnnual == 4_000_000)

        // A group that would leave an invalid record is skipped whole.
        let bad = PlanPatchGroup(id: "job-3", summary: "Bad link", ops: [
            PlanPatchOp(op: "replace", path: "/financeWorkspace/jobSwitch/leads/0/link", value: .string("nowhere")),
        ])
        #expect(PlanPatchEngine.apply(groups: [bad], to: next.plan, today: "2026-12-27").decided.map(\.result) == [.skipped])
    }
}

@Suite("Job switch: edits")
struct JobSwitchEditTests {
    @Test("Setting up makes an empty record once and never replaces one")
    func setUp() {
        let made = FinanceWorkspace().settingUpJobSwitch(today: "2026-12-25")
        #expect(made.jobSwitch == JobSwitchWorkspace(updatedOn: "2026-12-25"))
        let kept = finance(JobSwitchWorkspace(leads: [lead()])).settingUpJobSwitch(today: "2026-12-26")
        #expect(kept.jobSwitch?.leads.count == 1 && kept.jobSwitch?.updatedOn == nil)
    }

    @Test("Saving the profile keeps the package and leads; saving the same one changes nothing")
    func profile() {
        let start = finance(JobSwitchWorkspace(current: JobCurrentPackage(fixedAnnual: 1), leads: [lead()], updatedOn: "2026-12-01"))
        let profile = JobSearchProfile(roles: ["Engineer"], remotePreferred: true)
        let next = start.savingJobProfile(profile, today: "2026-12-25")
        #expect(next.jobSwitch?.profile == profile && next.jobSwitch?.leads.count == 1)
        #expect(next.jobSwitch?.current?.fixedAnnual == 1 && next.jobSwitch?.updatedOn == "2026-12-25")
        #expect(next.savingJobProfile(profile, today: "2026-12-31") == next)
    }

    @Test("Leads are added once and edited by id")
    func leads() {
        var workspace = finance(JobSwitchWorkspace())
        let two = [lead(), lead("lead-2", company: "Example Labs", link: "https://example.com/jobs/2")]
        workspace = workspace.addingJobLeads(two, today: "2026-12-25")
        #expect(workspace.jobSwitch?.leads.map(\.id) == ["lead-1", "lead-2"])
        #expect(workspace.addingJobLeads(two, today: "2026-12-26") == workspace)
        workspace = workspace.updatingJobLead(id: "lead-2", status: .applied, note: "  Sent the form  ",
                                              nextDate: "2027-01-04", today: "2026-12-27")
        let edited = workspace.jobSwitch?.leads[1]
        #expect(edited?.status == .applied && edited?.note == "Sent the form" && edited?.nextDate == "2027-01-04")
        #expect(workspace.jobSwitch?.updatedOn == "2026-12-27")
        workspace = workspace.updatingJobLead(id: "lead-2", status: .applied, note: "", nextDate: "", today: "2026-12-28")
        #expect(workspace.jobSwitch?.leads[1].note == nil && workspace.jobSwitch?.leads[1].nextDate == nil)
        #expect(workspace.updatingJobLead(id: "gone", status: .offer, note: nil, nextDate: nil, today: "2026-12-29") == workspace)
    }
}

@Suite struct JobPackageEditTests {
    @Test func thePackageIsSavedAndAnEmptyOneLeavesTheRecordWithout() {
        var finance = FinanceWorkspace().settingUpJobSwitch(today: "2026-12-01")
        let package = JobCurrentPackage(fixedAnnual: 2_400_000, noticeDays: 60, source: "  ")
        finance = finance.savingJobPackage(package, today: "2026-12-26")
        #expect(finance.jobSwitch?.current == JobCurrentPackage(fixedAnnual: 2_400_000, noticeDays: 60))
        #expect(finance.jobSwitch?.updatedOn == "2026-12-26")
        #expect(finance.savingJobPackage(JobCurrentPackage(), today: "2026-12-27").jobSwitch?.current == nil)
    }
}
