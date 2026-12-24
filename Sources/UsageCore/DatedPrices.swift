import Foundation

/// A list price that holds only for a time, or one the generated table lacks. The generated table has one price per model, the one at its last review; a
/// price with a known end or start stands here, so that usage keeps the price of the day it was used.
struct DatedPrice {
    let price: ModelPrice
    /// Start of the period (inclusive); nil: no known start.
    var from: Double? = nil
    /// End of the period (exclusive); nil: until the generated table has a price other than the one before `from`.
    /// If the vendor calls a planned change off, remove it here: the unchanged table cannot show that.
    var until: Double? = nil
}

extension ModelPrices {
    /// The vendors name a day without a time zone; midnight UTC is used.
    static let december2026 = 1_796_083_200.0
    static let january2027 = 1_798_761_600.0

    /// The day the prices below were last compared with the vendor's page; the generated table has its own dates (`reviewed`, `changed`).
    public static let datedPricesChecked = "2026-12-25"

    static let dated: [DatedPrice] = [
        // Google's price page listed $2 / $10 until 2026-11-30 (site/data/models.json, priceNote).
        DatedPrice(price: ModelPrice(id: "gemini-4-carbon", input: 2, output: 10, cacheRead: 0.1), until: december2026),
        DatedPrice(price: ModelPrice(id: "gemini-4-argon", input: 2, output: 10, cacheRead: 0.1), until: december2026),
        // Google's price page, read 2026-12-25: these prices through 2026-12-31, twice as much from 2027-01-01.
        DatedPrice(price: ModelPrice(id: "gemini-3-8-flash", input: 0.75, output: 3.75, cacheRead: 0.075), until: january2027),
        DatedPrice(price: ModelPrice(id: "gemini-3-8-flash", input: 1.5, output: 7.5, cacheRead: 0.15), from: january2027),
        DatedPrice(price: ModelPrice(id: "gemini-3-6-flash", input: 0.75, output: 3.75, cacheRead: 0.075), until: january2027),
        DatedPrice(price: ModelPrice(id: "gemini-3-6-flash", input: 1.5, output: 7.5, cacheRead: 0.15), from: january2027),
        // No known change, not in the generated table (a row there would win): the smaller models Gemini CLI uses. Same page, same day, the
        // price for text; audio input costs more on some of them and the logs do not tell it apart.
        DatedPrice(price: ModelPrice(id: "gemini-3-flash", input: 0.5, output: 3, cacheRead: 0.05)),
        DatedPrice(price: ModelPrice(id: "gemini-3-5-flash-lite", input: 0.3, output: 2.5, cacheRead: 0.03)),
        DatedPrice(price: ModelPrice(id: "gemini-3-1-flash-lite", input: 0.25, output: 1.5, cacheRead: 0.025)),
        DatedPrice(price: ModelPrice(id: "gemini-2-5-flash-lite", input: 0.1, output: 0.4, cacheRead: 0.01)),
    ]

    private static let datedByID = Dictionary(grouping: dated, by: \.price.id)

    /// The planned price of `id` at `time`, nil when the generated table should be used. From a change on, a table row that
    /// differs from the price before the change is newer than the plan and wins. The table's review date cannot decide this: it
    /// covers all models, so a review of another model on that day would bring the old price back.
    static func datedPrice(id: String, at time: Double, table: ModelPrice?) -> ModelPrice? {
        guard let periods = datedByID[id], let period = periods.first(where: { period in
            period.from.map { time >= $0 } ?? true && period.until.map { time < $0 } ?? true
        }) else { return nil }
        if period.until == nil, let table {
            // Input and output only: a cache price added to the old row does not make it the new one.
            let old = periods.first { $0.until == period.from }?.price
            if table.input != old?.input || table.output != old?.output { return nil }
        }
        return period.price
    }

    /// The times at which the price of a model changes, oldest first.
    static func boundaries(for model: String?) -> [Double] {
        guard let id = ModelIdentity.canonical(model), let periods = datedByID[id] else { return [] }
        return Set(periods.flatMap { [$0.from, $0.until].compactMap { $0 } }).sorted()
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
