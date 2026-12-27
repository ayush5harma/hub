import Foundation

/// What a launch with no saved plan starts from.
public enum HubSeedPolicy: String, Sendable, CaseIterable {
    /// The owner's own seed, carried by a personal build or brought in from a profile folder.
    case personal
    /// The fictional rich sample, kept in a temporary folder and never saved as the person's own.
    case sample
    /// The small fictional example plan the tests are written against.
    case example
    /// Nothing: no house, no roadmap, no cards. What a stranger's "Start fresh" gives.
    case blank
}
