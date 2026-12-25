import Foundation

/// Foundation may collapse duplicate keys differently in JSONDecoder and JSONSerialization.
/// A valid JSON object has exactly one unquoted colon per member, even for escaped key names.
enum MCPJSON {
    enum Invalid: Error { case syntax }

    static func parse(_ bytes: Data) throws -> Any {
        var inString = false, escaped = false
        var depth = 0, fields = 0
        for byte in bytes {
            if inString {
                if escaped { escaped = false }
                else if byte == 92 { escaped = true }
                else if byte == 34 { inString = false }
                continue
            }
            switch byte {
            case 34: inString = true
            case 58: fields += 1
            case 91, 123:
                depth += 1
                if depth > 32 { throw Invalid.syntax }
            case 93, 125: depth -= 1
            case 0: throw Invalid.syntax
            default: break
            }
        }
        guard String(data: bytes, encoding: .utf8) != nil, depth == 0 else { throw Invalid.syntax }
        let value = try JSONSerialization.jsonObject(with: bytes, options: .fragmentsAllowed)
        guard countFields(in: value) == fields else { throw Invalid.syntax }
        return value
    }

    private static func countFields(in value: Any) -> Int {
        if let object = value as? [String: Any] {
            return object.values.reduce(object.count) { $0 + countFields(in: $1) }
        }
        if let values = value as? [Any] { return values.reduce(0) { $0 + countFields(in: $1) } }
        return 0
    }
}
