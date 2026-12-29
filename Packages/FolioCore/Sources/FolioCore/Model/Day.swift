import Foundation

/// A calendar day in UTC, counted from 1 January 1970. Prices and rates are daily, so
/// looking them up by day avoids any time zone doubt.
public struct Day: Hashable, Comparable, Codable, Sendable, Strideable {
    public var index: Int

    public init(index: Int) { self.index = index }

    public init(_ date: Date) {
        let days = (date.timeIntervalSince1970 / 86_400).rounded(.down)
        // Nobody bought shares in the year 5000, but a damaged file may say so.
        index = Int(max(-1_000_000, min(1_000_000, days)))
    }

    /// Howard Hinnant's days-from-civil algorithm.
    public init(year: Int, month: Int, day: Int) {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yearOfEra = y - era * 400
        let dayOfYear = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        index = era * 146_097 + dayOfEra - 719_468
    }

    public var civil: (year: Int, month: Int, day: Int) {
        let z = index + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let dayOfEra = z - era * 146_097
        let yearOfEra = (dayOfEra - dayOfEra / 1460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365
        let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
        let mp = (5 * dayOfYear + 2) / 153
        let day = dayOfYear - (153 * mp + 2) / 5 + 1
        let month = mp < 10 ? mp + 3 : mp - 9
        return (yearOfEra + era * 400 + (month <= 2 ? 1 : 0), month, day)
    }

    /// Midday UTC falls on the same calendar day in nearly every time zone, so a date without
    /// a time still shows as that date wherever the Mac is.
    public var noon: Date { Date(timeIntervalSince1970: Double(index) * 86_400 + 43_200) }
    public var start: Date { Date(timeIntervalSince1970: Double(index) * 86_400) }

    public static func < (a: Day, b: Day) -> Bool { a.index < b.index }
    public func distance(to other: Day) -> Int { other.index - index }
    public func advanced(by n: Int) -> Day { Day(index: index + n) }

    public var isWeekend: Bool {
        let weekday = ((index % 7) + 7) % 7  // 0 is a Thursday
        return weekday == 2 || weekday == 3
    }

    public init(from decoder: Decoder) throws { index = try decoder.singleValueContainer().decode(Int.self) }
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(index)
    }
}

/// Daily values in date order, looked up by "the last value on or before this day".
public struct DaySeries: Codable, Hashable, Sendable {
    public private(set) var days: [Day]
    public private(set) var values: [Double]

    public init() { days = []; values = [] }

    public init(_ points: [(day: Day, value: Double)]) {
        var latest: [Day: Double] = [:]
        latest.reserveCapacity(points.count)
        for point in points where point.value.isFinite && point.value > 0 { latest[point.day] = point.value }
        days = latest.keys.sorted()
        values = days.map { latest[$0]! }
    }

    public var isEmpty: Bool { days.isEmpty }
    public var first: (day: Day, value: Double)? { days.isEmpty ? nil : (days[0], values[0]) }
    public var last: (day: Day, value: Double)? { days.isEmpty ? nil : (days[days.count - 1], values[values.count - 1]) }

    public func value(onOrBefore day: Day) -> Double? {
        var low = 0
        var high = days.count
        while low < high {
            let mid = (low + high) / 2
            if days[mid] <= day { low = mid + 1 } else { high = mid }
        }
        return low == 0 ? nil : values[low - 1]
    }

    public mutating func merge(_ other: DaySeries) {
        self = DaySeries(zip(days, values).map { ($0, $1) } + zip(other.days, other.values).map { ($0, $1) })
    }

    public func scaled(_ transform: (Day, Double) -> Double) -> DaySeries {
        DaySeries(zip(days, values).map { ($0, transform($0, $1)) })
    }
}
