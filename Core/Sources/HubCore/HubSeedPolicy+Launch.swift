import Foundation

extension HubSeedPolicy {
    /// DEBUG only: a test launch that starts blank, the way a first install does.
    public static let firstRunArgument = "-HubFirstRun"
    public static let demoArgument = "-HubDemoRich"

    /// What a launch with no saved plan starts from. A release build never shows invented figures
    /// as the person's own: it is their bundled plan, or nothing. A DEBUG launch under XCTest or
    /// with a `-Hub…` argument keeps the example, which the existing tests are written against.
    public static func forLaunch(arguments: [String], underTest: Bool, hasPersonalSeed: Bool, debug: Bool) -> HubSeedPolicy {
        if debug {
            if arguments.contains(demoArgument) { return .sample }
            if arguments.contains(firstRunArgument) { return .blank }
            if !hasPersonalSeed, underTest || arguments.contains(where: { $0.hasPrefix("-Hub") }) { return .example }
        }
        return hasPersonalSeed ? .personal : .blank
    }

    /// Whether what this policy seeds belongs to the person, as opposed to invented example data.
    public var isOwnData: Bool { self == .personal || self == .blank }
}
