import Foundation

/// How far back a chart looks.
public enum ChartRange: String, CaseIterable, Identifiable, Sendable {
    case week, month, quarter, yearToDate, year, all

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .week: "1W"
        case .month: "1M"
        case .quarter: "3M"
        case .yearToDate: "YTD"
        case .year: "1Y"
        case .all: "All"
        }
    }

    /// Finishes a sentence such as "€120 more …".
    public var phrase: String {
        switch self {
        case .week: "in the last week"
        case .month: "in the last month"
        case .quarter: "in the last 3 months"
        case .yearToDate: "this year"
        case .year: "in the last year"
        case .all: "since the start"
        }
    }

    /// The day whose closing value the range is compared with.
    public func start(before today: Day) -> Day? {
        let (year, month, day) = today.civil
        switch self {
        case .week: return today.advanced(by: -7)
        case .month: return Self.earlier(year, month, day, months: 1)
        case .quarter: return Self.earlier(year, month, day, months: 3)
        case .yearToDate: return Day(year: year - 1, month: 12, day: 31)
        case .year: return Self.earlier(year, month, day, months: 12)
        case .all: return nil
        }
    }

    /// The same date some months earlier. The 31st becomes the last day of a shorter month.
    private static func earlier(_ year: Int, _ month: Int, _ day: Int, months: Int) -> Day {
        let total = year * 12 + month - 1 - months
        let first = Day(year: total / 12, month: total % 12 + 1, day: 1)
        let next = Day(year: (total + 1) / 12, month: (total + 1) % 12 + 1, day: 1)
        return min(first.advanced(by: day - 1), next.advanced(by: -1))
    }
}

extension Array {
    /// Leaves out points evenly until at most `limit` remain. The first and the last one always stay.
    public func thinned(to limit: Int) -> [Element] {
        guard count > limit, limit > 1 else { return self }
        let step = Double(count - 1) / Double(limit - 1)
        return (0..<limit).map { self[Int((Double($0) * step).rounded())] }
    }
}
