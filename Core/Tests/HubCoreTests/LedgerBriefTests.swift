import Testing
import Foundation
@testable import HubCore

@Suite struct LedgerBriefTests {
    static let sheet = LedgerSheet(name: "Hub ledger", url: "https://docs.google.com/spreadsheets/d/EXAMPLE/edit")
    static let profile = JobSearchProfile(roles: ["Staff engineer"], minFixedAnnual: 3_000_000)

    @Test func withALedgerTheBriefSendsTheRolesToTheSheet() {
        let text = JobSearchBrief.ledgerText(profile: Self.profile, current: JobCurrentPackage(fixedAnnual: 2_400_000, noticeDays: 60),
                                             today: "2026-12-26", sheet: Self.sheet)
        for part in ["Roles to look for: Staff engineer.", "My notice period is 60 days.",
                     "\"Hub ledger\" (https://docs.google.com/spreadsheets/d/EXAMPLE/edit)", "Read me tab",
                     "one row per role to the Leads tab", "Status new", "yyyy-MM-dd", "The link identifies the row",
                     "not already listed", "the link to that email thread", "Never delete rows",
                     "Do not apply to anything, do not reply to anyone and do not send anything."] {
            #expect(text.contains(part), "\(part)")
        }
        #expect(!text.contains("LEAD |") && !text.contains("24,00,000") && !text.contains("24 lakh"))
        let recurring = JobSearchBrief.ledgerRecurringText(profile: Self.profile, current: nil, today: "2026-12-26", sheet: Self.sheet)
        #expect(recurring.contains("Repeat this every weekday morning"))
    }

    @Test func theDailyCheckReadsTheAgendaAndOnlyAddsToTheInbox() {
        let once = DailyCheckBrief.text(today: "2026-12-26", sheet: Self.sheet, everyMorning: false)
        for part in ["read its Read me tab", "Agenda tab", "next three days", "bills, due dates, renewals, deliveries and recruiter messages",
                     "last two days", "Inbox tab", "Kind task, bill, date or note", "Status new", "Added by your name",
                     "yyyy-MM-dd", "Do not pay, reply, send or change anything else.", Self.sheet.url!] {
            #expect(once.contains(part), "\(part)")
        }
        let daily = DailyCheckBrief.text(today: "2026-12-26", sheet: Self.sheet, everyMorning: true)
        #expect(daily.contains("every morning") && !daily.contains("26 Dec"))
        #expect(!once.contains("every morning"))
    }

    @Test func withoutASheetAddressItIsFoundByName() {
        let text = DailyCheckBrief.text(today: "2026-12-26", sheet: nil, everyMorning: false)
        #expect(text.contains("the Google Sheet named \"Hub ledger\" in my Drive"))
    }
}
