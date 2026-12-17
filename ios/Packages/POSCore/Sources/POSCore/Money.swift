import Foundation

/// An exact amount of money stored as integer minor units (cents).
/// Floating point is never used for financial math anywhere in Toast Test.
public struct Money: Hashable, Codable, Comparable, Sendable, CustomStringConvertible {
    public var cents: Int

    public init(cents: Int) { self.cents = cents }
    public init(_ cents: Int) { self.cents = cents }

    public static let zero = Money(cents: 0)

    /// Builds a Money from whole dollars and cents, e.g. `Money(dollars: 5, cents: 75)`.
    public init(dollars: Int, cents: Int = 0) { self.cents = dollars * 100 + (dollars < 0 ? -cents : cents) }

    /// Parses strings such as "5", "5.7", "5.75", "$1,234.50", "-2.00" without floating point.
    public init?(parsing text: String) {
        var s = text.trimmingCharacters(in: .whitespaces)
        s = s.replacingOccurrences(of: "$", with: "").replacingOccurrences(of: ",", with: "")
        guard !s.isEmpty else { return nil }
        var negative = false
        if s.hasPrefix("-") { negative = true; s.removeFirst() }
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count <= 2 else { return nil }
        let wholeStr = parts[0].isEmpty ? "0" : String(parts[0])
        guard wholeStr.allSatisfy(\.isNumber), let whole = Int(wholeStr) else { return nil }
        var frac = 0
        if parts.count == 2 {
            let f = String(parts[1])
            guard f.count <= 2, f.allSatisfy(\.isNumber) else { return nil }
            if f.isEmpty { frac = 0 } else if f.count == 1 { frac = Int(f)! * 10 } else { frac = Int(f)! }
        }
        let total = whole * 100 + frac
        self.cents = negative ? -total : total
    }

    public static func + (l: Money, r: Money) -> Money { Money(cents: l.cents + r.cents) }
    public static func - (l: Money, r: Money) -> Money { Money(cents: l.cents - r.cents) }
    public static func * (l: Money, r: Int) -> Money { Money(cents: l.cents * r) }
    public static func * (l: Int, r: Money) -> Money { Money(cents: l * r.cents) }
    public static prefix func - (m: Money) -> Money { Money(cents: -m.cents) }
    public static func += (l: inout Money, r: Money) { l.cents += r.cents }
    public static func -= (l: inout Money, r: Money) { l.cents -= r.cents }
    public static func < (l: Money, r: Money) -> Bool { l.cents < r.cents }

    public var isZero: Bool { cents == 0 }
    public var isPositive: Bool { cents > 0 }
    public var isNegative: Bool { cents < 0 }
    public var magnitude: Money { Money(cents: abs(cents)) }

    /// Applies a rate expressed in basis points (1/100 of a percent), rounding half away from zero.
    /// 8.875% tax = 887.5 bp, so rates are stored in "milli-percent" style via `RateBP` (1/1000 %).
    public func applying(rate: Rate) -> Money {
        Money(cents: Rate.roundDiv(cents * rate.thousandthsOfPercent, 100_000))
    }

    /// Formats with a currency symbol and two decimals, e.g. "$1,234.50" / "-$2.00".
    public func formatted(symbol: String = "$") -> String {
        let neg = cents < 0
        let a = abs(cents)
        let whole = a / 100
        let frac = a % 100
        var w = String(whole)
        var grouped = ""
        while w.count > 3 {
            grouped = "," + w.suffix(3) + grouped
            w = String(w.dropLast(3))
        }
        grouped = w + grouped
        let f = frac < 10 ? "0\(frac)" : "\(frac)"
        return (neg ? "-" : "") + symbol + grouped + "." + f
    }

    /// Plain decimal string without symbol, e.g. "1234.50".
    public var decimalString: String {
        let neg = cents < 0
        let a = abs(cents)
        let frac = a % 100
        return (neg ? "-" : "") + "\(a / 100)." + (frac < 10 ? "0\(frac)" : "\(frac)")
    }

    public var description: String { formatted() }
}

/// A percentage stored as thousandths of a percent (8.875% == 8875). Exact, integer only.
public struct Rate: Hashable, Codable, Sendable, Comparable {
    public var thousandthsOfPercent: Int
    public init(thousandthsOfPercent: Int) { self.thousandthsOfPercent = thousandthsOfPercent }
    public static func percent(_ whole: Int) -> Rate { Rate(thousandthsOfPercent: whole * 1000) }
    public static let zero = Rate(thousandthsOfPercent: 0)
    public static func < (l: Rate, r: Rate) -> Bool { l.thousandthsOfPercent < r.thousandthsOfPercent }

    /// Parses "8.875" or "8.875%" into a Rate without floating point.
    public init?(parsing text: String) {
        let s = text.replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces)
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard !s.isEmpty, parts.count <= 2, let whole = Int(parts[0].isEmpty ? "0" : String(parts[0])), whole >= 0 else { return nil }
        var frac = 0
        if parts.count == 2 {
            var f = String(parts[1])
            guard f.count <= 3, f.allSatisfy(\.isNumber) else { return nil }
            while f.count < 3 { f += "0" }
            frac = Int(f) ?? 0
        }
        thousandthsOfPercent = whole * 1000 + frac
    }

    public var displayString: String {
        let whole = thousandthsOfPercent / 1000
        var frac = String(thousandthsOfPercent % 1000)
        while frac.count < 3 { frac = "0" + frac }
        while frac.hasSuffix("0") { frac.removeLast() }
        return frac.isEmpty ? "\(whole)%" : "\(whole).\(frac)%"
    }

    /// Integer division rounding half away from zero.
    static func roundDiv(_ n: Int, _ d: Int) -> Int {
        let q = n / d
        let r = n % d
        if abs(r) * 2 >= abs(d) { return q + (n >= 0 ? 1 : -1) }
        return q
    }
}

public extension Sequence where Element == Money {
    func sum() -> Money { reduce(.zero, +) }
}
