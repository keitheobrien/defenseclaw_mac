import Foundation

/// Parses the gateway's human-readable `key=value` detail format without
/// mistaking metadata inside `<redacted ...>` placeholders for event fields.
enum StructuredDetailParser {
    private static let safeMetadataKeys: Set<String> = [
        "action", "connector", "decision", "evaluation_id", "finding_count",
        "findings", "max_severity", "rule_ids", "scan_id", "scanner",
    ]

    /// Parses a contiguous structured record. If the record starts with prose
    /// or a redaction placeholder, callers should preserve it as raw text.
    static func pairs(_ details: String) -> [(String, String)] {
        let characters = Array(details)
        var index = skipWhitespace(in: characters, from: 0)
        var result: [(String, String)] = []

        while index < characters.count {
            guard let pair = parsePair(in: characters, from: index) else { break }
            result.append((label(pair.key), displayValue(pair.value)))
            index = skipWhitespace(in: characters, from: pair.nextIndex)
        }
        return result
    }

    /// Extracts only useful top-level metadata from an otherwise raw record.
    /// Angle-bracket placeholders are skipped as a unit, so their `len` and
    /// `sha` attributes can never become inspector rows.
    static func safeMetadataPairs(_ details: String) -> [(String, String)] {
        let characters = Array(details)
        var index = 0
        var seen = Set<String>()
        var result: [(String, String)] = []

        while index < characters.count {
            index = skipWhitespace(in: characters, from: index)
            guard index < characters.count else { break }

            if characters[index] == "<" {
                index = skipAngleGroup(in: characters, from: index)
                continue
            }

            if let pair = parsePair(in: characters, from: index) {
                let normalizedKey = pair.key.lowercased()
                if safeMetadataKeys.contains(normalizedKey), seen.insert(normalizedKey).inserted {
                    result.append((label(normalizedKey), displayValue(pair.value)))
                }
                index = pair.nextIndex
            } else {
                index = skipToken(in: characters, from: index)
            }
        }
        return result
    }

    /// tui/panels/audit.py::_DETAIL_KEY_LABELS — raw kv keys whose plain
    /// title-cased form is opaque ("action" is the decision of a hook row).
    private static let auditKeyLabels: [String: String] = [
        "connector": "Connector", "action": "Decision", "raw_action": "Decision (raw)",
        "severity": "Severity (decision)", "mode": "Enforcement mode", "would_block": "Would block",
        "elapsed": "Elapsed", "duration_ms": "Elapsed (ms)", "tool": "Tool", "raw_args": "Tool args",
        "raw_payload": "Raw payload", "raw_content": "Raw content", "request_id": "Request ID",
        "reason": "Reason", "result": "Result", "bytes": "Bytes", "source": "Source",
        "event": "Hook event", "hook": "Hook event", "decision": "Decision",
        "registry_status": "Registry status", "registry_configured": "Registry configured",
        "skill_name_raw": "Skill name (raw)", "source_path": "Source path", "surface": "Surface",
    ]

    /// tui/panels/audit.py::_DETAIL_KEY_ORDER — known keys first, in this
    /// order; anything else follows in the order it appeared.
    private static let auditKeyOrder = [
        "connector", "tool", "action", "raw_action", "severity", "mode", "decision", "reason",
        "would_block", "elapsed", "duration_ms", "result", "bytes", "source", "raw_args",
        "raw_content", "raw_payload", "request_id",
    ]

