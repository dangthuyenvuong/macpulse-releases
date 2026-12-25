import Foundation
import NIOCore
import PostgresNIO

/// PostgresNIO asks for binary results; this turns them back into text for any
/// column of a script's result.
enum PostgresText {
    static func value(_ cell: PostgresCell) -> String? {
        guard var bytes = cell.bytes else { return nil }
        let text = read(&bytes, type: cell.dataType.rawValue)
        return text.count > PostgresBrowser.cellLimit ? String(text.prefix(PostgresBrowser.cellLimit)) : text
    }

    private static func read(_ bytes: inout ByteBuffer, type: UInt32) -> String {
        let whole = bytes
        return decode(&bytes, type: type) ?? raw(whole)
    }

    private static func decode(_ bytes: inout ByteBuffer, type: UInt32) -> String? {
        switch type {
        case 16: return bytes.readInteger(as: UInt8.self).map { $0 == 0 ? "false" : "true" }
        case 17: return "\\x" + bytes.readableBytesView.prefix(1000).map { String(format: "%02x", $0) }.joined()
        case 20: return bytes.readInteger(as: Int64.self).map(String.init)
        case 21: return bytes.readInteger(as: Int16.self).map(String.init)
        case 23: return bytes.readInteger(as: Int32.self).map(String.init)
        case 26, 28: return bytes.readInteger(as: UInt32.self).map(String.init)
        case 700: return bytes.readInteger(as: UInt32.self).map { "\(Float(bitPattern: $0))" }
        case 701: return bytes.readInteger(as: UInt64.self).map { "\(Double(bitPattern: $0))" }
        case 790: return bytes.readInteger(as: Int64.self).map { String(format: "%.2f", Double($0) / 100) }
        case 1700: return numeric(&bytes)
        case 2950:
            return bytes.readBytes(length: 16).map { b in
                let hex = b.map { String(format: "%02x", $0) }.joined()
                return [(0, 8), (8, 4), (12, 4), (16, 4), (20, 12)]
                    .map { String(hex.dropFirst($0.0).prefix($0.1)) }
                    .joined(separator: "-")
            }
        case 3802:
            // jsonb starts with a version byte.
            return bytes.readInteger(as: UInt8.self) == nil ? nil : raw(bytes)
        case 1082:
            return bytes.readInteger(as: Int32.self).map {
                switch $0 {
                case .max: "infinity"
                case .min: "-infinity"
                default: String(date(seconds: Double($0) * 86_400).prefix(10))
                }
            }
        case 1114, 1184:
            return bytes.readInteger(as: Int64.self).map { micros in
                if micros == .max { return "infinity" }
                if micros == .min { return "-infinity" }
                let seconds = micros >= 0 ? micros / 1_000_000 : (micros - 999_999) / 1_000_000
                let fraction = micros - seconds * 1_000_000
                return date(seconds: Double(seconds)) + Self.fraction(fraction) + (type == 1184 ? "+00" : "")
            }
        case 1083: return bytes.readInteger(as: Int64.self).map(time)
        case 1186:
            guard let micros = bytes.readInteger(as: Int64.self),
                  let days = bytes.readInteger(as: Int32.self),
                  let months = bytes.readInteger(as: Int32.self)
            else { return nil }
            var parts: [String] = []
            if months / 12 != 0 { parts.append("\(months / 12) years") }
            if months % 12 != 0 { parts.append("\(months % 12) mons") }
            if days != 0 { parts.append("\(days) days") }
            if micros != 0 || parts.isEmpty { parts.append((micros < 0 ? "-" : "") + time(abs(micros))) }
            return parts.joined(separator: " ")
        // Arrays of the types above.
        case 199, 1000, 1005, 1007, 1009, 1014, 1015, 1016, 1021, 1022, 1115, 1182, 1185, 1231, 2951, 3807:
            return array(&bytes)
        default: return nil
        }
    }

    /// Text types, enums and json arrive as their text; anything else unknown as hex.
    private static func raw(_ bytes: ByteBuffer) -> String {
        let view = bytes.readableBytesView
        if !view.contains(0), let text = String(bytes: view, encoding: .utf8) { return text }
        return "\\x" + view.prefix(1000).map { String(format: "%02x", $0) }.joined()
    }

    private static func date(seconds: Double) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        // PostgreSQL counts from 2000-01-01.
        return formatter.string(from: Date(timeIntervalSince1970: 946_684_800 + seconds))
    }

    private static func fraction(_ micros: Int64) -> String {
        guard micros != 0 else { return "" }
        var text = String(format: "%06lld", micros)
        while text.hasSuffix("0") { text.removeLast() }
        return "." + text
    }

    private static func time(_ micros: Int64) -> String {
        let seconds = micros / 1_000_000
        return String(format: "%02lld:%02lld:%02lld", seconds / 3600, seconds / 60 % 60, seconds % 60)
            + fraction(micros % 1_000_000)
    }

    private static func numeric(_ bytes: inout ByteBuffer) -> String? {
        guard let count = bytes.readInteger(as: Int16.self),
              let weight = bytes.readInteger(as: Int16.self),
              let sign = bytes.readInteger(as: UInt16.self),
              let scale = bytes.readInteger(as: Int16.self)
        else { return nil }
        if sign == 0xC000 { return "NaN" }
        if sign == 0xD000 { return "Infinity" }
        if sign == 0xF000 { return "-Infinity" }
        var digits: [Int16] = []
        for _ in 0..<max(0, Int(count)) {
            guard let digit = bytes.readInteger(as: Int16.self) else { return nil }
            digits.append(digit)
        }
        // Digits are base 10000; `weight` is the power of the first one.
        func digit(_ index: Int) -> Int16 { index >= 0 && index < digits.count ? digits[index] : 0 }
        var text = sign == 0x4000 ? "-" : ""
        if weight < 0 {
            text += "0"
        } else {
            for index in 0...Int(weight) {
                text += index == 0 ? String(digit(index)) : String(format: "%04d", digit(index))
            }
        }
        if scale > 0 {
            var fraction = ""
            var index = Int(weight) + 1
            while fraction.count < Int(scale) {
                fraction += String(format: "%04d", digit(index))
                index += 1
            }
            text += "." + fraction.prefix(Int(scale))
        }
        return text
    }

    private static func array(_ bytes: inout ByteBuffer) -> String? {
        guard let dimensions = bytes.readInteger(as: Int32.self),
              bytes.readInteger(as: Int32.self) != nil,
              let element = bytes.readInteger(as: UInt32.self)
        else { return nil }
        if dimensions == 0 { return "{}" }
        guard dimensions == 1,
              let count = bytes.readInteger(as: Int32.self),
              bytes.readInteger(as: Int32.self) != nil
        else { return nil }
        var items: [String] = []
        for _ in 0..<max(0, min(count, 1000)) {
            guard let length = bytes.readInteger(as: Int32.self) else { return nil }
            if length < 0 {
                items.append("NULL")
            } else {
                guard var item = bytes.readSlice(length: Int(length)) else { return nil }
                items.append(read(&item, type: element))
            }
        }
        return "{" + items.joined(separator: ",") + "}"
    }
}
