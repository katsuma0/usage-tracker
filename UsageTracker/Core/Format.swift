import Foundation

enum Format {
    static func tokens(_ value: Int) -> String {
        let v = Double(value)
        switch abs(v) {
        case 1_000_000_000...: return trimmed(v / 1_000_000_000) + "B"
        case 1_000_000...: return trimmed(v / 1_000_000) + "M"
        case 1_000...: return trimmed(v / 1_000) + "K"
        default: return String(value)
        }
    }

    private static func trimmed(_ v: Double) -> String {
        let s = String(format: "%.1f", v)
        return s.hasSuffix(".0") ? String(s.dropLast(2)) : s
    }

    static func percent(_ value: Double) -> String {
        String(format: "%.0f%%", value)
    }

    static func duration(_ interval: TimeInterval) -> String {
        let total = max(0, Int(interval))
        let days = total / 86_400
        let hours = (total % 86_400) / 3_600
        let minutes = (total % 3_600) / 60
        if days > 0 { return "\(days)d \(hours)h" }
        if hours > 0 { return "\(hours)h \(minutes)m" }
        if minutes > 0 { return "\(minutes)m" }
        return "under 1m"
    }

    /// "claude-fable-5-2" becomes "Fable 5.2". Unknown shapes come back mostly untouched.
    static func modelName(_ raw: String) -> String {
        var parts = raw.lowercased().split(separator: "-").map(String.init)
        if parts.first == "claude" { parts.removeFirst() }
        guard !parts.isEmpty else { return raw }
        let words = parts.filter { Int($0) == nil }
        let numbers = parts.filter { Int($0) != nil && $0.count < 5 }
        let name = words.map { $0.prefix(1).uppercased() + String($0.dropFirst()) }.joined(separator: " ")
        if name.isEmpty { return raw }
        return numbers.isEmpty ? name : name + " " + numbers.joined(separator: ".")
    }
}

enum DateParser {
    private static let fractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let plain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    /// Accepts ISO 8601 with or without fractional seconds, or an epoch in seconds or milliseconds.
    static func parse(_ value: Any?) -> Date? {
        if let number = value as? NSNumber {
            let v = number.doubleValue
            guard v > 0 else { return nil }
            return Date(timeIntervalSince1970: v > 100_000_000_000 ? v / 1000 : v)
        }
        guard let string = value as? String, !string.isEmpty else { return nil }
        if let d = fractional.date(from: string) ?? plain.date(from: string) { return d }
        let stripped = string.replacingOccurrences(of: "\\.\\d+", with: "", options: .regularExpression)
        return plain.date(from: stripped)
    }
}
