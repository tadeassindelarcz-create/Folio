import Foundation

/// Which way round a numeric date such as 03/04/2024 is written.
public enum DayOrder: String, Codable, CaseIterable, Sendable { case dayFirst, monthFirst }

/// Reads the many date styles that statements use. Times without a zone are taken as UTC.
public enum StatementDate {
    public struct Value: Equatable, Sendable {
        public var date: Date
        public var hasTime: Bool
    }

    public static func parse(_ text: String, order: DayOrder? = nil) -> Value? {
        var numbers: [(value: Int, length: Int)] = []
        var month: Int?
        var monthPosition = 0
        var time: (hour: Int, minute: Int, second: Double)?
        var offset = 0
        var usesSlash = false

        let scalars = Array(text.unicodeScalars)
        var i = 0

        func number(at start: Int) -> (value: Int, length: Int) {
            var end = start
            var value = 0
            while end < scalars.count, let digit = digitValue(scalars[end]), end - start < 18 {
                value = value * 10 + digit
                end += 1
            }
            return (value, end - start)
        }

        while i < scalars.count {
            let scalar = scalars[i]
            if digitValue(scalar) != nil {
                let first = number(at: i)
                let next = i + first.length
                // A colon after one or two digits starts a time of day.
                if time == nil, first.length <= 2, next < scalars.count, scalars[next] == ":",
                    next + 1 < scalars.count, digitValue(scalars[next + 1]) != nil {
                    let minute = number(at: next + 1)
                    var end = next + 1 + minute.length
                    var second = 0.0
                    if end + 1 < scalars.count, scalars[end] == ":", digitValue(scalars[end + 1]) != nil {
                        let whole = number(at: end + 1)
                        second = Double(whole.value)
                        end += 1 + whole.length
                        if end + 1 < scalars.count, scalars[end] == "." || scalars[end] == ",",
                            digitValue(scalars[end + 1]) != nil {
                            let fraction = number(at: end + 1)
                            second += Double(fraction.value) / pow(10, Double(fraction.length))
                            end += 1 + fraction.length
                        }
                    }
                    guard first.value < 25, minute.value < 60, second < 61 else { return nil }
                    time = (first.value, minute.value, second)
                    i = end
                    // Offsets such as +02:00 directly after the time.
                    if i < scalars.count, scalars[i] == "+" || scalars[i] == "-" || scalars[i] == "\u{2212}",
                        i + 1 < scalars.count, digitValue(scalars[i + 1]) != nil {
                        let sign = scalars[i] == "+" ? 1 : -1
                        let hours = number(at: i + 1)
                        i += 1 + hours.length
                        var minutes = 0
                        var hourValue = hours.value
                        if hours.length == 4 { minutes = hours.value % 100; hourValue = hours.value / 100 }
                        else if i + 1 < scalars.count, scalars[i] == ":", digitValue(scalars[i + 1]) != nil {
                            let part = number(at: i + 1)
                            minutes = part.value
                            i += 1 + part.length
                        }
                        offset = sign * (hourValue * 3600 + minutes * 60)
                    }
                    continue
                }
                numbers.append(first)
                i = next
            } else if scalar.properties.isAlphabetic {
                var end = i
                while end < scalars.count, scalars[end].properties.isAlphabetic { end += 1 }
                let word = String(String.UnicodeScalarView(scalars[i..<end])).lowercased()
                switch word {
                case "am", "a": if let t = time, t.hour == 12 { time?.hour = 0 }
                case "pm", "p": if let t = time, t.hour < 12 { time?.hour = t.hour + 12 }
                case "cet", "bst", "ist": offset = 3600
                case "cest", "eet": offset = 7200
                case "eest": offset = 10_800
                case "est": offset = -18_000
                case "edt": offset = -14_400
                default:
                    if month == nil, let found = monthNumber(word) { month = found; monthPosition = numbers.count }
                }
                i = end
            } else {
                if scalar == "/" { usesSlash = true }
                i += 1
            }
        }

        guard let civil = resolve(numbers, month: month, monthPosition: monthPosition, usesSlash: usesSlash, order: order)
        else { return nil }
        // "20240305 143015" has a time without colons.
        if time == nil, numbers.count == 2, numbers[0].length == 8, numbers[1].length == 6 {
            let value = numbers[1].value
            guard value / 10_000 < 24, value / 100 % 100 < 60, value % 100 < 60 else { return nil }
            time = (value / 10_000, value / 100 % 100, Double(value % 100))
        }
        let day = Day(year: civil.year, month: civil.month, day: civil.day)
        // Rejects impossible dates such as 31 February instead of rolling them over.
        guard day.civil == civil else { return nil }
        guard let time else { return Value(date: day.noon, hasTime: false) }
        let seconds = Double(time.hour) * 3600 + Double(time.minute) * 60 + time.second - Double(offset)
        return Value(date: day.start.addingTimeInterval(seconds), hasTime: true)
    }

