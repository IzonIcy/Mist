import Foundation

/// A small TOML parser for Mist's config.
///
/// It reads the shape Mist uses: comments, `[table]` and `[[array-of-tables]]`
/// headers, bare or dotted keys, and string, integer, float, boolean, and
/// scalar-array values. Anything outside that shape fails with a positioned
/// `MistError` instead of being silently mis-parsed.
public struct TOMLParser {
    private let sourceName: String
    private var chars: [Character]
    private var index = 0
    private var line = 1

    /// Normalizes a UTF-8 BOM and CRLF/CR line endings up front so a config
    /// saved by a cross-platform editor parses instead of failing on the first
    /// line.
    public init(source: String, sourceName: String) {
        self.sourceName = sourceName
        let bomStripped = source.hasPrefix("\u{feff}") ? String(source.dropFirst()) : source
        self.chars = Array(bomStripped
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n"))
    }

    private var atEnd: Bool { index >= chars.count }
    private var current: Character? { atEnd ? nil : chars[index] }

    /// Parses the source text into a document.
    ///
    /// Keys before the first header land in the root table. Keys after a
    /// `[header]` land in that table, and each `[[header]]` appends a new
    /// table to an array value.
    public mutating func parse() throws -> TOMLDocument {
        var tables: [String: TOMLTable] = [:]
        var arrayTables: [String: [TOMLValue]] = [:]
        var currentSection: String?
        var currentIsArray = false
        var root = TOMLTable()

        while let ch = current {
            if ch == " " || ch == "\t" || ch == "\n" {
                advance()
            } else if ch == "#" {
                skipComment()
            } else if ch == "[" {
                let (name, isArray) = try parseHeader()
                if isArray {
                    guard tables[name] == nil else {
                        throw fail("'\(name)' already defined as a table")
                    }
                    arrayTables[name, default: []].append(.table(TOMLTable()))
                    currentIsArray = true
                } else {
                    guard tables[name] == nil, arrayTables[name] == nil else {
                        throw fail("duplicate table '\(name)'")
                    }
                    tables[name] = TOMLTable()
                    currentIsArray = false
                }
                currentSection = name
                try expectLineEnd()
            } else {
                let keys = try parseDottedKey()
                skipInlineSpace()
                try expectCharacter("=")
                skipInlineSpace()
                let value = try parseValue()
                try expectLineEnd()

                if let section = currentSection {
                    if currentIsArray {
                        guard var list = arrayTables[section],
                              case .table(let lastTable) = list.last else {
                            throw fail("internal: missing array table")
                        }
                        let updated = try setNested(into: lastTable, keys: keys, value: value)
                        list[list.count - 1] = .table(updated)
                        arrayTables[section] = list
                    } else {
                        var table = tables[section] ?? TOMLTable()
                        table = try setNested(into: table, keys: keys, value: value)
                        tables[section] = table
                    }
                } else {
                    root = try setNested(into: root, keys: keys, value: value)
                }
            }
        }

        for (name, table) in tables {
            root = try setNested(into: root, keys: [name], value: .table(table))
        }
        for (name, list) in arrayTables {
            root = try setNested(into: root, keys: [name], value: .array(list))
        }

        return TOMLDocument(root: root, sourceName: sourceName)
    }

    // MARK: scanning helpers

    private mutating func advance() {
        if index >= chars.count { return }
        if chars[index] == "\n" { line += 1 }
        index += 1
    }

    private mutating func skipInlineSpace() {
        while let c = current, c == " " || c == "\t" { advance() }
    }

    private mutating func skipComment() {
        while let c = current, c != "\n" { advance() }
    }

    private mutating func expectLineEnd() throws {
        skipInlineSpace()
        if let c = current, c == "#" { skipComment() }
        guard current == nil || current == "\n" else {
            throw fail("expected end of line")
        }
        if let c = current, c == "\n" { advance() }
    }

    private mutating func expectCharacter(_ expected: Character) throws {
        guard let c = current, c == expected else {
            throw fail("expected '\(expected)'")
        }
        advance()
    }

    // MARK: header & keys

    private mutating func parseHeader() throws -> (String, isArray: Bool) {
        advance() // consume '['
        var isArray = false
        if current == "[" {
            isArray = true
            advance()
        }
        skipInlineSpace()
        let key = try parseKey()
        skipInlineSpace()
        try expectCharacter("]")
        if isArray { try expectCharacter("]") }
        return (key, isArray)
    }

    private mutating func parseDottedKey() throws -> [String] {
        var keys: [String] = []
        keys.append(try parseKey())
        while true {
            skipInlineSpace()
            guard current == "." else { break }
            advance()
            skipInlineSpace()
            keys.append(try parseKey())
        }
        return keys
    }

    private mutating func parseKey() throws -> String {
        var out = ""
        while let c = current, !" \t\n.=#[]\"'".contains(c) {
            out.append(c)
            advance()
        }
        guard !out.isEmpty else { throw fail("expected key") }
        return out
    }

    // MARK: values

    private mutating func parseValue() throws -> TOMLValue {
        switch current {
        case "\""?:
            return .string(try parseBasicString())
        case "'"?:
            advance()
            return .string(try parseLiteralString(terminator: "'"))
        case "["?:
            return try parseArray()
        case "t"?:
            try expectKeyword("true")
            return .bool(true)
        case "f"?:
            try expectKeyword("false")
            return .bool(false)
        default:
            return try parseNumber()
        }
    }

    private mutating func expectKeyword(_ word: String) throws {
        for ch in word {
            guard current == ch else { throw fail("expected '\(word)'") }
            advance()
        }
    }

    private mutating func parseBasicString() throws -> String {
        advance() // consume opening quote
        var out = ""
        while let c = current {
            if c == "\"" {
                advance()
                return out
            }
            if c == "\\" {
                advance()
                guard let escape = current else { throw fail("unterminated escape") }
                advance()
                switch escape {
                case "n": out.append("\n")
                case "t": out.append("\t")
                case "r": out.append("\r")
                case "\\": out.append("\\")
                case "\"": out.append("\"")
                default: throw fail("invalid escape '\\\(escape)'")
                }
            } else {
                out.append(c)
                advance()
            }
        }
        throw fail("unterminated string")
    }

    private mutating func parseLiteralString(terminator: Character) throws -> String {
        var out = ""
        while let c = current {
            if c == terminator {
                advance()
                return out
            }
            out.append(c)
            advance()
        }
        throw fail("unterminated literal string")
    }

    private mutating func parseArray() throws -> TOMLValue {
        advance() // consume '['
        var items: [TOMLValue] = []
        while true {
            skipInlineSpace()
            if current == nil || current == "\n" { throw fail("unterminated array") }
            if current == "]" {
                advance()
                return .array(items)
            }
            if !items.isEmpty {
                guard current == "," else { throw fail("expected ',' in array") }
                advance()
                skipInlineSpace()
            }
            guard current != "[" else { throw fail("nested arrays are not supported") }
            items.append(try parseValue())
        }
    }

    private mutating func parseNumber() throws -> TOMLValue {
        var token = ""
        while let c = current, c.isNumber || c == "-" || c == "+" || c == "." || c == "_" || c == "e" || c == "E" {
            token.append(c)
            advance()
        }
        let normalized = token.replacingOccurrences(of: "_", with: "")
        if let integer = Int64(normalized) {
            return .integer(integer)
        }
        if let double = Double(normalized) {
            return .float(double)
        }
        throw fail("unrecognized value '\(token)'")
    }

    // MARK: table assembly

    /// Sets `value` at a dotted `keys` path inside `table`, creating intermediate
    /// tables as needed. A duplicate leaf key or a value blocking an
    /// intermediate key is a positioned error.
    private func setNested(into table: TOMLTable, keys: [String], value: TOMLValue) throws -> TOMLTable {
        guard let first = keys.first, !keys.isEmpty else {
            throw fail("empty key path")
        }
        guard keys.count > 1 else {
            var copy = table
            guard copy.value(forKey: first) == nil else {
                throw fail("duplicate key '\(first)'")
            }
            copy.set(value, forKey: first)
            return copy
        }

        var copy = table
        let rest = Array(keys.dropFirst())
        let child: TOMLTable
        if let existing = copy.value(forKey: first), case let .table(t) = existing {
            child = t
        } else if copy.value(forKey: first) != nil {
            throw fail("'\(first)' already defined as a value")
        } else {
            child = TOMLTable()
        }
        copy.set(.table(try setNested(into: child, keys: rest, value: value)), forKey: first)
        return copy
    }

    private func fail(_ message: String) -> MistError {
        .configParseFailed(field: nil, line: line, message: message)
    }
}
