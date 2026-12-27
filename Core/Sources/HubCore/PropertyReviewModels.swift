import Foundation

/// Evidence is supplied by the private plan; no property facts are embedded in the app.
public struct PropertyReviewData: Codable, Equatable, Sendable {
    public var status = "Review pending"
    public var asOf = ""
    public var scope = ""
    public var summary = ""
    public var officialProjectName = ""
    public var officialPromoter = ""
    public var individualAuthorityStatus = ""
    public var approvedPlotSqM: Double?
    public var marketedAreaSqFt: Double?
    public var marketedAreaBasis = ""
    public var measuredBuildingAreaSqFt: Double?
    public var measuredBuildingAreaBasis = ""
    public var reportSections: [PropertyReviewSection] = []
    public var comparables: [PropertyComparable] = []
    public var valuationInputs = PropertyValuationInputs()
    public init() {}
}

public struct PropertyReviewSection: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var body: String
    public var status: String
    public var sourceURLs: [String]
    public init(id: String, title: String, body: String, status: String = "To verify", sourceURLs: [String] = []) {
        self.id = id; self.title = title; self.body = body; self.status = status; self.sourceURLs = sourceURLs
    }
}

/// Asking prices and deed-supported sale prices are separate evidence, with an explicit area basis.
public struct PropertyComparable: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var askingPrice: Double?
    public var soldPrice: Double?
    public var areaSqFt: Double?
    public var areaBasis: String
    public var sourceURL: String
    public var checkedAt: String
    public var caveats: String
    public init(id: String, title: String, askingPrice: Double? = nil, soldPrice: Double? = nil,
                areaSqFt: Double? = nil, areaBasis: String = "Not confirmed", sourceURL: String = "",
                checkedAt: String = "", caveats: String = "") {
        self.id = id; self.title = title; self.askingPrice = askingPrice; self.soldPrice = soldPrice
        self.areaSqFt = areaSqFt; self.areaBasis = areaBasis; self.sourceURL = sourceURL
        self.checkedAt = checkedAt; self.caveats = caveats
    }
}

public struct PropertyValuationInputs: Codable, Equatable, Sendable {
    public var landAreaSqFt: Double?
    public var landRatePerSqFt: Double?
    public var buildingAreaSqFt: Double?
    public var replacementRatePerSqFt: Double?
    public var depreciationPercent: Double?
    public var furnitureResidual: Double?
    public var sourceNote = ""
    public var asOf = ""
    public init() {}

    public var validationMessage: String? {
        for value in [landAreaSqFt, landRatePerSqFt, buildingAreaSqFt, replacementRatePerSqFt, furnitureResidual].compactMap({ $0 }) {
            if !value.isFinite || value < 0 || value > 1_000_000_000_000 {
                return "Use finite nonnegative amounts and areas no greater than one trillion."
            }
        }
        if let depreciationPercent, !depreciationPercent.isFinite || !(0...100).contains(depreciationPercent) {
            return "Depreciation must be between 0% and 100%."
        }
        return nil
    }

    public var landValue: Double? {
        guard validationMessage == nil, let landAreaSqFt, let landRatePerSqFt else { return nil }
        return landAreaSqFt * landRatePerSqFt
    }
    public var replacementCost: Double? {
        guard validationMessage == nil, let buildingAreaSqFt, let replacementRatePerSqFt else { return nil }
        return buildingAreaSqFt * replacementRatePerSqFt
    }
    public var depreciatedBuildingValue: Double? {
        guard let replacementCost, let depreciationPercent else { return nil }
        return replacementCost * (1 - depreciationPercent / 100)
    }
    /// A cost approach scenario, never an asserted market or lender valuation.
    public var totalScenario: Double? {
        guard let landValue, let depreciatedBuildingValue, let furnitureResidual else { return nil }
        let result = landValue + depreciatedBuildingValue + furnitureResidual
        return result.isFinite ? result : nil
    }
}
