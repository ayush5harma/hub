import Foundation

/// The largest amount Hub stores, in rupees either side of zero: Rs 1 lakh crore. The hub's answers, the
/// tax year and the job search already stopped here; every other stored amount does too (2026-12-27).
public enum AmountLimit {
    public static let rupees = 1e12

    /// False for NaN, an infinity and anything beyond the limit.
    public static func holds(_ value: Double) -> Bool { value.isFinite && abs(value) <= rupees }
}

public extension Int {
    /// `Int(Double)` traps on NaN, an infinity and anything outside Int's range, and an amount can come
    /// from a file, a backup, a hub answer or a typed field. This never does: NaN is 0 and the rest stops
    /// at 2^53, which is exact in a Double and leaves room to add a thousand of them (2026-12-27).
    init(saturating value: Double) {
        let bound = 9_007_199_254_740_992.0
        self = value.isNaN ? 0 : Int(Swift.min(Swift.max(value, -bound), bound))
    }
}