    private static func resolve(
        _ numbers: [(value: Int, length: Int)], month: Int?, monthPosition: Int, usesSlash: Bool, order: DayOrder?
    ) -> (year: Int, month: Int, day: Int)? {
        func fullYear(_ n: (value: Int, length: Int)) -> Int? {
            if n.length == 4 { return (1970...2100).contains(n.value) ? n.value : nil }
            if n.length == 2 { return n.value < 70 ? 2000 + n.value : 1900 + n.value }
            return nil
        }
        func checked(_ year: Int?, _ month: Int, _ day: Int) -> (year: Int, month: Int, day: Int)? {
            guard let year, (1...12).contains(month), (1...31).contains(day) else { return nil }
            return (year, month, day)
        }

        if let month {
            guard numbers.count >= 2 else { return nil }
            if numbers[0].length == 4 { return checked(numbers[0].value, month, numbers[1].value) }
            return checked(fullYear(numbers[1]), month, numbers[0].value)
        }
        if numbers.count == 1 || (numbers.count > 1 && numbers[0].length == 8) {
            guard numbers[0].length == 8 else { return nil }
            let value = numbers[0].value
            return checked(fullYear((value / 10_000, 4)), value / 100 % 100, value % 100)
        }
        guard numbers.count >= 3 else { return nil }
        let (a, b, c) = (numbers[0], numbers[1], numbers[2])
        if a.length == 4 { return checked(fullYear(a), b.value, c.value) }

        let monthFirst: Bool
        if a.value > 12 { monthFirst = false }
        else if b.value > 12 { monthFirst = true }
        else { monthFirst = usesSlash && order == .monthFirst }
        return monthFirst ? checked(fullYear(c), a.value, b.value) : checked(fullYear(c), b.value, a.value)
    }

    /// Looks for a slash date that can only be read one way.
    public static func detectOrder(in samples: some Sequence<String>) -> DayOrder? {
        for sample in samples {
            let parts = sample.split(whereSeparator: { !$0.isNumber })
            guard sample.contains("/"), parts.count >= 3, parts[0].count <= 2,
                let a = Int(parts[0]), let b = Int(parts[1])
            else { continue }
            if a > 12 { return .dayFirst }
            if b > 12 { return .monthFirst }
        }
        return nil
    }

    private static func digitValue(_ scalar: Unicode.Scalar) -> Int? {
        ("0"..."9").contains(scalar) ? Int(scalar.value) - 48 : nil
    }

    /// Month names in the languages that the supported apps export in.
    private static func monthNumber(_ word: String) -> Int? {
        if let exact = exactMonths[word] { return exact }
        guard word.count >= 3 else { return nil }
        let folded = word.folding(options: .diacriticInsensitive, locale: .posix)
        return exactMonths[folded] ?? monthPrefixes.first { folded.hasPrefix($0.0) }?.1
    }

    private static let exactMonths: [String: Int] = [
        // Czech and Polish names whose first letters clash with other languages.
        "led": 1, "ledna": 1, "leden": 1, "uno": 2, "unora": 2, "unor": 2, "brezna": 3, "brezen": 3, "bre": 3,
        "dubna": 4, "duben": 4, "dub": 4, "kvetna": 5, "kveten": 5, "kve": 5, "cervna": 6, "cerven": 6, "cvn": 6,
        "cervence": 7, "cervenec": 7, "cvc": 7, "srpna": 8, "srpen": 8, "srp": 8, "zari": 9, "rijna": 10,
        "rijen": 10, "rij": 10, "listopadu": 11, "prosince": 12, "prosinec": 12, "pro": 12,
        "sty": 1, "stycznia": 1, "lut": 2, "lutego": 2, "kwi": 4, "kwietnia": 4, "maja": 5, "cze": 6, "czerwca": 6,
        "lip": 7, "lipca": 7, "sie": 8, "sierpnia": 8, "wrz": 9, "wrzesnia": 9, "paz": 10, "pazdziernika": 10,
        "lis": 11, "listopada": 11, "gru": 12, "grudnia": 12,
    ]

    private static let monthPrefixes: [(String, Int)] = [
        ("jan", 1), ("ene", 1), ("gen", 1), ("feb", 2), ("fev", 2), ("mar", 3), ("mae", 3), ("mrt", 3), ("maa", 3),
        ("apr", 4), ("abr", 4), ("avr", 4), ("avril", 4), ("may", 5), ("mai", 5), ("mei", 5), ("mag", 5),
        ("juin", 6), ("jun", 6), ("giu", 6), ("juil", 7), ("jul", 7), ("lug", 7), ("aug", 8), ("ago", 8), ("aou", 8),
        ("sep", 9), ("set", 9), ("oct", 10), ("okt", 10), ("ott", 10), ("out", 10), ("nov", 11), ("dec", 12),
        ("dez", 12), ("dic", 12),
    ]
}
