import Foundation

/// Stores a `Decimal` as text in JSON.
///
/// JSON numbers pass through floating point in some decoders, which turns 0.1 into
/// 0.1000000000000000055. Money and share counts must survive a round trip unchanged.
@propertyWrapper
public struct Exact: Codable, Hashable, Sendable {
    public var wrappedValue: Decimal

    public init(wrappedValue: Decimal) { self.wrappedValue = wrappedValue }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let text = try? container.decode(String.self), let value = Decimal(string: text, locale: .posix) {
            wrappedValue = value
        } else {
            wrappedValue = try container.decode(Decimal.self)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(wrappedValue.plainText)
    }
}

/// The optional form of `Exact`. A missing key decodes as nil.
@propertyWrapper
public struct ExactOptional: Codable, Hashable, Sendable {
    public var wrappedValue: Decimal?

    public init(wrappedValue: Decimal?) { self.wrappedValue = wrappedValue }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        wrappedValue = container.decodeNil() ? nil : try container.decode(Exact.self).wrappedValue
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        if let wrappedValue { try container.encode(wrappedValue.plainText) } else { try container.encodeNil() }
    }
}

extension KeyedDecodingContainer {
    public func decode(_ type: ExactOptional.Type, forKey key: Key) throws -> ExactOptional {
        try decodeIfPresent(type, forKey: key) ?? ExactOptional(wrappedValue: nil)
    }
}

extension KeyedEncodingContainer {
    public mutating func encode(_ value: ExactOptional, forKey key: Key) throws {
        if value.wrappedValue != nil { try encodeIfPresent(value, forKey: key) }
    }
}

extension Locale {
    static let posix = Locale(identifier: "en_US_POSIX")
}

extension Decimal {
    /// Digits with a point as decimal mark, never grouped and never localized.
    public var plainText: String {
        var copy = self
        return NSDecimalString(&copy, Locale.posix)
    }

    public var doubleValue: Double { NSDecimalNumber(decimal: self).doubleValue }

    public func rounded(_ places: Int, _ mode: NSDecimalNumber.RoundingMode = .plain) -> Decimal {
        var source = self
        var result = Decimal()
        NSDecimalRound(&result, &source, places, mode)
        return result
    }

    /// A decimal with at most 15 significant digits, so that 1.1 stays 1.1.
    public init(measured value: Double) {
        guard value.isFinite else { self = 0; return }
        self = Decimal(string: String(value), locale: .posix) ?? 0
    }

    public var magnitudeValue: Decimal { self < 0 ? -self : self }
}

extension Double {
    /// How many decimals a price needs: two, or enough for four digits that matter when it is below one.
    public var priceDecimals: Int {
        let size = abs(self)
        guard size > 0, size < 1 else { return 2 }
        return min(max(2, 3 - Int(log10(size).rounded(.down))), 12)
    }
}
