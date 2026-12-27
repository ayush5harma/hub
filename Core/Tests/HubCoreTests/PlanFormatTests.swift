import Foundation
import Testing
@testable import HubCore

/// The app's side of scripts/hub_profile.py check: the template loads with nothing replaced, and each mistake
/// the check refuses is one the app refuses or reads as something else.
@Suite("Plan format")
struct PlanFormatTests {
    private struct BadValues: Decodable {
        struct Case: Decodable {
            var name: String
            var ops: [PlanPatchOp]
        }
        var cases: [Case]
    }

    private func template() throws -> Data {
        try Data(contentsOf: templateProfile.appendingPathComponent("plan/PersonalPlan.json"))
    }

    @Test("the template plan loads with nothing replaced or left out, and passes the app's checks")
    func templateLoads() throws {
        let reading = try PlanData.read(try template())
        #expect(reading.replaced == [])
        #expect(reading.upgradedFrom == nil)
        try PlanValidation.validate(reading.plan)
    }

    private struct RequiredKeys: Decodable {
        var plan: JSONValue
        /// One pointer for every key of every type, and those of them the strict decoder cannot do without.
        var keys: [String]
        var required: [String]
    }

    @Test("the template plan decodes strictly, with no key left for the reader to fill in")
    func templateDecodesStrictly() throws {
        try PlanValidation.validate(try JSONDecoder().decode(PlanData.self, from: try template()))
    }

    @Test("the keys the profile check and the plan format call required are the ones the decoder requires")
    func requiredKeys() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../scripts/tests/plan_required.json").standardizedFileURL
        let fixture = try JSONDecoder().decode(RequiredKeys.self, from: Data(contentsOf: file))
        _ = try JSONDecoder().decode(PlanData.self, from: JSONEncoder().encode(fixture.plan))
        var found: [String] = []
        for key in fixture.keys {
            var tree = fixture.plan
            try apply(PlanPatchOp(op: "remove", path: key, value: nil), to: &tree)
            if (try? JSONDecoder().decode(PlanData.self, from: JSONEncoder().encode(tree))) == nil { found.append(key) }
        }
        #expect(Set(found).subtracting(fixture.required).sorted() == [], "required by the decoder, not in the fixture")
        #expect(Set(fixture.required).subtracting(found).sorted() == [], "in the fixture, not required by the decoder")
    }

    @Test("every key the template writes survives the app reading and saving the plan")
    func templateKeepsItsKeys() throws {
        let written = try JSONDecoder().decode(JSONValue.self, from: try template())
        let saved = try JSONDecoder().decode(JSONValue.self,
                                             from: JSONEncoder().encode(PlanData.read(try template()).plan))
        #expect(missing(written, from: saved, at: "") == [])
    }

    @Test("each bad value the profile check refuses is refused or altered by the app")
    func badValues() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../scripts/tests/plan_bad_values.json").standardizedFileURL
        let cases = try JSONDecoder().decode(BadValues.self, from: Data(contentsOf: file)).cases
        #expect(cases.count == 9)
        for bad in cases {
            var tree = try JSONDecoder().decode(JSONValue.self, from: try template())
            for op in bad.ops { try apply(op, to: &tree) }
            let data = try JSONEncoder().encode(tree)
            guard let reading = try? PlanData.read(data), (try? PlanValidation.validate(reading.plan)) != nil
            else { continue }
            let saved = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(reading.plan))
            // Some words are swapped without a note, such as an unknown direction: compare what was written.
            let swapped = bad.ops.contains { $0.op != "remove" && value(at: $0.path, in: saved) != $0.value }
            #expect(!reading.replaced.isEmpty || !missing(tree, from: saved, at: "").isEmpty || swapped,
                    "\(bad.name): the app loads it as written, so the check should not refuse it")
        }
    }

    private func apply(_ op: PlanPatchOp, to tree: inout JSONValue) throws {
        func walk(_ value: inout JSONValue, _ path: ArraySlice<String>) throws {
            guard let token = path.first else { return }
            switch value {
            case .object(var object):
                if path.count == 1 {
                    object[token] = op.op == "remove" ? nil : op.value
                } else {
                    var child = try #require(object[token])
                    try walk(&child, path.dropFirst())
                    object[token] = child
                }
                value = .object(object)
            case .array(var array):
                let index = try #require(Int(token))
                if path.count == 1 {
                    array[index] = try #require(op.value)
                } else {
                    try walk(&array[index], path.dropFirst())
                }
                value = .array(array)
            default:
                Issue.record("\(op.path) does not fit the template")
            }
        }
        try walk(&tree, op.path.split(separator: "/").map(String.init)[...])
    }

    private func value(at path: String, in tree: JSONValue) -> JSONValue? {
        path.split(separator: "/").map(String.init).reduce(JSONValue?.some(tree)) { value, token in
            switch value {
            case .object(let object): object[token]
            case .array(let array): Int(token).flatMap { array.indices.contains($0) ? array[$0] : nil }
            default: nil
            }
        }
    }

    /// The paths of the keys in `first` that `second` does not hold.
    private func missing(_ first: JSONValue, from second: JSONValue, at path: String) -> [String] {
        switch (first, second) {
        case (.object(let a), .object(let b)):
            return a.sorted { $0.key < $1.key }.flatMap { key, value in
                b[key].map { missing(value, from: $0, at: "\(path)/\(key)") } ?? ["\(path)/\(key)"]
            }
        case (.array(let a), .array(let b)):
            guard a.count == b.count else { return ["\(path) (\(a.count) rows, \(b.count) kept)"] }
            return zip(a, b).enumerated().flatMap { index, pair in missing(pair.0, from: pair.1, at: "\(path)/\(index)") }
        default:
            return []
        }
    }
}
