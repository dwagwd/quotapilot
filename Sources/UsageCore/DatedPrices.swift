import Foundation

/// A list price that holds only for a time. The generated table has one price per model, the one at its last review; a
/// price with a known end or start stands here, so that usage keeps the price of the day it was used.
struct DatedPrice {
    let price: ModelPrice
    /// Start of the period (inclusive); nil: no known start.
    var from: Double? = nil
    /// End of the period (exclusive); nil: until the generated table is reviewed on or after `from`, because a table
    /// reviewed since then already has the new price, or a later one.
    var until: Double? = nil
}

extension ModelPrices {
    /// The vendors name a day without a time zone; midnight UTC is used.
    static let december2026 = 1_796_083_200.0
    static let january2027 = 1_798_761_600.0

    static let dated: [DatedPrice] = [
        // Google's price page listed $2 / $10 until 2026-11-30 (site/data/models.json, priceNote).
        DatedPrice(price: ModelPrice(id: "gemini-4-carbon", input: 2, output: 10, cacheRead: 0.1), until: december2026),
        DatedPrice(price: ModelPrice(id: "gemini-4-argon", input: 2, output: 10, cacheRead: 0.1), until: december2026),
        // Google's price page, read 2026-12-25: these prices through 2026-12-31, twice as much from 2027-01-01.
        DatedPrice(price: ModelPrice(id: "gemini-3-8-flash", input: 0.75, output: 3.75, cacheRead: 0.075), until: january2027),
        DatedPrice(price: ModelPrice(id: "gemini-3-8-flash", input: 1.5, output: 7.5, cacheRead: 0.15), from: january2027),
    ]

    private static let datedByID = Dictionary(grouping: dated, by: \.price.id)

    static func datedPrice(id: String, at time: Double, reviewed: String = ModelPrices.reviewed) -> ModelPrice? {
        datedByID[id]?.first { period in
            if let from = period.from, time < from { return false }
            if let until = period.until { return time < until }
            guard let from = period.from else { return true }
            return reviewed < day(from)
        }?.price
    }

    /// The times at which the price of a model changes, oldest first.
    static func boundaries(for model: String?) -> [Double] {
        guard let id = ModelIdentity.canonical(model), let periods = datedByID[id] else { return [] }
        return Set(periods.flatMap { [$0.from, $0.until].compactMap { $0 } }).sorted()
    }

    /// `2027-01-01` for a time, in UTC like the periods.
    private static func day(_ time: Double) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date(timeIntervalSince1970: time))
    }
}

/// A provider/model key together with the price period its usage falls in.
struct PricedKey: Hashable {
    let key: String
    /// Start of the price period (0 before the first change); nil for a model with one known price.
    let pricedAt: Double?
}

/// Finds price periods for many slices; looks each model up once.
struct PricePeriods {
    private var known: [String: [Double]] = [:]

    mutating func key(_ key: String, at time: Double) -> PricedKey {
        let boundaries = known[key] ?? ModelPrices.boundaries(for: ModelKey.split(key).model)
        known[key] = boundaries
        return PricedKey(key: key, pricedAt: boundaries.isEmpty ? nil : boundaries.last { $0 <= time } ?? 0)
    }
}
