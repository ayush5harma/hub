import Foundation
import Testing
@testable import HubCore

// The brief the owner copies to the outside assistant. Every company and figure here is invented.

private let full = JobSearchProfile(
    roles: ["Platform Engineer", "Backend Engineer"], skills: ["Swift", "Kubernetes"], minFixedAnnual: 3_250_000,
    targetFixedAnnual: 4_000_000, remotePreferred: true, officeCities: ["Pune", "Indore"], officeExtraAnnual: 300_000,
    exclude: ["Example Staffing", "crypto exchanges"], notes: "No night shifts.")

private let format = "LEAD | company | role | pay | remote or hybrid or office | location | link | where found | one-line note"

@Suite("Job switch: the brief")
struct JobSearchBriefTests {
    @Test("A full profile states the roles, skills, pay in lakh of fixed cash, places, exclusions and the answer format")
    func fullBrief() {
        let text = JobSearchBrief.text(profile: full, current: JobCurrentPackage(noticeDays: 60), today: "2026-12-25")
        for expected in ["25 Dec 2026", "Platform Engineer, Backend Engineer", "Swift, Kubernetes",
                         "at least ₹32.5 lakh a year of fixed cash", "aiming for ₹40 lakh a year of fixed cash",
                         "I prefer remote", "Pune, Indore", "₹3 lakh a year more", "Example Staffing, crypto exchanges",
                         "No night shifts.", "60 days", "company career pages", "job boards", "my own email",
                         "recruiter", "Do not apply", "do not reply to anyone", "do not send anything", "at most 15"] {
            #expect(text.localizedCaseInsensitiveContains(expected), "\(expected)")
        }
        #expect(text.components(separatedBy: "\n").contains(format))
        #expect(text.hasSuffix(format), "The answer format comes last")
    }

    @Test("Nothing that is not set is mentioned, and no blank is printed")
    func empty() {
        let text = JobSearchBrief.text(profile: JobSearchProfile(), current: nil, today: "2026-12-25")
        for absent in ["Roles", "Skills", "lakh", "₹", "prefer remote", "cities", "Leave out", "notice", "Also", "nil", "Optional"] {
            #expect(!text.contains(absent), "\(absent)")
        }
        #expect(!text.contains(": .") && !text.contains("\n\n\n"))
        #expect(text.contains("Do not apply") && text.contains(format))
    }

    @Test("What the owner earns now is never in the brief")
    func keepsPayPrivate() {
        let current = JobCurrentPackage(fixedAnnual: 2_345_000, bonusAnnual: 345_000, monthlyInHand: 156_789,
                                        joinedOn: "2026-04-01", paybackAmount: 123_456, paybackUntil: "2027-03-31",
                                        source: "Offer letter")
        let text = JobSearchBrief.text(profile: full, current: current, today: "2026-12-25")
        for absent in ["23.45", "3.45", "1,56,789", "1.56", "1,23,456", "1.23", "Offer letter", "2027", "Apr 2026"] {
            #expect(!text.contains(absent), "\(absent)")
        }
    }

    @Test("One floor or target alone reads as a sentence of its own")
    func oneFigure() {
        let floor = JobSearchBrief.text(profile: JobSearchProfile(minFixedAnnual: 3_000_000), current: nil, today: "2026-12-25")
        #expect(floor.contains("at least ₹30 lakh") && !floor.contains("aiming"))
        let target = JobSearchBrief.text(profile: JobSearchProfile(targetFixedAnnual: 3_600_000), current: nil, today: "2026-12-25")
        #expect(target.contains("aiming for ₹36 lakh") && !target.contains("at least ₹"))
    }

    @Test("The recurring brief is the same one with the weekday instruction before the format")
    func recurring() {
        let once = JobSearchBrief.text(profile: full, current: nil, today: "2026-12-25")
        let every = JobSearchBrief.recurringText(profile: full, current: nil, today: "2026-12-25")
        #expect(every.contains("Repeat this every weekday morning and only list roles not listed before."))
        #expect(every.hasSuffix(format))
        #expect(every.replacingOccurrences(of: "Repeat this every weekday morning and only list roles not listed before.\n\n", with: "") == once)
    }
}