    /// tui/panels/audit.py::_structured_detail_rows — a hook or gateway
    /// row's `key=value` details as ordered, labelled rows. The defaults of
    /// every passing hook call (`severity=NONE`, and `would_block=false` in
    /// observe mode) are left out so they do not bury the fields that say
    /// something. Empty when the record does not start as key=value pairs.
    static func auditRows(_ details: String) -> [(String, String)] {
        let characters = Array(details)
        var index = skipWhitespace(in: characters, from: 0)
        var order: [String] = []
        var values: [String: String] = [:]
        while index < characters.count {
            guard let pair = parsePair(in: characters, from: index) else { break }
            if values[pair.key] == nil { order.append(pair.key) }
            values[pair.key] = pair.value
            index = skipWhitespace(in: characters, from: pair.nextIndex)
        }
        guard !values.isEmpty else { return [] }
        let observe = values["mode"] == "observe"
        func label(_ key: String) -> String {
            auditKeyLabels[key] ?? key.replacingOccurrences(of: "_", with: " ").capitalized
        }
        func shown(_ key: String, _ value: String) -> String {
            if ["would_block", "registry_configured"].contains(key) {
                if value == "true" { return "yes" }
                if value == "false" { return "no" }
            }
            return displayValue(value)
        }
        var rows: [(String, String)] = []
        for key in auditKeyOrder {
            guard let value = values[key] else { continue }
            if key == "severity", value.uppercased() == "NONE" { continue }
            if key == "would_block", value == "false", observe { continue }
            rows.append((label(key), shown(key, value)))
        }
        let known = Set(auditKeyOrder)
        for key in order where !known.contains(key) {
            rows.append((label(key), shown(key, values[key] ?? "")))
        }
        return rows
    }

    static func prettyJSON(_ raw: String) -> String {
        guard let data = raw.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              JSONSerialization.isValidJSONObject(object),
              let pretty = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]),
              let text = String(data: pretty, encoding: .utf8)
        else { return raw }
        return text
    }

    static func label(_ key: String) -> String {
        switch key.lowercased() {
        case "evaluation_id": return "Evaluation ID"
        case "rule_ids": return "Rule IDs"
        case "scan_id": return "Scan ID"
        default:
            return key.split(separator: "_").map { $0.capitalized }.joined(separator: " ")
        }
    }

    private static func parsePair(
        in characters: [Character],
        from startIndex: Int
    ) -> (key: String, value: String, nextIndex: Int)? {
        var index = startIndex
        let keyStart = index
        while index < characters.count,
              characters[index] != "=",
              !characters[index].isWhitespace {
            if characters[index] == "<" || characters[index] == ">" { return nil }
            index += 1
        }
        guard index > keyStart, index < characters.count, characters[index] == "=" else { return nil }

        let key = String(characters[keyStart..<index])
        index += 1
        guard index < characters.count else { return nil }

        let valueStart = index
        if characters[index] == "\"" || characters[index] == "'" || characters[index] == "`" {
            let quote = characters[index]
            index += 1
            var value: [Character] = []
            var escaped = false
            while index < characters.count {
                let character = characters[index]
                index += 1
                if escaped {
                    value.append(character)
                    escaped = false
                } else if character == "\\" {
                    escaped = true
                } else if character == quote {
                    return (key, String(value), index)
                } else {
                    value.append(character)
                }
            }
            return nil
        }

        if characters[index] == "<" {
            let nextIndex = skipAngleGroup(in: characters, from: index)
            guard nextIndex > index, characters[nextIndex - 1] == ">" else { return nil }
            return (key, String(characters[index..<nextIndex]), nextIndex)
        }

        while index < characters.count, !characters[index].isWhitespace { index += 1 }
        guard index > valueStart else { return nil }
        return (key, String(characters[valueStart..<index]), index)
    }

    private static func displayValue(_ value: String) -> String {
        guard value.hasPrefix("<redacted"), value.hasSuffix(">") else { return value }
        let body = value.dropFirst().dropLast()
        let attributes = pairs(String(body.dropFirst("redacted".count)))
        let length = attributes.first { $0.0 == "Len" }?.1
        let digest = attributes.first { $0.0 == "Sha" }?.1
        return [
            "redacted",
            length.map { "\($0) bytes" },
            digest.map { "sha:\($0)" },
        ].compactMap { $0 }.joined(separator: " · ")
    }

    private static func skipWhitespace(in characters: [Character], from startIndex: Int) -> Int {
        var index = startIndex
        while index < characters.count, characters[index].isWhitespace { index += 1 }
        return index
    }

    private static func skipToken(in characters: [Character], from startIndex: Int) -> Int {
        var index = startIndex
        while index < characters.count, !characters[index].isWhitespace { index += 1 }
        return index
    }

    private static func skipAngleGroup(in characters: [Character], from startIndex: Int) -> Int {
        var index = startIndex
        var depth = 0
        while index < characters.count {
            if characters[index] == "<" { depth += 1 }
            if characters[index] == ">" {
                depth -= 1
                if depth == 0 { return index + 1 }
            }
            index += 1
        }
        return index
    }
}
