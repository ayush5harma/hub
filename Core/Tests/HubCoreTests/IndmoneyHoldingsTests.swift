import Foundation
import Testing
@testable import HubCore

@Suite("INDmoney holdings")
struct IndmoneyHoldingsTests {
    private typealias Fixture = IndmoneyFixture

    private func result(text: String) throws -> JSONValue {
        let reply = StubIndmoneyTransport.toolReply(id: 1, text: text)
        guard case .object(let message) = try JSONDecoder().decode(JSONValue.self, from: Data(reply.utf8)),
              let result = message["result"] else { throw IndmoneyError.unreadableReply }
        return result
    }

    private func read(_ text: String, _ type: IndmoneyAssetType = .mf) throws -> IndmoneyClass {
        IndmoneyHoldings.read(type, result: try result(text: text))
    }

    @Test("Only the asked types are fetched, in the asked order")
    func types() {
        #expect(IndmoneyAssetType.allCases.map(\.rawValue) == ["MF", "IND_STOCK", "US_STOCK", "BOND", "EPF", "NPS", "FD"])
    }

    @Test("Rows and the summary's total are read, with unknown fields ignored")
    func rows() throws {
        let holdings = try read(#"{"asset_summary":{"total_value":350000,"invested":290000,"one_day_change":5},"data_note":null,"holdings":[{"name":"Example Flexi Cap Fund","units":1234.5678,"market_value":250000,"invested_amount":200000,"broker":"Example Broker","investment_code":"100001"},{"name":"Sample Index Fund","market_value":"1,00,000.00","invested_amount":0,"units":null}]}"#)
        #expect(holdings.readable)
        #expect(holdings.totalINR == 350_000)
        #expect(holdings.unreadRows == 0)
        #expect(holdings.rows == [
            IndmoneyRow(assetType: .mf, name: "Example Flexi Cap Fund", valueINR: 250_000, units: 1234.5678, investedINR: 200_000),
            // A linked broker's missing cost comes back as 0: unknown, not zero.
            IndmoneyRow(assetType: .mf, name: "Sample Index Fund", valueINR: 100_000, units: nil, investedINR: nil),
        ])
    }

    @Test("US rows are taken in rupees only; dollar fields are never read")
    func dollars() throws {
        let holdings = try read(#"{"asset_summary":{"total_value":83000,"total_value_usd":1000},"holdings":[{"name":"Example Corp Inc","market_value":83000,"current_value_usd":1000,"invested_value_usd":900,"units":2},{"name":"Dollar Only Inc","current_value_usd":50}]}"#, .usStock)
        #expect(holdings.totalINR == 83_000)
        #expect(holdings.rows.map(\.name) == ["Example Corp Inc"])
        #expect(holdings.rows.first?.investedINR == nil)
        #expect(holdings.unreadRows == 1)
    }

    @Test("Without a summary the total is the rows' sum, and unknown when a row is unread")
    func totals() throws {
        #expect(try read(Fixture.holdings([Fixture.row("A", value: 10), Fixture.row("B", value: 5)])).totalINR == 15)
        #expect(try read(Fixture.holdings([Fixture.row("A", value: 10), #"{"name":"B"}"#])).totalINR == nil)
        #expect(try read(Fixture.holdings([Fixture.row("A", value: 10)], total: "0")).totalINR == 10)
    }

    @Test("A closed position is left out; a held one with no price is counted as unread")
    func zeroValue() throws {
        let holdings = try read(Fixture.holdings([Fixture.row("Sold", value: 0, units: 0), Fixture.row("No price", value: 0, units: 3),
                                                  Fixture.row("A", value: 10)]))
        #expect(holdings.rows.map(\.name) == ["A"])
        #expect(holdings.unreadRows == 1)
    }

    @Test("The same name held twice is one row, so a later update cannot take only one of them")
    func merged() throws {
        let holdings = try read(Fixture.holdings([Fixture.row("A", value: 10, invested: 8, units: 1),
                                                  Fixture.row("A", value: 5, units: 2)]))
        #expect(holdings.rows == [IndmoneyRow(assetType: .mf, name: "A", valueINR: 15, units: 3, investedINR: nil)])
    }

    @Test("Account numbers and other identifiers are taken out of names", arguments: [
        ("Example Bank FD XXXX4321", "Example Bank FD"),
        ("Example Bank FD 004512345678", "Example Bank FD"),
        ("Example Bond ABCDE1234F", "Example Bond"),
        ("Card 1111 2222 3333 Fund", "Card Fund"),
        ("Sovereign Gold Bond 2023-24 Series IV", "Sovereign Gold Bond 2023-24 Series IV"),
        ("Example 8.5% NCD 2030", "Example 8.5% NCD 2030"),
        ("Two\\nLines  |  Fund", "Two Lines Fund"),
    ])
    func names(raw: String, expected: String) throws {
        let holdings = try read(#"{"holdings":[{"name":"\#(raw)","market_value":10}]}"#, .fd)
        #expect(holdings.rows.map(\.name) == [expected])
    }

    @Test("A provident fund row's name is the employer's, so it is not carried")
    func providentFund() throws {
        let holdings = try read(Fixture.holdings([Fixture.row("Example Employer Pvt Ltd", value: 10), Fixture.row("Sample Works", value: 4)]), .epf)
        #expect(holdings.rows.map(\.name) == ["EPF account 1", "EPF account 2"])
        #expect(try read(Fixture.holdings([Fixture.row("Example Employer Pvt Ltd", value: 10)]), .epf).rows.map(\.name) == ["EPF account"])
    }

    @Test("Field names are read defensively and wrappers are opened")
    func alternatives() throws {
        let wrapped = try read(#"{"result":{"data":{"holdings":[{"investment_name":"A","current_value":12,"quantity":2,"invested_value":9}]}}}"#)
        #expect(wrapped.rows == [IndmoneyRow(assetType: .mf, name: "A", valueINR: 12, units: 2, investedINR: 9)])
        let structured = IndmoneyHoldings.read(.mf, result: .object(["structuredContent": .object(["holdings": .array([
            .object(["scheme_name": .string("B"), "market_value": .number(3)])])])]))
        #expect(structured.rows.map(\.name) == ["B"])
    }

    @Test("Nothing held is not the same as unreadable", arguments: [
        (#"{"holdings":[]}"#, true), (#"{"holdings":null,"data_note":"none"}"#, false),
        (#"{"asset_summary":{"total_value":0},"holdings":null}"#, true), (#"{"asset_summary":{"total_value":500}}"#, true),
        (#"{"something":"else"}"#, false), ("Sorry, try later", false),
        (#"{"holdings":[{"title_we_do_not_know":"A","worth":1}]}"#, false),
        (#"{"asset_summary":{"total_value":900},"holdings":[{"worth":1}]}"#, false),
        (#"{"holdings":[{"name":"A","market_value":-4}]}"#, false),
        (#"{"holdings":[{"name":"A","market_value":"about 4"}]}"#, false),
    ])
    func readability(text: String, readable: Bool) throws {
        let holdings = try read(text)
        #expect(holdings.readable == readable, "\(text)")
        if !readable {
            #expect(holdings.totalINR == nil)
            #expect(holdings.rows.isEmpty)
        }
    }

    @Test("The digest is one line a row, largest first, with each type's total, in rupees")
    func digest() throws {
        let holdings = IndmoneyHoldings(classes: [
            try read(Fixture.mutualFunds),
            try read(Fixture.holdings([Fixture.row("Sample Industries", value: 300_000.4, units: 10)], total: "300000.4"), .indStock),
            try read("nonsense", .usStock),
            try read(#"{"holdings":[]}"#, .bond),
        ])
        #expect(holdings.rows.map(\.name) == ["Sample Industries", "Example Flexi Cap Fund", "Sample Index Fund"])
        #expect(holdings.digest(asOf: "2026-12-26") == """
        Holdings read from INDmoney on 26 Dec 2026. All amounts are in rupees.
        Total Mutual funds: ₹3,50,000
        Total Indian stocks: ₹3,00,000
        US stocks: could not be read, so nothing is known about them.
        Each holding, largest first:
        Indian stocks | Sample Industries | value ₹3,00,000 | units 10
        Mutual funds | Example Flexi Cap Fund | value ₹2,50,000 | invested ₹2,00,000 | units 1234.5678
        Mutual funds | Sample Index Fund | value ₹1,00,000 | invested ₹90,000 | units 500
        """)
    }

    @Test("A total with unread rows says so")
    func partialDigest() throws {
        let holdings = IndmoneyHoldings(classes: [try read(Fixture.holdings([Fixture.row("A", value: 10), #"{"name":"B"}"#], total: "25"))])
        #expect(holdings.digest(asOf: "2026-12-26").contains("Total Mutual funds: ₹25 (1 holding could not be read)"))
    }

    @Test("The digest stays within 8,000 characters and says how much it left out")
    func long() throws {
        let rows = (1...400).map { Fixture.row("Example Fund number \($0)", value: Double(1_000 + $0), units: 1) }
        let holdings = IndmoneyHoldings(classes: [try read(Fixture.holdings(rows))])
        let digest = holdings.digest(asOf: "2026-12-26")
        #expect(digest.utf16.count <= 8_000)
        #expect(digest.utf16.count > 7_500)
        let lines = digest.split(separator: "\n")
        let listed = lines.filter { $0.hasPrefix("Mutual funds | ") }.count
        #expect(lines.last?.hasPrefix("... \(400 - listed) more, worth ₹") == true)
        #expect(lines.contains { $0.contains("Example Fund number 400 |") })
        #expect(!digest.contains("Example Fund number 1 |"))
    }
}
